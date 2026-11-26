import CoreBluetooth
import Foundation
import Observation
import BikeShiftersCore

/// Finds, connects to, and reads button events from Zwift controllers over Bluetooth LE.
///
/// A Zwift Click v2 shows up as two separate peripherals (left and right puck), so this
/// manages any number of connections and reports the union of their pressed buttons.
@MainActor
@Observable
final class ZwiftClickManager: NSObject {
    enum BluetoothState: Equatable {
        case unknown, poweredOff, unauthorized, unsupported, ready
    }

    struct Device: Identifiable, Equatable {
        let id: UUID
        var name: String
        var type: ZwiftProtocol.DeviceType?
        var rssi: Int
        var status: Status = .discovered
        var battery: Int?

        enum Status: Equatable { case discovered, connecting, settingUp, connected }

        var label: String { type?.label ?? name }
    }

    // MARK: Observable state

    private(set) var bluetoothState: BluetoothState = .unknown
    private(set) var isScanning = false
    private(set) var devices: [UUID: Device] = [:]

    var autoConnect: Bool = UserDefaults.standard.object(forKey: Keys.autoConnect) as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoConnect, forKey: Keys.autoConnect) }
    }

    var handshakeMode: ZwiftProtocol.HandshakeMode =
        UserDefaults.standard.string(forKey: Keys.handshake).flatMap(ZwiftProtocol.HandshakeMode.init) ?? .clickV2Split {
        didSet { UserDefaults.standard.set(handshakeMode.rawValue, forKey: Keys.handshake) }
    }

    @ObservationIgnored var logRawPackets = false
    @ObservationIgnored var log: (String) -> Void = { _ in }
    @ObservationIgnored var onButtons: (Set<ControllerButton>) -> Void = { _ in }
    @ObservationIgnored var onDisconnect: () -> Void = {}

    var sortedDevices: [Device] {
        devices.values.sorted { ($0.status == .discovered ? 1 : 0, $0.label) < ($1.status == .discovered ? 1 : 0, $1.label) }
    }

    var connectedDevices: [Device] { devices.values.filter { $0.status == .connected } }
    var isConnected: Bool { !connectedDevices.isEmpty }
    var batteryLevel: Int? { connectedDevices.compactMap(\.battery).min() }

    var statusText: String {
        switch bluetoothState {
        case .poweredOff: return "Bluetooth is off"
        case .unauthorized: return "Bluetooth permission denied"
        case .unsupported: return "Bluetooth LE not supported"
        case .unknown: return "Starting Bluetooth…"
        case .ready: break
        }
        let connected = connectedDevices
        if !connected.isEmpty { return "Connected: " + connected.map(\.label).sorted().joined(separator: ", ") }
        if devices.values.contains(where: { $0.status != .discovered }) { return "Connecting…" }
        return isScanning ? "Searching for controller…" : "Not connected"
    }

    // MARK: Private state

    private enum Keys {
        static let autoConnect = "autoConnect"
        static let handshake = "handshakeMode"
        static let known = "knownPeripherals"
    }

    @ObservationIgnored private var central: CBCentralManager!
    @ObservationIgnored private var peripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var rxCharacteristics: [UUID: CBCharacteristic] = [:]
    @ObservationIgnored private var pendingSubscriptions: [UUID: Set<CBUUID>] = [:]
    @ObservationIgnored private var pressedByDevice: [UUID: Set<ControllerButton>] = [:]
    /// Peripherals the user disconnected on purpose – don't auto-reconnect them until rescanned.
    @ObservationIgnored private var userDisconnected: Set<UUID> = []
    @ObservationIgnored private var scanStopTask: Task<Void, Never>?
    @ObservationIgnored private var wantsScan = false

    private static let serviceUUIDs = [CBUUID(string: ZwiftProtocol.rideServiceUUID), CBUUID(string: ZwiftProtocol.legacyServiceUUID)]
    private static let asyncUUID = CBUUID(string: ZwiftProtocol.asyncCharacteristicUUID)
    private static let rxUUID = CBUUID(string: ZwiftProtocol.syncRxCharacteristicUUID)
    private static let txUUID = CBUUID(string: ZwiftProtocol.syncTxCharacteristicUUID)

    private var knownPeripheralIDs: Set<UUID> {
        get { Set((UserDefaults.standard.stringArray(forKey: Keys.known) ?? []).compactMap(UUID.init)) }
        set { UserDefaults.standard.set(newValue.map(\.uuidString), forKey: Keys.known) }
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: Public API

    /// Scan for controllers for `duration` seconds (Zwift controllers advertise while awake).
    func startScanning(duration: TimeInterval = 60) {
        wantsScan = true
        userDisconnected.removeAll()
        guard bluetoothState == .ready else { return } // resumes in centralManagerDidUpdateState
        if !isScanning {
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            isScanning = true
            log("Scanning for Zwift controllers – press a button on each puck to wake it")
        }
        scanStopTask?.cancel()
        scanStopTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.stopScanning()
        }
    }

    func stopScanning() {
        wantsScan = false
        scanStopTask?.cancel()
        guard isScanning else { return }
        central.stopScan()
        isScanning = false
    }

    func connect(_ id: UUID) {
        guard let peripheral = peripherals[id] else { return }
        userDisconnected.remove(id)
        devices[id]?.status = .connecting
        log("Connecting to \(devices[id]?.label ?? "device")…")
        central.connect(peripheral)
    }

    func disconnect(_ id: UUID) {
        guard let peripheral = peripherals[id] else { return }
        userDisconnected.insert(id)
        central.cancelPeripheralConnection(peripheral)
    }

    func disconnect() {
        for id in peripherals.keys where devices[id]?.status != .discovered { disconnect(id) }
    }

    /// Forget a device so it isn't auto-connected on the next launch.
    func forget(_ id: UUID) {
        disconnect(id)
        knownPeripheralIDs.remove(id)
        devices[id] = nil
    }

    /// Re-send the handshake to every connected device (e.g. after changing the handshake mode).
    func resendHandshake() {
        for id in rxCharacteristics.keys { sendHandshake(to: id) }
    }

    // MARK: Internals

    private func publishButtons() {
        onButtons(pressedByDevice.values.reduce(into: Set()) { $0.formUnion($1) })
    }

    private func sendHandshake(to id: UUID) {
        guard let peripheral = peripherals[id], let rx = rxCharacteristics[id] else { return }
        for packet in handshakeMode.packets {
            peripheral.writeValue(Data(packet), for: rx, type: .withoutResponse)
            log("→ \(devices[id]?.label ?? "device"): \(packet.hexString)")
        }
    }

    private func reconnectKnownPeripherals() {
        let known = central.retrievePeripherals(withIdentifiers: Array(knownPeripheralIDs))
        for peripheral in known where peripherals[peripheral.identifier] == nil {
            register(peripheral, name: peripheral.name, type: nil, rssi: 0)
            if autoConnect { connect(peripheral.identifier) }
        }
    }

    private func register(_ peripheral: CBPeripheral, name: String?, type: ZwiftProtocol.DeviceType?, rssi: Int) {
        let id = peripheral.identifier
        peripherals[id] = peripheral
        peripheral.delegate = self
        if var existing = devices[id] {
            existing.rssi = rssi
            if let type { existing.type = type }
            if let name { existing.name = name }
            devices[id] = existing
        } else {
            devices[id] = Device(id: id, name: name ?? "Zwift controller", type: type, rssi: rssi)
        }
    }

    private func handle(packet: [UInt8], from id: UUID) {
        let label = devices[id]?.label ?? "device"
        if logRawPackets { log("← \(label): \(packet.hexString)") }

        switch ZwiftProtocol.decode(packet) {
        case .buttons(let buttons):
            guard pressedByDevice[id] != buttons else { return } // the controller repeats frames
            pressedByDevice[id] = buttons
            publishButtons()
        case .battery(let level):
            if devices[id]?.battery != level {
                devices[id]?.battery = level
                log("\(label): battery \(level)%")
            }
        case .handshakeAccepted:
            if devices[id]?.status != .connected {
                devices[id]?.status = .connected
                log("\(label): ready ✓")
            }
        case .ignored:
            break
        case .unknown(let bytes):
            if !logRawPackets { log("\(label): unrecognised packet \(bytes.hexString)") }
        }

        // Some firmware never echoes the handshake; a decodable message proves the link works.
        if devices[id]?.status == .settingUp {
            devices[id]?.status = .connected
            log("\(label): ready ✓")
        }
    }

    private func cleanUp(_ id: UUID) {
        rxCharacteristics[id] = nil
        pendingSubscriptions[id] = nil
        if pressedByDevice.removeValue(forKey: id) != nil { publishButtons() }
        devices[id]?.status = .discovered
        devices[id]?.battery = nil
        if pressedByDevice.isEmpty { onDisconnect() }
    }
}

