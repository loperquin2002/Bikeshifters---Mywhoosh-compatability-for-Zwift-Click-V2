"""Zwift controller BLE protocol (Click, Click v2, Ride, Play), as reverse-engineered by the
open-source BikeControl and qdomyos-zwift projects. Port of the macOS app's ZwiftProtocol.swift."""

from __future__ import annotations

from dataclasses import dataclass
from enum import Enum, IntEnum

from . import protobuf
from .buttons import RIDE_BUTTONS, ControllerButton

# MARK: GATT

#: Bluetooth SIG company identifier for Zwift, found in manufacturer data.
COMPANY_ID = 0x094A
#: Service used by Ride / Click v2 firmware (16-bit SIG UUID 0xFC82).
RIDE_SERVICE_UUID = "0000fc82-0000-1000-8000-00805f9b34fb"
#: Service used by older Click / Play firmware.
LEGACY_SERVICE_UUID = "00000001-19ca-4651-86e5-fa29dcdd09d1"
SERVICE_UUIDS = (RIDE_SERVICE_UUID, LEGACY_SERVICE_UUID)
#: Notifications: button events, battery.
ASYNC_CHARACTERISTIC_UUID = "00000002-19ca-4651-86e5-fa29dcdd09d1"
#: Write-without-response: commands to the controller.
SYNC_RX_CHARACTERISTIC_UUID = "00000003-19ca-4651-86e5-fa29dcdd09d1"
#: Indications: command responses.
SYNC_TX_CHARACTERISTIC_UUID = "00000004-19ca-4651-86e5-fa29dcdd09d1"

# MARK: Handshake

RIDE_ON = b"RideOn"
#: Suffix the Click v2 echoes after "RideOn" (and which BikeControl sends in split mode).
CLICK_V2_START_SUFFIX = bytes([0x02, 0x03])
#: Sent after "RideOn" when the controller has been unlocked by the Zwift app.
UNLOCKED_FOLLOW_UP = bytes([0xFF, 0x04, 0x00])


class HandshakeMode(str, Enum):
    #: "RideOn 02 03": BikeControl's default for each Click v2 puck. The right puck works;
    #: the left puck stays locked to Zwift unless it was unlocked recently.
    CLICK_V2_SPLIT = "clickV2Split"
    #: "RideOn" then "FF 04 00": for a controller unlocked through the Zwift app (lasts ~24 h).
    UNLOCKED_BY_ZWIFT = "unlockedByZwift"
    #: Plain "RideOn": Zwift Ride and older firmware.
    PLAIN = "plain"

    @property
    def label(self) -> str:
        return {
            HandshakeMode.CLICK_V2_SPLIT: "Click v2 (default)",
            HandshakeMode.UNLOCKED_BY_ZWIFT: "Unlocked by Zwift app",
            HandshakeMode.PLAIN: "Plain RideOn (Ride / older)",
        }[self]

    @property
    def packets(self) -> list[bytes]:
        return {
            HandshakeMode.CLICK_V2_SPLIT: [RIDE_ON + CLICK_V2_START_SUFFIX],
            HandshakeMode.UNLOCKED_BY_ZWIFT: [RIDE_ON, UNLOCKED_FOLLOW_UP],
            HandshakeMode.PLAIN: [RIDE_ON],
        }[self]


# MARK: Advertising


class DeviceType(IntEnum):
    PLAY_RIGHT = 0x02
    PLAY_LEFT = 0x03
    RIDE_RIGHT = 0x07
    RIDE_LEFT = 0x08
    CLICK = 0x09
    CLICK_V2_RIGHT = 0x0A
    CLICK_V2_LEFT = 0x0B
    PLAY_FW2 = 0x0E

    @property
    def label(self) -> str:
        return {
            DeviceType.PLAY_RIGHT: "Zwift Play (right)",
            DeviceType.PLAY_LEFT: "Zwift Play (left)",
            DeviceType.RIDE_RIGHT: "Zwift Ride (right)",
            DeviceType.RIDE_LEFT: "Zwift Ride (left)",
            DeviceType.CLICK: "Zwift Click",
            DeviceType.CLICK_V2_RIGHT: "Zwift Click v2 (right)",
            DeviceType.CLICK_V2_LEFT: "Zwift Click v2 (left)",
            DeviceType.PLAY_FW2: "Zwift Play",
        }[self]


