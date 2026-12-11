import Foundation
import Network
import Testing
@testable import BikeShiftersCore

private let ftms = GATTUUID(short: 0x1826)
private let bikeData = GATTUUID(short: 0x2AD2)
private let feature = GATTUUID(short: 0x2ACC)
private let controlPoint = GATTUUID(short: 0x2AD9)

private let table = [
    DirCon.Service(uuid: ftms, characteristics: [
        .init(uuid: feature, properties: .read),
        .init(uuid: bikeData, properties: .notify),
        .init(uuid: controlPoint, properties: [.write, .indicate]),
    ]),
]

@Suite struct DirConProtocolTests {
    @Test func expandsShortUUIDs() {
        #expect(ftms.bytes == [0x00, 0x00, 0x18, 0x26, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0x80, 0x5F, 0x9B, 0x34, 0xFB])
        #expect(GATTUUID(bytes: [0x18, 0x26]) == ftms)
        #expect(ftms.short == 0x1826)
        #expect(ftms.description == "1826")
        let zwift = GATTUUID(bytes: [0, 0, 0, 1, 0x19, 0xCA, 0x46, 0x51, 0x86, 0xE5, 0xFA, 0x29, 0xDC, 0xDD, 0x09, 0xD1])
        #expect(zwift?.short == nil)
        #expect(zwift?.description == "00000001-19CA-4651-86E5-FA29DCDD09D1")
        #expect(GATTUUID(bytes: [1, 2, 3]) == nil)
    }

    @Test func encodesHeader() {
        // What MyWhoosh sent first when it connected: discover services, sequence 1.
        #expect(DirCon.Message(id: 0x01, sequence: 1).encoded == [0x01, 0x01, 0x01, 0x00, 0x00, 0x00])
        let note = DirCon.Message.notification(bikeData, [0xAA, 0xBB]).encoded
        #expect(Array(note.prefix(6)) == [0x01, 0x06, 0x00, 0x00, 0x00, 0x12])
        #expect(Array(note.suffix(2)) == [0xAA, 0xBB])
    }

    @Test func parsesSplitAndMergedMessages() {
        let a = DirCon.Message(id: 0x01, sequence: 1)
        let b = DirCon.Message(id: 0x02, sequence: 2, payload: ftms.bytes)
        var parser = DirCon.StreamParser()
        var got: [DirCon.Message] = []
        for byte in a.encoded + b.encoded { got += parser.append([byte]) }
        #expect(got == [a, b])
        #expect(parser.append(b.encoded + a.encoded) == [b, a])
        #expect(parser.append([0x09, 0x01, 0x01, 0x00, 0x00, 0x00]).isEmpty)
        #expect(parser.isCorrupt)
    }

    @Test func answersDiscovery() {
        let read: (GATTUUID) -> [UInt8]? = { _ in nil }
        let services = DirCon.respond(to: .init(id: 0x01, sequence: 7), services: table, read: read)
        #expect(services.reply == .init(id: 0x01, sequence: 7, payload: ftms.bytes))
        #expect(services.effect == nil)

        let chars = DirCon.respond(to: .init(id: 0x02, sequence: 8, payload: ftms.bytes), services: table, read: read)
        #expect(chars.reply.payload == ftms.bytes + feature.bytes + [0x01] + bikeData.bytes + [0x04] + controlPoint.bytes + [0x0A])

        let missing = DirCon.respond(to: .init(id: 0x02, sequence: 9, payload: GATTUUID(short: 0x180A).bytes),
                                     services: table, read: read)
        #expect(missing.reply == .init(id: 0x02, sequence: 9, responseCode: DirCon.ResponseCode.serviceNotFound))
    }

