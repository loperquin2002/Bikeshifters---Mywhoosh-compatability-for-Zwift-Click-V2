"""Every button the Zwift controller protocol can report."""

from __future__ import annotations

from enum import Enum


class ControllerButton(str, Enum):
    # Values match the macOS app's raw values, so saved profiles look the same on both.
    # Zwift Click v2, left puck
    NAVIGATION_UP = "navigationUp"
    NAVIGATION_LEFT = "navigationLeft"
    NAVIGATION_RIGHT = "navigationRight"
    NAVIGATION_DOWN = "navigationDown"
    SHIFT_UP_LEFT = "shiftUpLeft"  # the "−" button on the Click v2 left puck
    # Zwift Click v2, right puck
    Y = "y"
    Z = "z"
    A = "a"
    B = "b"
    SHIFT_UP_RIGHT = "shiftUpRight"  # the "+" button on the Click v2 right puck
    # Zwift Ride only
    SHIFT_DOWN_LEFT = "shiftDownLeft"
    SHIFT_DOWN_RIGHT = "shiftDownRight"
    POWER_UP_LEFT = "powerUpLeft"
    POWER_UP_RIGHT = "powerUpRight"
    ON_OFF_LEFT = "onOffLeft"
    ON_OFF_RIGHT = "onOffRight"
    # Zwift Click (v1)
    CLICK_PLUS = "clickPlus"
    CLICK_MINUS = "clickMinus"

    @property
    def ride_mask(self) -> int | None:
        """Bit in the Ride/Click v2 `RideKeyPadStatus.buttonMap`. Active-low: 0 means pressed."""
        return _RIDE_MASKS.get(self)

    @property
    def display_name(self) -> str:
        return _DISPLAY_NAMES[self]


B_ = ControllerButton
_RIDE_MASKS: dict[ControllerButton, int] = {
    B_.NAVIGATION_LEFT: 0x00001,
    B_.NAVIGATION_UP: 0x00002,
    B_.NAVIGATION_RIGHT: 0x00004,
    B_.NAVIGATION_DOWN: 0x00008,
    B_.A: 0x00010,
    B_.B: 0x00020,
    B_.Y: 0x00040,
    B_.Z: 0x00080,
    B_.SHIFT_UP_LEFT: 0x00100,
    B_.SHIFT_DOWN_LEFT: 0x00200,
    B_.POWER_UP_LEFT: 0x00400,
    B_.ON_OFF_LEFT: 0x00800,
    B_.SHIFT_UP_RIGHT: 0x01000,
    B_.SHIFT_DOWN_RIGHT: 0x02000,
    B_.POWER_UP_RIGHT: 0x04000,
    B_.ON_OFF_RIGHT: 0x08000,
}

_DISPLAY_NAMES: dict[ControllerButton, str] = {
    B_.NAVIGATION_UP: "Left ▲",
    B_.NAVIGATION_LEFT: "Left ◀",
    B_.NAVIGATION_RIGHT: "Left ▶",
    B_.NAVIGATION_DOWN: "Left ▼",
    B_.SHIFT_UP_LEFT: "Left − (minus)",
    B_.Y: "Right Y",
    B_.Z: "Right Z",
    B_.A: "Right A",
    B_.B: "Right B",
    B_.SHIFT_UP_RIGHT: "Right + (plus)",
    B_.SHIFT_DOWN_LEFT: "Ride: left shift down",
    B_.SHIFT_DOWN_RIGHT: "Ride: right shift down",
    B_.POWER_UP_LEFT: "Ride: left power-up",
    B_.POWER_UP_RIGHT: "Ride: right power-up",
    B_.ON_OFF_LEFT: "Ride: left on/off",
    B_.ON_OFF_RIGHT: "Ride: right on/off",
    B_.CLICK_PLUS: "Click v1 +",
    B_.CLICK_MINUS: "Click v1 −",
}

RIDE_BUTTONS: list[ControllerButton] = [b for b in ControllerButton if b.ride_mask is not None]

#: Buttons physically present on a Zwift Click v2, in on-device layout order.
CLICK_V2_BUTTONS: list[ControllerButton] = [
    B_.NAVIGATION_UP, B_.NAVIGATION_LEFT, B_.NAVIGATION_RIGHT, B_.NAVIGATION_DOWN, B_.SHIFT_UP_LEFT,
    B_.Y, B_.Z, B_.A, B_.B, B_.SHIFT_UP_RIGHT,
]
