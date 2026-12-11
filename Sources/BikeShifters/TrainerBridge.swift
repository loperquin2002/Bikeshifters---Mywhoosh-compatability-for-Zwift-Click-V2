import CoreBluetooth
import Foundation
import Observation
import BikeShiftersCore

/// Sits between a Bluetooth smart trainer and MyWhoosh: connects to the trainer, re-publishes it as a
/// Direct Connect (network) trainer, and adds the cadence the trainer itself doesn't report.
///
/// Turned off, it touches nothing: MyWhoosh pairs with the trainer over Bluetooth as usual.
@MainActor
@Observable
final class TrainerBridge: NSObject {
    enum Status: Equatable {
        case off
        case bluetoothUnavailable(String)
        case searching
        case connecting(String)
        case settingUp(String)
        case ready(String)
    }

    // MARK: Observable state

    private(set) var status: Status = .off
    private(set) var cadence: Int?
    private(set) var power: Int?
    private(set) var speed: Double?
    let server = DirConServer(serviceName: TrainerBridge.networkName, serialNumber: ProfileStore.deviceID)

    var isEnabled: Bool = UserDefaults.standard.bool(forKey: Keys.enabled) {
        didSet {
            guard isEnabled != oldValue else { return }
            UserDefaults.standard.set(isEnabled, forKey: Keys.enabled)
            isEnabled ? start() : stop()
        }
    }

    var chainringTeeth: Int = UserDefaults.standard.object(forKey: Keys.chainring) as? Int ?? Gearing().chainringTeeth {
        didSet {
            UserDefaults.standard.set(chainringTeeth, forKey: Keys.chainring)
            injector.gearing.chainringTeeth = chainringTeeth
        }
    }

    var cogTeeth: Int = UserDefaults.standard.object(forKey: Keys.cog) as? Int ?? Gearing().cogTeeth {
        didSet {
            UserDefaults.standard.set(cogTeeth, forKey: Keys.cog)
            injector.gearing.cogTeeth = cogTeeth
        }
    }

    @ObservationIgnored var log: (String) -> Void = { _ in }

    /// The name MyWhoosh lists the bridged trainer under.
    static let networkName = "BikeShifters Trainer"

    var trainerText: String {
        switch status {
        case .off: "Off"
        case .bluetoothUnavailable(let reason): reason
        case .searching: "Searching for a trainer…"
        case .connecting(let name): "Connecting to \(name)…"
        case .settingUp(let name): "Setting up \(name)…"
        case .ready(let name): "Connected: \(name)"
        }
    }

    var appText: String {
        guard case .ready = status else { return "Waiting for the trainer" }
        if server.isConnected { return "Connected" }
        switch server.state {
        case .stopped: return "Off"
        case .starting: return "Starting…"
        case .failed(let message): return "Problem: \(message)"
        case .ready: return server.isAdvertised ? "Waiting for MyWhoosh" : "Waiting for local network access…"
        }
    }

    // MARK: Private state

    private enum Keys {
        static let enabled = "trainerBridge.enabled"
        static let chainring = "trainerBridge.chainringTeeth"
        static let cog = "trainerBridge.cogTeeth"
        static let known = "trainerBridge.peripheral"
    }

    private static let fitnessMachine = CBUUID(string: "1826")
    private static let cyclingPower = CBUUID(string: "1818")
    private static let setupTimeout: Duration = .seconds(4)

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var injector = CadenceInjector()
    @ObservationIgnored private var characteristics: [GATTUUID: CBCharacteristic] = [:]
    @ObservationIgnored private var table: [DirCon.Service] = []
    /// Last value read from each readable characteristic, as the trainer sent it.
    @ObservationIgnored private var readCache: [GATTUUID: [UInt8]] = [:]
    @ObservationIgnored private var pendingServices = 0
    @ObservationIgnored private var pendingReads: Set<GATTUUID> = []
    @ObservationIgnored private var setupTask: Task<Void, Never>?