// MARK: - CBCentralManagerDelegate

extension ZwiftClickManager: @MainActor CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            bluetoothState = .ready
            reconnectKnownPeripherals()
            if wantsScan { startScanning() }
        case .poweredOff:
            bluetoothState = .poweredOff
            isScanning = false
            for id in peripherals.keys { cleanUp(id) }
        case .unauthorized: bluetoothState = .unauthorized
        case .unsupported: bluetoothState = .unsupported
        default: bluetoothState = .unknown
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let manufacturer = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data).map { [UInt8]($0) }
        let zwift = manufacturer.flatMap(ZwiftProtocol.parseManufacturerData)
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name

        let advertisesZwiftService = services.contains { Self.serviceUUIDs.contains($0) }
        guard zwift != nil || advertisesZwiftService || (name?.localizedCaseInsensitiveContains("zwift") ?? false) else { return }

        let id = peripheral.identifier
        let isNew = devices[id] == nil
        register(peripheral, name: name, type: zwift?.type, rssi: RSSI.intValue)
        if isNew {
            let typeText = zwift.map { $0.type?.label ?? String(format: "unknown type 0x%02X", $0.rawType) } ?? "no Zwift manufacturer data"
            log("Found \(name ?? "unnamed") (\(typeText)), RSSI \(RSSI)")
        }
        if autoConnect, devices[id]?.status == .discovered, !userDisconnected.contains(id) {
            connect(id)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let id = peripheral.identifier
        devices[id]?.status = .settingUp
        knownPeripheralIDs.insert(id)
        log("\(devices[id]?.label ?? "device"): connected, discovering services…")
        peripheral.discoverServices(Self.serviceUUIDs)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier
        log("\(devices[id]?.label ?? "device"): connection failed – \(error?.localizedDescription ?? "unknown error")")
        cleanUp(id)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier
        let label = devices[id]?.label ?? "device"
        cleanUp(id)
        if userDisconnected.contains(id) {
            log("\(label): disconnected")
        } else {
            log("\(label): connection lost\(error.map { " (\($0.localizedDescription))" } ?? "")")
            // A pending connect completes automatically when the controller wakes up again.
            if autoConnect { connect(id) }
        }
    }
}

