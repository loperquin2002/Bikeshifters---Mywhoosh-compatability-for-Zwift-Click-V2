"""Drives ZwiftClickManager with fake bleak objects: discovery → connect → handshake → buttons → loss."""

import asyncio
from types import SimpleNamespace

import pytest

pytest.importorskip("bleak")

from bikeshifters import ble  # noqa: E402
from bikeshifters.core import zwift_protocol as zp  # noqa: E402
from bikeshifters.core.buttons import ControllerButton as B  # noqa: E402


class FakeScanner:
    instances: list["FakeScanner"] = []

    def __init__(self, detection_callback):
        self.callback = detection_callback
        self.running = False
        FakeScanner.instances.append(self)

    async def start(self):
        self.running = True

    async def stop(self):
        self.running = False


class FakeClient:
    instances: list["FakeClient"] = []

    def __init__(self, target, disconnected_callback, timeout):
        self.target = target
        self.disconnected_callback = disconnected_callback
        self.notify = {}
        self.writes = []
        chars = [SimpleNamespace(uuid=u.upper()) for u in (
            zp.ASYNC_CHARACTERISTIC_UUID, zp.SYNC_RX_CHARACTERISTIC_UUID, zp.SYNC_TX_CHARACTERISTIC_UUID)]
        self.services = [SimpleNamespace(uuid=zp.RIDE_SERVICE_UUID, characteristics=chars)]
        FakeClient.instances.append(self)

    async def connect(self):
        pass

    async def start_notify(self, char, callback):
        self.notify[char.uuid.lower()] = callback

    async def write_gatt_char(self, uuid, data, response):
        self.writes.append(bytes(data))

    async def disconnect(self):
        self.disconnected_callback(self)


@pytest.fixture
def manager(monkeypatch):
    FakeScanner.instances.clear()
    FakeClient.instances.clear()
    monkeypatch.setattr(ble, "BleakScanner", FakeScanner)
    monkeypatch.setattr(ble, "BleakClient", FakeClient)
    events = SimpleNamespace(logs=[], snapshots=[], buttons=[])
    m = ble.ZwiftClickManager(events.logs.append, events.snapshots.append, events.buttons.append)
    return m, events


def advertise(scanner, address="AA:BB", type_byte=0x0A):
    device = SimpleNamespace(address=address, name=None)
    adv = SimpleNamespace(manufacturer_data={zp.COMPANY_ID: bytes([type_byte])}, local_name="Zwift Click",
                          service_uuids=[], rssi=-60)
    scanner.callback(device, adv)


async def wait_for(predicate, timeout=3.0):
    loop = asyncio.get_running_loop()
    end = loop.time() + timeout
    while not predicate():
        assert loop.time() < end, "timed out"
        await asyncio.sleep(0.01)


def test_full_connection_lifecycle(manager):
    m, events = manager

    async def run():
        m.start_scanning(duration=30)
        await wait_for(lambda: FakeScanner.instances and FakeScanner.instances[-1].running)

        # Something that isn't a Zwift controller is ignored.
        FakeScanner.instances[-1].callback(
            SimpleNamespace(address="CC", name="Phone"),
            SimpleNamespace(manufacturer_data={0x004C: b"\x01"}, local_name="Phone", service_uuids=[], rssi=-40))
        advertise(FakeScanner.instances[-1])
        await wait_for(lambda: FakeClient.instances and FakeClient.instances[0].writes)
        client = FakeClient.instances[0]
        assert client.writes == zp.HandshakeMode.CLICK_V2_SPLIT.packets
        assert len(FakeClient.instances) == 1

        on_packet = client.notify[zp.ASYNC_CHARACTERISTIC_UUID]
        on_packet(None, bytearray(zp.RIDE_ON + b"\x02\x03"))
        snapshot = events.snapshots[-1]
        assert snapshot.devices[0].status is ble.Status.CONNECTED
        assert snapshot.devices[0].label == "Zwift Click v2 (right)"
        assert snapshot.status_text == "Connected: Zwift Click v2 (right)"

        mask = 0xFFFFFFFF & ~B.SHIFT_UP_RIGHT.ride_mask
        frame = bytearray([0x23, 0x08, mask & 0x7F | 0x80, (mask >> 7) & 0x7F | 0x80,
                           (mask >> 14) & 0x7F | 0x80, (mask >> 21) & 0x7F | 0x80, mask >> 28])
        on_packet(None, frame)
        on_packet(None, frame)  # repeated frames don't re-publish
        assert events.buttons == [frozenset({B.SHIFT_UP_RIGHT})]
        on_packet(None, bytearray([0x19, 0x10, 0x50]))
        assert events.snapshots[-1].battery == 80

        # Connection lost while a button is held: the button is released and scanning resumes.
        client.disconnected_callback(client)
        assert events.buttons[-1] == frozenset()
        assert events.snapshots[-1].devices[0].status is ble.Status.DISCOVERED
        assert any("connection lost" in line for line in events.logs)
        await wait_for(lambda: FakeScanner.instances[-1].running)

        # It comes back when it advertises again.
        advertise(FakeScanner.instances[-1])
        await wait_for(lambda: len(FakeClient.instances) == 2 and FakeClient.instances[1].writes)

        # A user disconnect is not auto-reconnected.
        await m.disconnect("AA:BB")
        advertise(FakeScanner.instances[-1]) if FakeScanner.instances[-1].running else None
        await asyncio.sleep(0.05)
        assert len(FakeClient.instances) == 2
        await m.shutdown()

    asyncio.run(run())
