import Foundation
import Network
import Observation

/// Advertises a Direct Connect trainer over Bonjour and serves its GATT table to connected apps.
/// The table and its values come from the owner; this class only speaks the network protocol.
@MainActor
@Observable
public final class DirConServer {
    public enum State: Equatable, Sendable {
        case stopped, starting
        case ready(port: UInt16)
        case failed(String)
    }

    public private(set) var state: State = .stopped
    /// Whether Bonjour has accepted our advertisement.
    public private(set) var isAdvertised = false
    public private(set) var clientCount = 0
    @ObservationIgnored public var log: (String) -> Void = { _ in }
    /// Current value of a readable characteristic, or nil if unknown.
    @ObservationIgnored public var readValue: (GATTUUID) -> [UInt8]? = { _ in nil }
    /// The app wrote to a characteristic (e.g. the trainer's control point).
    @ObservationIgnored public var onWrite: (GATTUUID, [UInt8]) -> Void = { _, _ in }

    public var isConnected: Bool { clientCount > 0 }

    private final class Client {
        let connection: NWConnection
        var parser = DirCon.StreamParser()
        var subscriptions: Set<GATTUUID> = []
        var isReady = false
        init(_ connection: NWConnection) { self.connection = connection }
    }

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var clients: [ObjectIdentifier: Client] = [:]
    @ObservationIgnored private var services: [DirCon.Service] = []
    @ObservationIgnored private let serviceName: String
    @ObservationIgnored private let serialNumber: String
    @ObservationIgnored private let advertise: Bool
    @ObservationIgnored private var triedFallbackPort = false
    @ObservationIgnored private var retryTask: Task<Void, Never>?

    private static let maxClients = 4

    public init(serviceName: String, serialNumber: String, advertise: Bool = true) {
        self.serviceName = serviceName
        self.serialNumber = serialNumber
        self.advertise = advertise
    }

    /// Start serving the given GATT table.
    public func start(services: [DirCon.Service], port: UInt16 = DirCon.preferredPort) {
        self.services = services
        guard listener == nil else { return }
        retryTask?.cancel()
        state = .starting
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 15
        let parameters = NWParameters(tls: nil, tcp: tcp)

        let listener: NWListener
        do {
            listener = try NWListener(using: parameters, on: port == 0 ? .any : NWEndpoint.Port(rawValue: port)!)
        } catch {
            fail("\(error.localizedDescription)")
            return
        }
        if advertise {
            let uuids = services.compactMap { $0.uuid.short.map { String(format: "0x%04X", $0) } ?? $0.uuid.description }
            // Derived from the serial so it is stable; apps use it only to tell devices apart.
            let digits = Array(serialNumber.utf8.suffix(6))
            let mac = (["02"] + (0..<5).map { String(format: "%02X", $0 < digits.count ? digits[$0] : 0) }).joined(separator: "-")
            let txt = NWTXTRecord([
                "ble-service-uuids": uuids.joined(separator: ","),
                "mac-address": mac,
                "serial-number": serialNumber,
            ])
            listener.service = NWListener.Service(name: serviceName, type: DirCon.bonjourType, domain: nil, txtRecord: txt)
            listener.serviceRegistrationUpdateHandler = { [weak self, weak listener] change in
                MainActor.assumeIsolated {
                    guard let self, let listener, self.listener === listener else { return }
                    if case .add = change { self.isAdvertised = true } else { self.isAdvertised = false }
                }
            }
        }
        listener.stateUpdateHandler = { [weak self, weak listener] newState in
            MainActor.assumeIsolated {
                guard let self, let listener, self.listener === listener else { return }
                self.listenerChanged(newState, listener: listener)
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) ?? connection.cancel() }
        }
        self.listener = listener
        listener.start(queue: .main)
    }

    public func stop() {
        retryTask?.cancel()
        triedFallbackPort = false
        tearDown()
        state = .stopped
    }

    /// Push a characteristic value to every app that subscribed to it.
    public func notify(_ uuid: GATTUUID, _ value: [UInt8]) {
        guard !value.isEmpty else { return } // receivers reject empty notifications
        let bytes = Data(DirCon.Message.notification(uuid, value).encoded)
        for client in clients.values where client.isReady && client.subscriptions.contains(uuid) {
            send(bytes, to: client)
        }
    }

    // MARK: Listener

    private func listenerChanged(_ newState: NWListener.State, listener: NWListener) {
        switch newState {
        case .ready:
            let port = listener.port?.rawValue ?? 0
            state = .ready(port: port)
            log("Trainer bridge: waiting for MyWhoosh on port \(port)")
        case .waiting(let error):
            state = .failed(error.localizedDescription)
            log("Trainer bridge: waiting – \(error.localizedDescription)")
        case .failed(let error):
            tearDown()
            if !triedFallbackPort, case .posix(.EADDRINUSE) = error {
                triedFallbackPort = true
                start(services: services, port: 0)
            } else {
                fail(error.localizedDescription)
            }
        default: break
        }
    }

    private func fail(_ message: String) {
        state = .failed(message)
        log("Trainer bridge: network failed – \(message); retrying")
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            self.start(services: self.services)
        }
    }

    private func tearDown() {
        listener?.cancel()
        listener = nil
        isAdvertised = false
        let all = Array(clients.values)
        clients.removeAll()
        all.forEach { $0.connection.cancel() }
        refresh()
    }

    // MARK: Clients

    private func accept(_ connection: NWConnection) {
        guard clients.count < Self.maxClients else { connection.cancel(); return }
        let id = ObjectIdentifier(connection)
        clients[id] = Client(connection)
        connection.stateUpdateHandler = { [weak self] newState in
            MainActor.assumeIsolated {
                guard let self, let client = self.clients[id] else { return }
                switch newState {
                case .ready:
                    client.isReady = true
                    self.refresh()
                    self.log("Trainer bridge: app connected")
                    self.receive(id)
                case .failed, .cancelled: self.remove(id)
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func receive(_ id: ObjectIdentifier) {
        guard let client = clients[id] else { return }
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self, let client = self.clients[id] else { return }
                for request in client.parser.append(data.map { [UInt8]($0) } ?? []) {
                    self.handle(request, from: client)
                }
                if client.parser.isCorrupt {
                    self.log("Trainer bridge: unrecognised data from app, closing connection")
                    self.remove(id)
                } else if done || error != nil {
                    self.remove(id)
                } else {
                    self.receive(id)
                }
            }
        }
    }

    private func handle(_ request: DirCon.Message, from client: Client) {
        let (reply, effect) = DirCon.respond(to: request, services: services, read: readValue)
        send(Data(reply.encoded), to: client)
        switch effect {
        case .write(let uuid, let value): onWrite(uuid, value)
        case .subscribe(let uuid, let on):
            if on { client.subscriptions.insert(uuid) } else { client.subscriptions.remove(uuid) }
        case nil: break
        }
    }

    private func send(_ data: Data, to client: Client) {
        let id = ObjectIdentifier(client.connection)
        client.connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard error != nil else { return }
            MainActor.assumeIsolated { self?.remove(id) }
        })
    }

    private func remove(_ id: ObjectIdentifier) {
        guard let client = clients.removeValue(forKey: id) else { return }
        client.connection.cancel()
        refresh()
        if client.isReady { log("Trainer bridge: app disconnected") }
    }

    private func refresh() {
        clientCount = clients.values.filter(\.isReady).count
    }
}