// MARK: - CBPeripheralDelegate

extension ZwiftClickManager: @MainActor CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let id = peripheral.identifier
        let services = peripheral.services ?? []
        // Prefer the Ride/Click v2 service, fall back to the legacy one.
        guard let service = Self.serviceUUIDs.lazy.compactMap({ uuid in services.first { $0.uuid == uuid } }).first else {
            log("\(devices[id]?.label ?? "device"): Zwift service not found. The controller may need a firmware update " +
                "(Zwift Companion app) or is locked to Zwift. \(error?.localizedDescription ?? "")")
            central.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.discoverCharacteristics([Self.asyncUUID, Self.rxUUID, Self.txUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let id = peripheral.identifier
        let characteristics = service.characteristics ?? []
        guard let rx = characteristics.first(where: { $0.uuid == Self.rxUUID }),
              let async = characteristics.first(where: { $0.uuid == Self.asyncUUID })
        else {
            log("\(devices[id]?.label ?? "device"): expected characteristics missing \(error?.localizedDescription ?? "")")
            central.cancelPeripheralConnection(peripheral)
            return
        }
        rxCharacteristics[id] = rx
        var pending: Set<CBUUID> = [async.uuid]
        peripheral.setNotifyValue(true, for: async)
        if let tx = characteristics.first(where: { $0.uuid == Self.txUUID }) {
            pending.insert(tx.uuid)
            peripheral.setNotifyValue(true, for: tx) // indications
        }
        pendingSubscriptions[id] = pending
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let id = peripheral.identifier
        if let error {
            log("\(devices[id]?.label ?? "device"): subscribe to \(characteristic.uuid) failed – \(error.localizedDescription)")
        }
        guard var pending = pendingSubscriptions[id] else { return }
        pending.remove(characteristic.uuid)
        pendingSubscriptions[id] = pending
        if pending.isEmpty {
            pendingSubscriptions[id] = nil
            sendHandshake(to: id)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let data = characteristic.value, !data.isEmpty else { return }
        handle(packet: [UInt8](data), from: peripheral.identifier)
    }
}