    @Test func answersReadWriteAndSubscribe() {
        let read: (GATTUUID) -> [UInt8]? = { $0 == feature ? [1, 2] : nil }
        let value = DirCon.respond(to: .init(id: 0x03, sequence: 1, payload: feature.bytes), services: table, read: read)
        #expect(value.reply.payload == feature.bytes + [1, 2])
        let notReadable = DirCon.respond(to: .init(id: 0x03, sequence: 2, payload: bikeData.bytes), services: table, read: read)
        #expect(notReadable.reply.responseCode == DirCon.ResponseCode.operationNotSupported)
        #expect(notReadable.reply.payload.isEmpty)

        let write = DirCon.respond(to: .init(id: 0x04, sequence: 3, payload: controlPoint.bytes + [0x00]), services: table, read: read)
        #expect(write.reply == .init(id: 0x04, sequence: 3, payload: controlPoint.bytes))
        #expect(write.effect == .write(controlPoint, [0x00]))
        let notWritable = DirCon.respond(to: .init(id: 0x04, sequence: 4, payload: bikeData.bytes + [0x00]), services: table, read: read)
        #expect(notWritable.reply.responseCode == DirCon.ResponseCode.operationNotSupported)
        #expect(notWritable.effect == nil)

        let on = DirCon.respond(to: .init(id: 0x05, sequence: 5, payload: bikeData.bytes + [1]), services: table, read: read)
        #expect(on.reply == .init(id: 0x05, sequence: 5, payload: bikeData.bytes))
        #expect(on.effect == .subscribe(bikeData, true))
        let indicate = DirCon.respond(to: .init(id: 0x05, sequence: 6, payload: controlPoint.bytes + [0]), services: table, read: read)
        #expect(indicate.effect == .subscribe(controlPoint, false))

        let unknownChar = DirCon.respond(to: .init(id: 0x05, sequence: 7, payload: GATTUUID(short: 0x2A63).bytes + [1]),
                                         services: table, read: read)
        #expect(unknownChar.reply.responseCode == DirCon.ResponseCode.characteristicNotFound)
        #expect(DirCon.respond(to: .init(id: 0x07, sequence: 8), services: table, read: read).reply
            == .init(id: 0x07, sequence: 8))
        #expect(DirCon.respond(to: .init(id: 0x42, sequence: 9), services: table, read: read).reply.responseCode
            == DirCon.ResponseCode.unknownMessageType)
    }
}

@Suite struct TrainerPacketTests {
    /// A Van Rysel D100 packet captured at 27.86 km/h and 137 W. Its flags declare speed and power
    /// only; the last ten bytes are undeclared vendor data.
    private let d100: [UInt8] = [0x40, 0x00, 0xE2, 0x0A, 0x89, 0x00, 0x08, 0x08, 0xCD, 0x29, 0x7A, 0x06, 0x1C, 0x00, 0xBB, 0x02]

    @Test func parsesD100BikeData() {
        #expect(TrainerPackets.parseIndoorBikeData(d100) == .init(speed: 27.86, cadence: nil, power: 137))
        #expect(TrainerPackets.parseIndoorBikeData([0x40]) == nil)
        #expect(TrainerPackets.parseIndoorBikeData([0x40, 0x00, 0xE2]) == nil)
    }

    @Test func insertsCadenceAfterSpeed() {
        let out = TrainerPackets.settingCadence(61.5, inIndoorBikeData: d100)
        #expect(out == [0x44, 0x00, 0xE2, 0x0A, 0x7B, 0x00] + Array(d100[4...]))
        #expect(TrainerPackets.parseIndoorBikeData(out) == .init(speed: 27.86, cadence: 61.5, power: 137))
        // A packet that already has the field gets it replaced, not duplicated.
        #expect(TrainerPackets.settingCadence(90, inIndoorBikeData: out) == [0x44, 0x00, 0xE2, 0x0A, 0xB4, 0x00] + Array(d100[4...]))
        // "More data" set: no speed field, so cadence comes straight after the flags.
        #expect(TrainerPackets.settingCadence(60, inIndoorBikeData: [0x41, 0x00, 0x89, 0x00]) == [0x45, 0x00, 0x78, 0x00, 0x89, 0x00])
    }

    @Test func marksCadenceAsSupported() {
        // The D100's feature value: average speed + power measurement, no cadence.
        #expect(TrainerPackets.addingCadenceFeature([0x01, 0x40, 0x00, 0x00, 0x0C, 0xA0, 0x00, 0x00])
            == [0x03, 0x40, 0x00, 0x00, 0x0C, 0xA0, 0x00, 0x00])
    }

    @Test func insertsCrankDataIntoPowerMeasurement() {
        // D100: pedal balance flag set, 137 W, balance 0.
        let out = TrainerPackets.settingCrankData(revolutions: 0x0102, eventTime: 0x0304, inPowerMeasurement: [0x01, 0x00, 0x89, 0x00, 0x00])
        #expect(out == [0x21, 0x00, 0x89, 0x00, 0x00, 0x02, 0x01, 0x04, 0x03])
        #expect(TrainerPackets.settingCrankData(revolutions: 5, eventTime: 6, inPowerMeasurement: out)
            == [0x21, 0x00, 0x89, 0x00, 0x00, 0x05, 0x00, 0x06, 0x00])
    }
}