    override init() {
        super.init()
        injector.gearing = Gearing(chainringTeeth: chainringTeeth, cogTeeth: cogTeeth)
        server.readValue = { [weak self] uuid in
            guard let self, let value = self.readCache[uuid] else { return nil }
            return self.injector.readValue(uuid, value)
        }
        server.onWrite = { [weak self] uuid, value in self?.write(value, to: uuid) }
        if isEnabled { start() }
    }

    func shutdown() {
        server.stop()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
    }

    // MARK: Lifecycle

    private func start() {
        if let central {
            centralManagerDidUpdateState(central)
        } else {
            status = .searching
            central = CBCentralManager(delegate: self, queue: .main)
        }
    }

    private func stop() {
        server.stop()
        central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        resetConnection()
        peripheral = nil
        status = .off
        log("Trainer bridge: off – pair the trainer in MyWhoosh over Bluetooth as usual")
    }

    private func resetConnection() {
        setupTask?.cancel()
        characteristics.removeAll()
        table.removeAll()
        readCache.removeAll()
        pendingReads.removeAll()
        pendingServices = 0
        injector.reset()
        cadence = nil
        power = nil
        speed = nil
    }

    private func findTrainer() {
        guard let central, isEnabled, peripheral == nil else { return }
        // A trainer another app (MyWhoosh) already holds doesn't advertise, but macOS can share it.
        let connected = central.retrieveConnectedPeripherals(withServices: [Self.fitnessMachine])
        let known = UserDefaults.standard.string(forKey: Keys.known)
        if let found = connected.first(where: { $0.identifier.uuidString == known }) ?? connected.first {
            connect(found)
        } else {
            status = .searching
            central.scanForPeripherals(withServices: [Self.fitnessMachine])
            log("Trainer bridge: searching for a smart trainer")
        }
    }

    private func connect(_ found: CBPeripheral) {
        guard let central else { return }
        central.stopScan()
        peripheral = found
        found.delegate = self
        status = .connecting(found.name ?? "trainer")
        log("Trainer bridge: connecting to \(found.name ?? "trainer")…")
        central.connect(found)
    }

    private var trainerName: String { peripheral?.name ?? "trainer" }

    /// All characteristics are known: subscribe, read the static values, then go live.
    private func finishDiscovery() {
        guard let peripheral else { return }
        table = (peripheral.services ?? []).compactMap { service in
            guard let uuid = GATTUUID(bytes: [UInt8](service.uuid.data)) else { return nil }
            let list = (service.characteristics ?? []).compactMap { ch -> DirCon.Characteristic? in
                guard let id = GATTUUID(bytes: [UInt8](ch.uuid.data)) else { return nil }
                var properties: DirCon.Properties = []
                if ch.properties.contains(.read) { properties.insert(.read) }
                if !ch.properties.isDisjoint(with: [.write, .writeWithoutResponse]) { properties.insert(.write) }
                if ch.properties.contains(.notify) { properties.insert(.notify) }
                if ch.properties.contains(.indicate) { properties.insert(.indicate) }
                characteristics[id] = ch
                return DirCon.Characteristic(uuid: id, properties: properties)
            }
            return DirCon.Service(uuid: uuid, characteristics: list)
        }
        for (id, ch) in characteristics {
            if !ch.properties.isDisjoint(with: [.notify, .indicate]) { peripheral.setNotifyValue(true, for: ch) }
            if ch.properties.contains(.read) {
                pendingReads.insert(id)
                peripheral.readValue(for: ch)
            }
        }
        setupTask?.cancel()
        setupTask = Task { [weak self] in
            try? await Task.sleep(for: Self.setupTimeout)
            guard !Task.isCancelled else { return }
            self?.goLive()
        }
        if pendingReads.isEmpty { goLive() }
    }

