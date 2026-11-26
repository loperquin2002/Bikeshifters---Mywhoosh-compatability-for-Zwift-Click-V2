import Foundation
import Network
import Observation

/// Advertises an OpenBikeControl device over Bonjour and sends button presses to connected apps.
@MainActor
@Observable
public final class OpenBikeControlServer {
    public enum State: Equatable, Sendable {
        case stopped, starting
        case ready(port: UInt16)
        case failed(String)
    }

    public enum SendResult: Equatable, Sendable { case sent, noClient, unsupported }

    public private(set) var state: State = .stopped
    /// Whether Bonjour has accepted our advertisement.
    public private(set) var isAdvertised = false
    public private(set) var clientCount = 0
    public private(set) var appInfo: OpenBikeControl.AppInfo?
    @ObservationIgnored public var log: (String) -> Void = { _ in }

    public var isConnected: Bool { clientCount > 0 }

    public func supports(_ action: OpenBikeControl.Action) -> Bool { appInfo?.supports(action) ?? true }

    private final class Client {
        let connection: NWConnection
        var parser = OpenBikeControl.StreamParser()
        var info: OpenBikeControl.AppInfo?
        var queue: [OpenBikeControl.Change] = []
        var isPumping = false
        init(_ connection: NWConnection) { self.connection = connection }
    }

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var clients: [ObjectIdentifier: Client] = [:]
    /// Ready clients in connection order.
    @ObservationIgnored private var ready: [ObjectIdentifier] = []
    @ObservationIgnored private let serviceName: String
    @ObservationIgnored private let deviceID: String
    @ObservationIgnored private let advertise: Bool
    @ObservationIgnored private var triedFallbackPort = false
    @ObservationIgnored private var retryTask: Task<Void, Never>?

    private static let maxClients = 4
    /// Button messages have no length prefix, so two that arrive in one read are ambiguous.
    /// Spacing them out (and disabling Nagle) keeps them in separate packets.
    private static let messageGap: Duration = .milliseconds(50)

    public init(serviceName: String = "BikeShifters", deviceID: String, advertise: Bool = true) {
        self.serviceName = serviceName
        self.deviceID = deviceID
        self.advertise = advertise
    }

    public func start(port: UInt16 = OpenBikeControl.preferredPort) {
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
            let txt = NWTXTRecord([
                "version": "1", "id": deviceID, "name": serviceName,
                "service-uuids": OpenBikeControl.serviceUUID,
                "manufacturer": "BikeShifters", "model": "BikeShifters Mac",
            ])
            listener.service = NWListener.Service(name: serviceName, type: OpenBikeControl.bonjourType,
                                                  domain: nil, txtRecord: txt)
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

    /// Send a press or release to every connected app that supports the action.
    @discardableResult
    public func send(_ action: OpenBikeControl.Action, pressed: Bool) -> SendResult {
        let targets = ready.compactMap { clients[$0] }
        guard !targets.isEmpty else { return .noClient }
        let supporting = targets.filter { $0.info?.supports(action) ?? true }
        guard !supporting.isEmpty else { return .unsupported }
        for client in supporting {
            client.queue.append(.init(action, pressed: pressed))
            pump(client)
        }
        return .sent
    }

    // MARK: Listener

    private func listenerChanged(_ newState: NWListener.State, listener: NWListener) {
        switch newState {
        case .ready:
            let port = listener.port?.rawValue ?? 0
            state = .ready(port: port)
            log("OpenBikeControl: waiting for MyWhoosh on port \(port)")
        case .waiting(let error):
            state = .failed(error.localizedDescription)
            log("OpenBikeControl: waiting – \(error.localizedDescription)")
        case .failed(let error):
            tearDown()
            if !triedFallbackPort, case .posix(.EADDRINUSE) = error {
                triedFallbackPort = true
                start(port: 0)
            } else {
                fail(error.localizedDescription)
            }
        default: break
        }
    }

    private func fail(_ message: String) {
        state = .failed(message)
        log("OpenBikeControl: failed – \(message); retrying")
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.start()
        }
    }

    private func tearDown() {
        listener?.cancel()
        listener = nil
        isAdvertised = false
        let all = Array(clients.values)
        clients.removeAll()
        ready.removeAll()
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
                guard let self, self.clients[id] != nil else { return }
                switch newState {
                case .ready:
                    self.ready.append(id)
                    self.refresh()
                    self.log("OpenBikeControl: app connected")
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
                for message in client.parser.append(data.map { [UInt8]($0) } ?? []) {
                    switch message {
                    case .appInfo(let info):
                        client.info = info
                        self.refresh()
                        let ids = info.buttonIDs.isEmpty ? "all buttons" : info.buttonIDs.hexString
                        self.log("OpenBikeControl: \(info.appID) \(info.version), supports \(ids)")
                    case .haptic: break // the Click v2 has no motor
                    case .unknown(let bytes):
                        self.log("OpenBikeControl: unrecognised data \(bytes.prefix(32).hexString)")
                    }
                }
                if done || error != nil { self.remove(id) } else { self.receive(id) }
            }
        }
    }

    private func pump(_ client: Client) {
        guard !client.isPumping else { return }
        client.isPumping = true
        let id = ObjectIdentifier(client.connection)
        Task { [weak self] in
            while let self, let client = self.clients[id], !client.queue.isEmpty {
                let bytes = OpenBikeControl.encode(OpenBikeControl.nextBatch(from: &client.queue))
                client.connection.send(content: Data(bytes), completion: .contentProcessed { [weak self] error in
                    guard error != nil else { return }
                    MainActor.assumeIsolated { self?.remove(id) }
                })
                try? await Task.sleep(for: Self.messageGap)
            }
            self?.clients[id]?.isPumping = false
        }
    }

    private func remove(_ id: ObjectIdentifier) {
        guard let client = clients.removeValue(forKey: id) else { return }
        let wasReady = ready.contains(id)
        ready.removeAll { $0 == id }
        client.connection.cancel()
        refresh()
        if wasReady { log("OpenBikeControl: app disconnected") }
    }

    private func refresh() {
        clientCount = ready.count
        appInfo = ready.compactMap { clients[$0]?.info }.last
    }
}