@Suite struct CadenceTests {
    /// Speed (seconds, km/h) recorded from a Van Rysel D100 with a Zwift Cog: steady pedalling at
    /// about 77 rpm, then the rider stops at roughly 8 s and the flywheel coasts to a halt.
    private let stopTrace: [(Double, Double)] = [
        (0.14, 34.45), (0.44, 34.44), (0.64, 34.56), (0.94, 34.79), (1.14, 35.12), (1.44, 35.21), (1.64, 35.21),
        (1.94, 35.11), (2.14, 34.94), (2.44, 34.93), (2.64, 34.94), (2.94, 34.95), (3.20, 34.86), (3.50, 34.82),
        (3.80, 34.85), (3.90, 34.85), (4.20, 34.77), (4.40, 34.70), (4.70, 34.68), (5.00, 34.62), (5.30, 34.60),
        (5.40, 34.55), (5.70, 34.36), (5.90, 34.39), (6.20, 34.72), (6.60, 34.92), (6.80, 34.93), (6.90, 34.99),
        (7.30, 35.05), (7.40, 34.98), (7.70, 34.86), (8.00, 34.50), (8.30, 33.11), (8.40, 32.05), (8.70, 30.48),
        (8.90, 29.51), (9.20, 28.09), (9.50, 27.17), (9.80, 25.89), (9.90, 25.11), (10.20, 23.99), (10.40, 23.29),
        (10.70, 22.31), (11.00, 21.69), (11.30, 20.80), (11.40, 20.21), (11.70, 19.35), (11.90, 18.82),
        (12.20, 18.03), (12.40, 17.52), (12.70, 16.76), (12.90, 16.30), (13.20, 15.57), (13.40, 15.13),
        (13.70, 14.46), (13.90, 14.03), (14.14, 13.41), (14.44, 13.02), (14.64, 12.42), (14.94, 12.08),
        (15.14, 11.52), (15.44, 11.16), (15.64, 10.62), (15.94, 10.28), (16.24, 9.76), (16.44, 9.44),
        (16.64, 8.92), (16.94, 8.62), (17.14, 8.16), (17.54, 7.86), (17.64, 7.41), (18.03, 7.13), (18.14, 6.69),
        (18.53, 6.40), (18.64, 6.00), (19.03, 5.74), (19.14, 5.34), (19.43, 5.09), (19.63, 4.68), (20.03, 4.42),
        (20.13, 4.07), (20.43, 3.83), (20.63, 3.46), (20.93, 3.24), (21.13, 2.92), (21.43, 2.70), (21.63, 2.43),
        (21.93, 2.27), (22.13, 2.02), (22.43, 1.89), (22.63, 1.76), (22.93, 1.76), (23.13, 1.76), (23.43, 1.76),
        (23.63, 1.76), (23.93, 0.00), (24.13, 0.00), (24.43, 0.00), (24.63, 0.00), (24.93, 0.00), (25.13, 0.00),
        (25.43, 0.00), (25.63, 0.00)
    ]

    @Test func gearingMatchesMeasuredRide() {
        // Measured: 60 rpm on the big ring read 27.04 km/h.
        #expect(abs(Gearing().cadence(atSpeed: 27.04) - 60) < 1)
        #expect(abs(Gearing(chainringTeeth: 34).cadence(atSpeed: 27.04) - 88.4) < 1)
        #expect(Gearing(chainringTeeth: 0).cadence(atSpeed: 27) == 0)
    }

    @Test func readsZeroWhileCoasting() {
        var estimator = CadenceEstimator()
        var pedalling: [Double] = []
        var coasting: [Double] = []
        for (time, speed) in stopTrace {
            let cadence = estimator.update(speed: speed, at: time)
            if time < 7 { pedalling.append(cadence) }
            if time > 10 { coasting.append(cadence) }
        }
        #expect(pedalling.allSatisfy { (72...82).contains($0) })
        #expect(coasting.allSatisfy { $0 == 0 })
        #expect(estimator.cadence == 0)
    }

    @Test func resumesWhenPedallingAgain() {
        var estimator = CadenceEstimator()
        var time = 0.0
        func feed(_ speed: Double) -> Double {
            time += 0.25
            return estimator.update(speed: speed, at: time)
        }
        for _ in 0..<8 { _ = feed(30) }
        var speed = 30.0
        for _ in 0..<8 { speed *= 0.96; _ = feed(speed) } // about 15 % per second
        #expect(estimator.isCoasting)
        var last = 0.0
        for _ in 0..<8 { speed *= 1.03; last = feed(speed) }
        #expect(!estimator.isCoasting)
        #expect(abs(last - Gearing().cadence(atSpeed: speed)) < 0.01)
    }

