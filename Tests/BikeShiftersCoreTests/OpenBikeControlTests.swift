import Foundation
import Network
import Testing
@testable import BikeShiftersCore

/// MyWhoosh-style App Information message.
private func appInfo(_ buttons: [UInt8], id: String = "mywhoosh", version: String = "6.3.0") -> [UInt8] {
    [0x04, 0x01, UInt8(id.utf8.count)] + Array(id.utf8) + [UInt8(version.utf8.count)] + Array(version.utf8)
        + [UInt8(buttons.count)] + buttons
}

@Suite struct OpenBikeControlProtocolTests {
    @Test func encodesSpecExamples() {
        #expect(OpenBikeControl.encode([.init(.shiftUp, pressed: true)]) == [0x01, 0x01, 0x01])
        #expect(OpenBikeControl.encode([.init(.shiftUp, pressed: true), .init(.shiftDown, pressed: false)])
            == [0x01, 0x01, 0x01, 0x02, 0x00])
    }

    @Test func batchesNeverMergePressAndRelease() {
        var queue: [OpenBikeControl.Change] = [
            .init(.shiftUp, pressed: true), .init(.steerLeft, pressed: true),
            .init(.shiftUp, pressed: false), .init(.steerLeft, pressed: false),
        ]
        #expect(OpenBikeControl.nextBatch(from: &queue).map(\.pressed) == [true, true])
        #expect(OpenBikeControl.nextBatch(from: &queue).map(\.pressed) == [false, false])
        #expect(queue.isEmpty)
    }

    @Test func parsesSplitAndMergedMessages() {
        let info = appInfo([0x01, 0x02])
        let expected = OpenBikeControl.Incoming.appInfo(.init(appID: "mywhoosh", version: "6.3.0", buttonIDs: [1, 2]))
        var parser = OpenBikeControl.StreamParser()
        var got: [OpenBikeControl.Incoming] = []
        for byte in info { got += parser.append([byte]) }
        #expect(got == [expected])
        #expect(parser.append([0x03, 0x01, 0x00, 0x00] + info) == [.haptic, expected])
        #expect(parser.append([0x77, 0x01]) == [.unknown([0x77, 0x01])])
        #expect(parser.append([0x04, 0x09, 0x00]) == [.unknown([0x04, 0x09, 0x00])])
        #expect(parser.append(info) == [expected]) // recovers
    }

    @Test func supportedButtons() {
        let some = OpenBikeControl.AppInfo(appID: "x", version: "1", buttonIDs: [0x01])
        #expect(some.supports(.shiftUp) && !some.supports(.hudToggle))
        #expect(OpenBikeControl.AppInfo(appID: "x", version: "1", buttonIDs: []).supports(.hudToggle))
    }
}

@Suite struct ProfileMigrationTests {
    /// A profile exactly as the app saved it before OpenBikeControl mode, with customisations.
    @Test func oldProfileKeepsCustomMappingsAndGainsActions() throws {
        let json = #"{"onlyWhenTargetFrontmost":false,"targetAppName":"Other","repeatDelayMs":500,"repeatIntervalMs":250,"mappings":{"z":{"action":"tap","combo":{"keyCode":40,"modifiers":0}},"b":{"action":"hold","combo":{"keyCode":12,"modifiers":0}},"a":{"action":"tap"}}}"#
        let profile = try JSONDecoder().decode(MappingProfile.self, from: Data(json.utf8))
        #expect(profile.outputMode == .openBikeControl)
        #expect(profile.mapping(for: .z) == ButtonMapping(combo: KeyCombo(keyCode: 40), direct: .shiftUp, action: .tap))
        #expect(profile.mapping(for: .b) == ButtonMapping(combo: KeyCombo(keyCode: 12), direct: nil, action: .hold))
        #expect(profile.targetAppName == "Other" && profile.repeatDelayMs == 500 && !profile.onlyWhenTargetFrontmost)
    }

    @Test func clearedActionStaysClearedAfterSaving() throws {
        var profile = MappingProfile.myWhooshDefault
        profile.mappings[.b]?.direct = nil
        let again = try JSONDecoder().decode(MappingProfile.self, from: JSONEncoder().encode(profile))
        #expect(again == profile)
    }
}

/// End-to-end over a real loopback socket.
@MainActor
@Suite(.serialized) struct OpenBikeControlServerTests {
    private final class Chunks: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [[UInt8]] = []
        func add(_ data: Data) { lock.withLock { stored.append([UInt8](data)) } }
        var all: [[UInt8]] { lock.withLock { stored } }
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<150 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private func started() async throws -> (OpenBikeControlServer, NWEndpoint.Port) {
        let server = OpenBikeControlServer(deviceID: "test", advertise: false)
        server.start(port: 0)
        #expect(await waitUntil { if case .ready = server.state { true } else { false } })
        guard case .ready(let port) = server.state else { throw CancellationError() }
        return (server, NWEndpoint.Port(rawValue: port)!)
    }

    private func connect(_ port: NWEndpoint.Port) -> (NWConnection, Chunks) {
        let connection = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        let chunks = Chunks()
        @Sendable func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, done, error in
                if let data { chunks.add(data) }
                if !done && error == nil { receive() }
            }
        }
        receive()
        connection.start(queue: .global())
        return (connection, chunks)
    }

    @Test func pressAndReleaseArriveAsSeparateMessages() async throws {
        let (server, port) = try await started()
        #expect(server.send(.shiftUp, pressed: true) == .noClient)
        let (client, chunks) = connect(port)
        #expect(await waitUntil { server.isConnected })
        #expect(server.send(.shiftUp, pressed: true) == .sent)
        #expect(server.send(.shiftUp, pressed: false) == .sent)
        #expect(await waitUntil { chunks.all.count == 2 })
        #expect(chunks.all == [[0x01, 0x01, 0x01], [0x01, 0x01, 0x00]])
        client.cancel()
        #expect(await waitUntil { !server.isConnected })
        server.stop()
    }

    @Test func respectsAppInfo() async throws {
        let (server, port) = try await started()
        let (client, chunks) = connect(port)
        client.send(content: Data(appInfo([0x01, 0x02])), completion: .idempotent)
        #expect(await waitUntil { server.appInfo != nil })
        #expect(server.appInfo?.appID == "mywhoosh")
        #expect(server.send(.hudToggle, pressed: true) == .unsupported)
        #expect(server.send(.shiftDown, pressed: true) == .sent)
        #expect(await waitUntil { chunks.all == [[0x01, 0x02, 0x01]] })
        client.cancel()
        #expect(await waitUntil { server.appInfo == nil })
        server.stop()
    }

    @Test func portInUseFallsBack() async throws {
        let (first, port) = try await started()
        let second = OpenBikeControlServer(deviceID: "test2", advertise: false)
        second.start(port: port.rawValue)
        #expect(await waitUntil { if case .ready = second.state { true } else { false } })
        #expect(second.state != .ready(port: port.rawValue))
        first.stop(); second.stop()
        #expect(second.state == .stopped)
    }

    @Test func canRestart() async throws {
        let (server, _) = try await started()
        server.stop()
        server.start(port: 0)
        #expect(await waitUntil { if case .ready = server.state { true } else { false } })
        server.stop()
    }
}
