import pytest

from bikeshifters.core import protobuf, zwift_protocol as zp
from bikeshifters.core.buttons import CLICK_V2_BUTTONS, RIDE_BUTTONS, ControllerButton as B


def varint(value: int) -> bytes:
    out = bytearray()
    while True:
        byte = value & 0x7F
        value >>= 7
        if value:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            return bytes(out)


def ride_packet(*pressed: B) -> bytes:
    """A 0x23 controller notification with the given buttons held (active-low bitmap)."""
    button_map = 0xFFFF_FFFF
    for button in pressed:
        button_map &= ~button.ride_mask
    return bytes([0x23, 0x08]) + varint(button_map & 0xFFFF_FFFF)


def test_all_released_frame_decodes_to_no_buttons():
    # The idle frame quoted by BikeControl.
    assert zp.decode(bytes([0x23, 0x08, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F])) == zp.Buttons(frozenset())


def test_plus_button_on_right_puck():
    assert zp.decode(ride_packet(B.SHIFT_UP_RIGHT)) == zp.Buttons(frozenset({B.SHIFT_UP_RIGHT}))


def test_multiple_buttons_at_once():
    held = {B.NAVIGATION_LEFT, B.SHIFT_UP_LEFT, B.B}
    assert zp.decode(ride_packet(*held)) == zp.Buttons(frozenset(held))


def test_every_ride_mask_is_distinct_and_round_trips():
    masks = [b.ride_mask for b in RIDE_BUTTONS]
    assert len(set(masks)) == len(masks) == 16
    for button in RIDE_BUTTONS:
        assert zp.decode(ride_packet(button)) == zp.Buttons(frozenset({button}))
    assert set(CLICK_V2_BUTTONS) <= set(RIDE_BUTTONS)


def test_ride_frame_with_analog_paddles_still_decodes_buttons():
    # field 3: RideAnalogKeyPress { location = 0, value = sint32(-100) }
    analog = bytes([0x1A, 0x05, 0x08, 0x00, 0x10]) + varint(199)
    assert zp.decode(ride_packet(B.A) + analog) == zp.Buttons(frozenset({B.A}))


def test_click_v1_notification():
    # Plus pressed (field omitted = ON = 0), minus released (OFF = 1).
    assert zp.decode(bytes([0x37, 0x10, 0x01])) == zp.Buttons(frozenset({B.CLICK_PLUS}))
    assert zp.decode(bytes([0x37, 0x08, 0x01, 0x10, 0x01])) == zp.Buttons(frozenset())
    assert zp.decode(bytes([0x37, 0x08, 0x00, 0x10, 0x00])) == zp.Buttons(frozenset({B.CLICK_PLUS, B.CLICK_MINUS}))


def test_battery_notification():
    assert zp.decode(bytes([0x19, 0x10, 0x4B])) == zp.Battery(75)


def test_handshake_echo():
    assert zp.decode(zp.RIDE_ON + bytes([0x02, 0x03, 0xAA, 0xBB])) == zp.HandshakeAccepted()


def test_ignored_and_unknown():
    assert zp.decode(bytes([0x15])) == zp.Ignored(0x15)
    assert zp.decode(bytes([0xFF, 0x03, 0x01])) == zp.Ignored(0xFF)
    assert zp.decode(bytes([0x99, 0x01])) == zp.Unknown(bytes([0x99, 0x01]))
    assert zp.decode(bytes([0x23, 0x08])) == zp.Unknown(bytes([0x23, 0x08]))  # truncated varint
    assert zp.decode(b"") == zp.Unknown(b"")


def test_handshake_packets():
    assert zp.HandshakeMode.CLICK_V2_SPLIT.packets == [bytes([0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E, 0x02, 0x03])]
    assert zp.HandshakeMode.UNLOCKED_BY_ZWIFT.packets == [b"RideOn", bytes([0xFF, 0x04, 0x00])]


def test_manufacturer_data():
    # bleak reports manufacturer data as {company ID: payload without the ID}.
    assert zp.parse_manufacturer_data({0x094A: bytes([0x0A, 0x01])}).type == zp.DeviceType.CLICK_V2_RIGHT
    assert zp.parse_manufacturer_data({0x094A: bytes([0x0B])}).type == zp.DeviceType.CLICK_V2_LEFT
    unknown = zp.parse_manufacturer_data({0x094A: bytes([0x42])})
    assert unknown.raw_type == 0x42 and unknown.type is None and "0x42" in unknown.type_text
    assert zp.parse_manufacturer_data({0x004C: bytes([0x0A])}) is None  # Apple, not Zwift
    assert zp.parse_manufacturer_data({0x094A: b""}) is None
    assert zp.parse_manufacturer_data({}) is None


def test_protobuf_decodes_all_wire_types():
    data = bytes([0x08, 0x96, 0x01,  # 1: varint 150
                  0x12, 0x02, 0xAB, 0xCD,  # 2: bytes
                  0x1D, 0x01, 0x00, 0x00, 0x00,  # 3: fixed32 1
                  0x21]) + bytes(8)  # 4: fixed64 0
    fields = protobuf.fields(data)
    assert [f.number for f in fields] == [1, 2, 3, 4]
    assert [f.value for f in fields] == [150, b"\xab\xcd", 1, 0]


def test_protobuf_truncated_length_delimited_raises():
    with pytest.raises(protobuf.DecodeError):
        protobuf.fields(bytes([0x12, 0x05, 0x01]))


def test_zigzag():
    assert [protobuf.zigzag_decode(n) for n in (0, 1, 2, 199)] == [0, -1, 1, -100]
