"""Keyboard presets for trainer apps.

Keys and descriptions come from BikeControl's per-app keymaps (lib/utils/keymap/apps/*.dart in
github.com/OpenBikeControl/bikecontrol). Apps that BikeControl only drives through a network or
Bluetooth protocol have no keyboard shortcuts, so they aren't listed; use "Other app" for those.

Button assignments follow BikeControl's defaults, with one change: wherever the app has a
shift-down key, the right puck's B also shifts down, because Zwift locks the Click v2's left puck.
"""

from __future__ import annotations

from dataclasses import dataclass, field

from .buttons import ControllerButton as B
from .keys import KeyCombo
from .mapping import ButtonMapping, MappingProfile, PressAction

TAP, HOLD, REPEAT = PressAction.TAP, PressAction.HOLD, PressAction.REPEAT

#: Ride and Click v1 buttons copy the mapping of the Click v2 button with the same job.
_EQUIVALENTS: dict[B, B] = {
    B.SHIFT_DOWN_RIGHT: B.SHIFT_UP_RIGHT,
    B.POWER_UP_RIGHT: B.SHIFT_UP_RIGHT,
    B.CLICK_PLUS: B.SHIFT_UP_RIGHT,
    B.SHIFT_DOWN_LEFT: B.SHIFT_UP_LEFT,
    B.POWER_UP_LEFT: B.SHIFT_UP_LEFT,
    B.CLICK_MINUS: B.SHIFT_UP_LEFT,
}


@dataclass(frozen=True)
class AppPreset:
    id: str
    name: str
    #: How the app runs on Linux, shown under the picker.
    linux_note: str
    #: Every keyboard shortcut known for the app: key → what it does.
    shortcuts: dict[str, str]
    #: Click v2 button → (key, behaviour). Ride / Click v1 buttons are derived from these.
    buttons: dict[B, tuple[str, PressAction]] = field(default_factory=dict)
    #: Key mapped to the Zwift Ride's on/off buttons, if any.
    toggle_ui: str | None = None

    def describe(self, combo: KeyCombo | None) -> str | None:
        """What `combo` does in this app, or None if it isn't a known shortcut."""
        if combo is None:
            return None
        for key, description in self.shortcuts.items():
            if KeyCombo.parse(key) == combo:
                return description
        return None

    def profile(self, base: MappingProfile | None = None) -> MappingProfile:
        """A profile with this app's default mappings, keeping `base`'s repeat timing."""
        mappings = {button: ButtonMapping(KeyCombo.parse(key), action) for button, (key, action) in self.buttons.items()}
        for button, source in _EQUIVALENTS.items():
            if source in mappings:
                mappings[button] = mappings[source]
        if self.toggle_ui:
            for button in (B.ON_OFF_LEFT, B.ON_OFF_RIGHT):
                mappings[button] = ButtonMapping(KeyCombo.parse(self.toggle_ui), TAP)
        base = base or MappingProfile()
        return MappingProfile(mappings, self.id, base.repeat_delay_ms, base.repeat_interval_ms)


