"""A minimal protobuf wire-format reader: just enough for Zwift's small controller messages."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Iterable


class DecodeError(ValueError):
    pass


@dataclass(frozen=True)
class Field:
    number: int
    wire_type: int
    value: int | bytes

    @property
    def varint(self) -> int | None:
        return self.value if self.wire_type == 0 else None


def _read_varint(data: bytes, index: int) -> tuple[int, int]:
    result = 0
    shift = 0
    while True:
        if index >= len(data) or shift >= 64:
            raise DecodeError("truncated varint")
        byte = data[index]
        index += 1
        result |= (byte & 0x7F) << shift
        if byte & 0x80 == 0:
            return result & 0xFFFF_FFFF_FFFF_FFFF, index
        shift += 7


def fields(data: Iterable[int]) -> list[Field]:
    """Decode every top-level field in the buffer."""
    data = bytes(data)
    out: list[Field] = []
    i = 0
    while i < len(data):
        key, i = _read_varint(data, i)
        number, wire_type = key >> 3, key & 0x7
        if wire_type == 0:
            value, i = _read_varint(data, i)
        elif wire_type == 1:
            if i + 8 > len(data):
                raise DecodeError("truncated fixed64")
            value, i = int.from_bytes(data[i:i + 8], "little"), i + 8
        elif wire_type == 2:
            length, i = _read_varint(data, i)
            if i + length > len(data):
                raise DecodeError("truncated bytes")
            value, i = data[i:i + length], i + length
        elif wire_type == 5:
            if i + 4 > len(data):
                raise DecodeError("truncated fixed32")
            value, i = int.from_bytes(data[i:i + 4], "little"), i + 4
        else:
            raise DecodeError(f"unsupported wire type {wire_type}")
        out.append(Field(number, wire_type, value))
    return out


def zigzag_decode(n: int) -> int:
    """Decode a protobuf zig-zag encoded signed integer (sint32/sint64)."""
    return (n >> 1) ^ -(n & 1)