@dataclass(frozen=True)
class ZwiftAdvertisement:
    raw_type: int

    @property
    def type(self) -> DeviceType | None:
        try:
            return DeviceType(self.raw_type)
        except ValueError:
            return None

    @property
    def type_text(self) -> str:
        return self.type.label if self.type else f"unknown type 0x{self.raw_type:02X}"


def parse_manufacturer_data(manufacturer_data: dict[int, bytes]) -> ZwiftAdvertisement | None:
    """Parse BlueZ/bleak manufacturer data ({company ID: payload}). None unless it's Zwift's."""
    payload = manufacturer_data.get(COMPANY_ID)
    if not payload:
        return None
    return ZwiftAdvertisement(payload[0])


# MARK: Messages


class Opcode(IntEnum):
    PLAY_NOTIFICATION = 0x07
    EMPTY_FRAME = 0x15
    BATTERY_NOTIFICATION = 0x19
    BATTERY_STATUS = 0x1A
    CONTROLLER_NOTIFICATION = 0x23
    LOG_DATA = 0x2A
    CLICK_NOTIFICATION = 0x37
    GET_RESPONSE = 0x3C
    STATUS_RESPONSE = 0x3E
    RIDE_ON = 0x52
    VENDOR_MESSAGE = 0xFF


@dataclass(frozen=True)
class Buttons:
    """The full set of buttons currently held down."""
    pressed: frozenset[ControllerButton]


@dataclass(frozen=True)
class Battery:
    level: int


@dataclass(frozen=True)
class HandshakeAccepted:
    """The controller echoed the handshake."""


@dataclass(frozen=True)
class Ignored:
    """Recognised but not interesting (idle frames, logs, status responses…)."""
    opcode: int


@dataclass(frozen=True)
class Unknown:
    packet: bytes


Message = Buttons | Battery | HandshakeAccepted | Ignored | Unknown


def decode(packet: bytes) -> Message:
    packet = bytes(packet)
    if not packet:
        return Unknown(packet)
    if packet.startswith(RIDE_ON):
        return HandshakeAccepted()
    first, body = packet[0], packet[1:]

    if first == Opcode.CONTROLLER_NOTIFICATION:
        buttons = decode_ride_buttons(body)
        return Buttons(buttons) if buttons is not None else Unknown(packet)
    if first == Opcode.CLICK_NOTIFICATION:
        buttons = decode_click_v1_buttons(body)
        return Buttons(buttons) if buttons is not None else Unknown(packet)
    if first == Opcode.BATTERY_NOTIFICATION:
        # BatteryNotification { uint32 newPercLevel = 2; }
        try:
            level = next((f.varint for f in protobuf.fields(body) if f.number == 2), None)
        except protobuf.DecodeError:
            level = None
        return Battery(level) if level is not None else Unknown(packet)
    if first in Opcode._value2member_map_:
        return Ignored(first)
    return Unknown(packet)


def decode_ride_buttons(body: bytes) -> frozenset[ControllerButton] | None:
    """`RideKeyPadStatus { uint32 buttonMap = 1; repeated RideAnalogKeyPress analogPaddles = 3; }`
    buttonMap is active-low: bit cleared = pressed. Analog paddles (Ride only) are ignored."""
    try:
        parsed = protobuf.fields(body)
    except protobuf.DecodeError:
        return None
    button_map = next((f.varint for f in parsed if f.number == 1 and f.varint is not None), None)
    if button_map is None:
        return None
    button_map &= 0xFFFF_FFFF
    return frozenset(b for b in RIDE_BUTTONS if button_map & b.ride_mask == 0)


def decode_click_v1_buttons(body: bytes) -> frozenset[ControllerButton] | None:
    """`ClickKeyPadStatus { PlayButtonStatus buttonPlus = 1; PlayButtonStatus buttonMinus = 2; }`
    where ON = 0 (pressed) and OFF = 1. Proto3 omits default (0) values, so a missing field means pressed."""
    try:
        parsed = protobuf.fields(body)
    except protobuf.DecodeError:
        return None

    def is_pressed(number: int) -> bool:
        value = next((f.varint for f in parsed if f.number == number), None)
        return (value or 0) == 0

    pressed = set()
    if is_pressed(1):
        pressed.add(ControllerButton.CLICK_PLUS)
    if is_pressed(2):
        pressed.add(ControllerButton.CLICK_MINUS)
    return frozenset(pressed)


def hex_string(data: bytes) -> str:
    return " ".join(f"{b:02X}" for b in data)