PRESETS: list[AppPreset] = [
    AppPreset(
        id="zwift",
        name="Zwift",
        linux_note="Runs through Wine/Proton. Zwift has no keyboard shortcut for shifting: pair the Click "
                   "with Zwift Companion for gears and use BikeShifters for navigation.",
        shortcuts={
            "↑": "Open the action bar",
            "↓": "U-turn",
            "←": "Turn left at the next junction / steer left (hold)",
            "→": "Turn right at the next junction / steer right (hold)",
            "Space": "Use power-up",
            "Return": "Select",
            "Esc": "Back / menu",
        },
        buttons={
            B.NAVIGATION_UP: ("↑", TAP),
            B.NAVIGATION_DOWN: ("↓", TAP),
            B.NAVIGATION_LEFT: ("←", HOLD),
            B.NAVIGATION_RIGHT: ("→", HOLD),
            B.Y: ("Space", TAP),
            B.A: ("Return", TAP),
            B.B: ("Esc", TAP),
        },
    ),
    AppPreset(
        id="biketerra",
        name="Biketerra",
        linux_note="Runs in the browser (Chrome or Chromium). Keep the Biketerra tab focused.",
        shortcuts={
            "W": "Shift up – harder gear",
            "S": "Shift down – easier gear",
            "←": "Navigate left",
            "→": "Navigate right",
            "U": "Show / hide the on-screen UI",
        },
        buttons={
            B.SHIFT_UP_RIGHT: ("W", REPEAT),
            B.SHIFT_UP_LEFT: ("S", REPEAT),
            B.B: ("S", REPEAT),
            B.NAVIGATION_LEFT: ("←", TAP),
            B.NAVIGATION_RIGHT: ("→", TAP),
            B.Y: ("U", TAP),
        },
        toggle_ui="U",
    ),
    AppPreset(
        id="trainingpeaks",
        name="TrainingPeaks Virtual",
        linux_note="No Linux version. It may run through Wine/Proton.",
        shortcuts={
            "Num +": "Shift up – harder gear",
            "Num -": "Shift down – easier gear",
            "←": "Steer left (hold)",
            "→": "Steer right (hold)",
            "↑": "Up",
            "H": "Show / hide the on-screen UI",
            "Page Up": "Increase resistance",
            "Page Down": "Decrease resistance",
        },
        buttons={
            B.SHIFT_UP_RIGHT: ("Num +", REPEAT),
            B.SHIFT_UP_LEFT: ("Num -", REPEAT),
            B.B: ("Num -", REPEAT),
            B.NAVIGATION_LEFT: ("←", HOLD),
            B.NAVIGATION_RIGHT: ("→", HOLD),
            B.NAVIGATION_UP: ("↑", TAP),
            B.Y: ("H", TAP),
        },
        toggle_ui="H",
    ),
    AppPreset(
        id="rouvy",
        name="Rouvy",
        linux_note="No Linux version. It may run through Wine/Proton.",
        shortcuts={
            ".": "Shift up – harder gear",
            ",": "Shift down – easier gear",
            "B": "Back",
            "K": "Give kudos",
            "Z": "Pause",
        },
        buttons={
            B.SHIFT_UP_RIGHT: (".", REPEAT),
            B.SHIFT_UP_LEFT: (",", REPEAT),
            B.B: (",", REPEAT),
            B.A: ("B", TAP),
            B.Y: ("K", TAP),
            B.Z: ("Z", TAP),
        },
    ),
    AppPreset(
        id="mywhoosh",
        name="MyWhoosh",
        linux_note="No Linux version, and it doesn't run under Wine. Included so a profile from the Mac app "
                   "can be reused.",
        shortcuts={
            "K": "Shift up – harder gear",
            "I": "Shift down – easier gear",
            "A": "Steer left (hold)",
            "D": "Steer right (hold)",
            "←": "Steer / navigate left (hold)",
            "→": "Steer / navigate right (hold)",
            "H": "Show / hide the on-screen UI",
            "1": "Emote: Peace",
            "2": "Emote: Wave",
            "3": "Emote: Fist Bump",
            "4": "Emote: Dab",
            "5": "Emote: Elbow Flick",
            "6": "Emote: Toast",
            "7": "Emote: Thumbs Up",
        },
        buttons={
            B.SHIFT_UP_RIGHT: ("K", REPEAT),
            B.SHIFT_UP_LEFT: ("I", REPEAT),
            B.B: ("I", REPEAT),
            B.NAVIGATION_LEFT: ("A", HOLD),
            B.NAVIGATION_RIGHT: ("D", HOLD),
            B.Y: ("H", TAP),
        },
        toggle_ui="H",
    ),
    AppPreset(
        id="tacx",
        name="Tacx Training",
        linux_note="No Linux version. Esc quits the workout, so it isn't assigned to a button.",
        shortcuts={
            "Space": "Pause / resume",
            "Esc": "Quit training",
            "L": "Skip step",
            "Tab": "Change view",
            "↑": "Increase difficulty",
            "↓": "Decrease difficulty",
            "←": "Previous screen",
            "→": "Next screen",
        },
        buttons={
            B.Z: ("Space", TAP),
            B.Y: ("L", TAP),
            B.A: ("Tab", TAP),
            B.NAVIGATION_UP: ("↑", REPEAT),
            B.NAVIGATION_DOWN: ("↓", REPEAT),
            B.NAVIGATION_LEFT: ("←", TAP),
            B.NAVIGATION_RIGHT: ("→", TAP),
        },
        toggle_ui="Tab",
    ),
    AppPreset(
        id="custom",
        name="Other app",
        linux_note="No preset. Record the keys your app uses for each button.",
        shortcuts={},
    ),
]

PRESETS_BY_ID: dict[str, AppPreset] = {p.id: p for p in PRESETS}
DEFAULT_PRESET = PRESETS_BY_ID["zwift"]


def preset(app_id: str) -> AppPreset:
    return PRESETS_BY_ID.get(app_id, PRESETS_BY_ID["custom"])
