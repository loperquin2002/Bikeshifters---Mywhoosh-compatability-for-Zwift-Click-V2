import Foundation
import Testing
@testable import BikeShiftersCore

@Suite struct MappingTests {
    @Test func trackerEmitsEdgesOnlyOnChange() {
        var tracker = ButtonStateTracker()
        #expect(tracker.update([.shiftUpRight]) == [.pressed(.shiftUpRight)])
        #expect(tracker.update([.shiftUpRight]) == []) // repeated frame
        #expect(tracker.update([.shiftUpRight, .b]) == [.pressed(.b)])
        #expect(tracker.update([.b]) == [.released(.shiftUpRight)])
        #expect(tracker.reset() == [.released(.b)])
        #expect(tracker.pressed.isEmpty)
    }

    @Test func myWhooshDefaults() {
        let profile = MappingProfile.myWhooshDefault
        #expect(profile.mapping(for: .shiftUpRight).combo?.displayName == "K")
        #expect(profile.mapping(for: .shiftUpLeft).combo?.displayName == "I")
        #expect(profile.mapping(for: .b).combo?.displayName == "I")
        #expect(profile.mapping(for: .navigationLeft) == ButtonMapping(combo: KeyCombo(keyCode: 0x00), direct: .steerLeft, action: .hold))
        #expect(profile.mapping(for: .z).combo == nil)
        #expect(profile.targetAppName == "MyWhoosh")
    }

    @Test func profileRoundTripsThroughJSON() throws {
        var profile = MappingProfile.myWhooshDefault
        profile.mappings[.z] = ButtonMapping(combo: KeyCombo(keyCode: 0x12, modifiers: [.command, .shift]), action: .tap)
        profile.repeatIntervalMs = 250
        let data = try JSONEncoder().encode(profile)
        // Button names are readable dictionary keys rather than an opaque array.
        #expect(String(decoding: data, as: UTF8.self).contains("\"shiftUpRight\""))
        #expect(try JSONDecoder().decode(MappingProfile.self, from: data) == profile)
    }

    @Test func comboDisplayNames() {
        #expect(KeyCombo(keyCode: 0x28, modifiers: [.command, .shift, .control, .option]).displayName == "⌃⌥⇧⌘K")
        #expect(KeyCombo(keyCode: 0x7E).displayName == "↑")
        #expect(KeyCodes.code(named: "k") == 0x28)
    }
}

@Suite struct MyWhooshShortcutTests {
    @Test func describesKnownKeys() {
        #expect(MyWhooshShortcuts.action(for: KeyCombo(keyCode: KeyCodes.code(named: "K")!)) == "Shift up – harder gear")
        #expect(MyWhooshShortcuts.action(for: KeyCombo(keyCode: KeyCodes.code(named: "I")!)) == "Shift down – easier gear")
        #expect(MyWhooshShortcuts.action(for: KeyCombo(keyCode: KeyCodes.code(named: "7")!)) == "Emote: Thumbs Up")
    }

    @Test func unknownOrModifiedKeysHaveNoAction() {
        #expect(MyWhooshShortcuts.action(for: KeyCombo(keyCode: KeyCodes.code(named: "Q")!)) == nil)
        #expect(MyWhooshShortcuts.action(for: KeyCombo(keyCode: KeyCodes.code(named: "K")!, modifiers: .shift)) == nil)
    }

    @Test func everyDefaultBindingIsAKnownShortcut() {
        for (_, mapping) in MappingProfile.myWhooshDefault.mappings {
            #expect(MyWhooshShortcuts.action(for: mapping.combo!) != nil)
        }
    }
}