    @Test func crankCountsRevolutions() {
        var crank = CrankSynthesizer()
        var time = 100.0
        crank.update(cadence: 90, at: time)
        for _ in 0..<40 { // ten seconds at 90 rpm
            time += 0.25
            crank.update(cadence: 90, at: time)
        }
        #expect(crank.revolutions == 15)
        // The 15th revolution completed exactly at t = 110 s.
        #expect(crank.eventTime == UInt16(truncatingIfNeeded: 110 * 1024))
        let before = (crank.revolutions, crank.eventTime)
        crank.update(cadence: 0, at: time + 5)
        #expect((crank.revolutions, crank.eventTime) == before)
    }

    @Test func injectorAddsCadenceToBothServices() {
        var injector = CadenceInjector()
        let packet: [UInt8] = [0x40, 0x00, 0x90, 0x0A, 0x80, 0x00] // 27.04 km/h, 128 W
        var out: [UInt8] = []
        for step in 0..<20 {
            out = injector.notification(TrainerPackets.indoorBikeData, packet, at: Double(step) * 0.25)
        }
        let parsed = TrainerPackets.parseIndoorBikeData(out)
        #expect(parsed?.speed == 27.04)
        #expect(parsed?.power == 128)
        #expect(abs((parsed?.cadence ?? 0) - 60) < 1)
        #expect(abs((injector.latest.cadence ?? 0) - 60) < 1)

        let power = injector.notification(TrainerPackets.cyclingPowerMeasurement, [0x01, 0x00, 0x80, 0x00, 0x00], at: 5)
        #expect(power.count == 9)
        #expect(power[0] == 0x21)
        #expect(Int(power[5]) | Int(power[6]) << 8 == 4) // 4.75 s at 60 rpm

        #expect(injector.readValue(TrainerPackets.fitnessMachineFeature, [0x01, 0x40]) == [0x03, 0x40])
        let other = GATTUUID(short: 0x2AD9)
        #expect(injector.notification(other, [0x80, 0x00, 0x01], at: 6) == [0x80, 0x00, 0x01])
        #expect(injector.readValue(other, [9]) == [9])
    }
}

@Suite(.serialized) @MainActor struct DirConServerTests {
    /// Connects to a server on localhost and collects everything it sends.
    private final class TestClient: @unchecked Sendable {
        let connection: NWConnection
        private let lock = NSLock()
        private var parser = DirCon.StreamParser()
        private var received: [DirCon.Message] = []

        init(port: UInt16) {
            connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            connection.start(queue: .global())
            receive()
        }

        private func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, error in
                guard let self else { return }
                if let data {
                    self.lock.withLock { self.received += self.parser.append([UInt8](data)) }
                }
                if !done, error == nil { self.receive() }
            }
        }

        func send(_ message: DirCon.Message) {
            connection.send(content: Data(message.encoded), completion: .contentProcessed { _ in })
        }

        var messages: [DirCon.Message] { lock.withLock { received } }
    }

    private func wait(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test func servesGATTTableAndForwardsData() async {
        let server = DirConServer(serviceName: "Test", serialNumber: "abc123", advertise: false)
        var writes: [(GATTUUID, [UInt8])] = []
        server.readValue = { $0 == feature ? [0x03, 0x40] : nil }
        server.onWrite = { writes.append(($0, $1)) }
        server.start(services: table, port: 0)
        defer { server.stop() }
        var port: UInt16 = 0
        #expect(await wait {
            if case .ready(let p) = server.state { port = p; return true }
            return false
        })

        let client = TestClient(port: port)
        defer { client.connection.cancel() }
        #expect(await wait { server.clientCount == 1 })

        // Not subscribed yet: nothing is pushed.
        server.notify(bikeData, [0x44, 0x00])
        client.send(.init(id: 0x01, sequence: 1))
        client.send(.init(id: 0x03, sequence: 2, payload: feature.bytes))
        client.send(.init(id: 0x05, sequence: 3, payload: bikeData.bytes + [1]))
        client.send(.init(id: 0x04, sequence: 4, payload: controlPoint.bytes + [0x00]))
        #expect(await wait { client.messages.count == 4 })
        #expect(client.messages == [
            .init(id: 0x01, sequence: 1, payload: ftms.bytes),
            .init(id: 0x03, sequence: 2, payload: feature.bytes + [0x03, 0x40]),
            .init(id: 0x05, sequence: 3, payload: bikeData.bytes),
            .init(id: 0x04, sequence: 4, payload: controlPoint.bytes),
        ])
        #expect(writes.count == 1)
        #expect(writes.first?.0 == controlPoint)
        #expect(writes.first?.1 == [0x00])

        server.notify(bikeData, [0x44, 0x00, 0x01])
        server.notify(controlPoint, [0x80, 0x00, 0x01]) // not subscribed
        #expect(await wait { client.messages.count == 5 })
        #expect(client.messages.last == .notification(bikeData, [0x44, 0x00, 0x01]))
    }
}
