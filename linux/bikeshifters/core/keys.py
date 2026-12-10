"""Key combos using Linux evdev key codes (KEY_* from linux/input-event-codes.h).

Like macOS virtual key codes these name physical key positions, so they are layout-independent:
"K" means the key where K sits on a US keyboard. The codes are duplicated here so the core module
doesn't need python-evdev.
"""

from __future__ import annotations

from dataclasses import dataclass
from enum import Flag

KEY_LEFTCTRL = 29
KEY_LEFTSHIFT = 42
KEY_LEFTALT = 56
KEY_LEFTMETA = 125

#: Key codes that are modifiers (or lock keys) themselves and can't be the main key of a combo.
MODIFIER_CODES = frozenset({29, 42, 54, 56, 58, 97, 100, 125, 126})

#: Named keys, in the order they're offered in the picker.
ALL_KEYS: list[tuple[int, str]] = [
    # Letters
    (30, "A"), (48, "B"), (46, "C"), (32, "D"), (18, "E"), (33, "F"), (34, "G"), (35, "H"),
    (23, "I"), (36, "J"), (37, "K"), (38, "L"), (50, "M"), (49, "N"), (24, "O"), (25, "P"),
    (16, "Q"), (19, "R"), (31, "S"), (20, "T"), (22, "U"), (47, "V"), (17, "W"), (45, "X"),
    (21, "Y"), (44, "Z"),
    # Digits
    (11, "0"), (2, "1"), (3, "2"), (4, "3"), (5, "4"), (6, "5"), (7, "6"), (8, "7"), (9, "8"), (10, "9"),
    # Arrows & navigation
    (103, "↑"), (108, "↓"), (105, "←"), (106, "→"),
    (102, "Home"), (107, "End"), (104, "Page Up"), (109, "Page Down"), (110, "Insert"),
    # Whitespace & editing
    (57, "Space"), (28, "Return"), (15, "Tab"), (1, "Esc"), (14, "Backspace"), (111, "Delete"),
    # Punctuation
    (12, "-"), (13, "="), (26, "["), (27, "]"), (43, "\\"), (39, ";"), (40, "'"),
    (51, ","), (52, "."), (53, "/"), (41, "`"),
    # Function keys
    (59, "F1"), (60, "F2"), (61, "F3"), (62, "F4"), (63, "F5"), (64, "F6"),
    (65, "F7"), (66, "F8"), (67, "F9"), (68, "F10"), (87, "F11"), (88, "F12"),
    # Keypad
    (82, "Num 0"), (79, "Num 1"), (80, "Num 2"), (81, "Num 3"), (75, "Num 4"),
    (76, "Num 5"), (77, "Num 6"), (71, "Num 7"), (72, "Num 8"), (73, "Num 9"),
    (78, "Num +"), (74, "Num -"), (55, "Num *"), (98, "Num /"), (96, "Num Enter"), (83, "Num ."),
]

_NAMES_BY_CODE: dict[int, str] = {}
for _code, _name in ALL_KEYS:
    _NAMES_BY_CODE.setdefault(_code, _name)

_ALIASES = {
    "up": 103, "down": 108, "left": 105, "right": 106,
    "enter": 28, "escape": 1, "pageup": 104, "pagedown": 109, "pgup": 104, "pgdn": 109,
}


def key_name(code: int) -> str:
    return _NAMES_BY_CODE.get(code, f"Key {code}")


def key_code(name: str) -> int | None:
    """The code for a key name (case-insensitive), "Key <n>", or a few aliases like "Up"."""
    folded = name.strip().casefold()
    for code, n in ALL_KEYS:
        if n.casefold() == folded:
            return code
    if folded in _ALIASES:
        return _ALIASES[folded]
    if folded.startswith("key "):
        try:
            return int(folded[4:])
        except ValueError:
            return None
    return None


class Modifiers(Flag):
    NONE = 0
    CTRL = 1
    ALT = 2
    SHIFT = 4
    SUPER = 8


#: Display order, name and (left-hand) key code of each modifier.
_MODIFIERS: list[tuple[Modifiers, str, int]] = [
    (Modifiers.CTRL, "Ctrl", KEY_LEFTCTRL),
    (Modifiers.ALT, "Alt", KEY_LEFTALT),
    (Modifiers.SHIFT, "Shift", KEY_LEFTSHIFT),
    (Modifiers.SUPER, "Super", KEY_LEFTMETA),
]


@dataclass(frozen=True)
class KeyCombo:
    """A key plus optional modifiers, e.g. Shift+K."""

    code: int
    modifiers: Modifiers = Modifiers.NONE

    @property
    def modifier_codes(self) -> list[int]:
        """Modifier key codes in press order."""
        return [code for flag, _, code in _MODIFIERS if flag in self.modifiers]

    @property
    def display_name(self) -> str:
        parts = [name for flag, name, _ in _MODIFIERS if flag in self.modifiers]
        return "+".join(parts + [key_name(self.code)])

    def __str__(self) -> str:
        return self.display_name

    @classmethod
    def parse(cls, text: str) -> KeyCombo:
        """Parse "Ctrl+Shift+K", "K" or "Num +". Raises ValueError if it isn't a known key."""
        text = text.strip()
        # "Num +" is the only key name containing "+", so split it off before splitting on "+".
        if text.casefold().endswith("num +"):
            head, key = text[:-5].rstrip().removesuffix("+"), "Num +"
        else:
            head, _, key = text.rpartition("+")
        modifiers = Modifiers.NONE
        for part in filter(None, (p.strip() for p in head.split("+"))):
            match = next((flag for flag, name, _ in _MODIFIERS if name.casefold() == part.casefold()), None)
            if match is None:
                match = {"control": Modifiers.CTRL, "meta": Modifiers.SUPER, "win": Modifiers.SUPER}.get(part.casefold())
            if match is None:
                raise ValueError(f"unknown modifier {part!r} in {text!r}")
            modifiers |= match
        code = key_code(key)
        if code is None:
            raise ValueError(f"unknown key {key!r} in {text!r}")
        return cls(code, modifiers)