    private func goLive() {
        setupTask?.cancel()
        guard case .settingUp = status, !table.isEmpty else { return }
        pendingReads.removeAll()
        status = .ready(trainerName)
        log("Trainer bridge: \(trainerName) ready – in MyWhoosh, pair “\(Self.networkName)” as the trainer")
        server.start(services: table)
    }

    private func write(_ value: [UInt8], to uuid: GATTUUID) {
        guard let peripheral, let ch = characteristics[uuid] else { return }
        peripheral.writeValue(Data(value), for: ch, type: ch.properties.contains(.write) ? .withResponse : .withoutResponse)
    }
}

// MARK: - CBCentralManagerDelegate

extension TrainerBridge: @MainActor CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard isEnabled else { return }
        switch central.state {
        case .poweredOn:
            if let peripheral {
                // Still set up from before, or waiting on a pending connect.
                if peripheral.state == .disconnected { connect(peripheral) }
            } else {
                findTrainer()
            }
        case .poweredOff:
            server.stop()
            resetConnection()
            peripheral = nil
            status = .bluetoothUnavailable("Bluetooth is off")
        case .unauthorized: status = .bluetoothUnavailable("Bluetooth permission denied")
        case .unsupported: status = .bluetoothUnavailable("Bluetooth LE not supported")
        default: status = .searching
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover found: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard isEnabled, peripheral == nil else { return }
        connect(found)
    }

    func centralManager(_ central: CBCentralManager, didConnect connected: CBPeripheral) {
        guard connected === peripheral else { return }
        UserDefaults.standard.set(connected.identifier.uuidString, forKey: Keys.known)
        status = .settingUp(trainerName)
        connected.discoverServices([Self.fitnessMachine, Self.cyclingPower])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect failed: CBPeripheral, error: Error?) {
        guard failed === peripheral else { return }
        log("Trainer bridge: connection failed – \(error?.localizedDescription ?? "unknown error")")
        resetConnection()
        peripheral = nil
        findTrainer()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral lost: CBPeripheral, error: Error?) {
        guard lost === peripheral else { return }
        server.stop()
        resetConnection()
        guard isEnabled else { return }
        log("Trainer bridge: lost \(trainerName)\(error.map { " (\($0.localizedDescription))" } ?? ""), reconnecting")
        // A pending connect completes on its own when the trainer comes back.
        connect(lost)
    }
}

// MARK: - CBPeripheralDelegate

extension TrainerBridge: @MainActor CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        guard services.contains(where: { $0.uuid == Self.fitnessMachine }) else {
            log("Trainer bridge: \(trainerName) has no Fitness Machine service \(error?.localizedDescription ?? "")")
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        pendingServices = services.count
        for service in services { peripheral.discoverCharacteristics(nil, for: service) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        pendingServices -= 1
        if pendingServices == 0 { finishDiscovery() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let data = characteristic.value, !data.isEmpty,
              let uuid = GATTUUID(bytes: [UInt8](characteristic.uuid.data)) else {
            // A failed read must not hold up going live.
            if let uuid = GATTUUID(bytes: [UInt8](characteristic.uuid.data)), pendingReads.remove(uuid) != nil,
               pendingReads.isEmpty { goLive() }
            return
        }
        let value = [UInt8](data)
        if characteristic.properties.contains(.read) {
            readCache[uuid] = value
            if pendingReads.remove(uuid) != nil, pendingReads.isEmpty { goLive() }
        }
        guard !characteristic.properties.isDisjoint(with: [.notify, .indicate]) else { return }
        let out = injector.notification(uuid, value, at: ProcessInfo.processInfo.systemUptime)
        if uuid == TrainerPackets.indoorBikeData {
            let latest = injector.latest
            let rounded = latest.cadence.map { Int($0.rounded()) }
            if cadence != rounded { cadence = rounded }
            if power != latest.power { power = latest.power }
            if speed != latest.speed { speed = latest.speed }
        }
        server.notify(uuid, out)
    }
}
