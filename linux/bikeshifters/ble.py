"""Finds, connects to, and reads button events from Zwift controllers over Bluetooth LE (BlueZ, via bleak).

A Zwift Click v2 shows up as two separate devices (left and right puck), so this manages any number of
connections and reports the union of their pressed buttons. Runs entirely on one asyncio event loop.
"""

from __future__ import annotations

import asyncio
from dataclasses import dataclass, replace
from enum import Enum
from typing import Callable

from bleak import BleakClient, BleakScanner
from bleak.backends.device import BLEDevice
from bleak.backends.scanner import AdvertisementData
from bleak.exc import BleakError

from .core import zwift_protocol as zp
from .core.buttons import ControllerButton


class Status(Enum):
    DISCOVERED = "discovered"
    CONNECTING = "connecting"
    SETTING_UP = "settingUp"
    CONNECTED = "connected"


@dataclass(frozen=True)
class Device:
    address: str
    name: str
    type: zp.DeviceType | None = None
    rssi: int = 0
    status: Status = Status.DISCOVERED
    battery: int | None = None

    @property
    def label(self) -> str:
        return self.type.label if self.type else self.name


@dataclass(frozen=True)
class Snapshot:
    """Everything the UI shows about Bluetooth, posted after every change."""
    devices: tuple[Device, ...]
    scanning: bool
    status_text: str
    battery: int | None


class ZwiftClickManager:
    def __init__(
        self,
        log: Callable[[str], None],
        on_change: Callable[[Snapshot], None],
        on_buttons: Callable[[frozenset[ControllerButton]], None],
    ) -> None:
        self.log = log
        self.on_change = on_change
        self.on_buttons = on_buttons
        self.auto_connect = True
        self.handshake_mode = zp.HandshakeMode.CLICK_V2_SPLIT
        self.log_raw_packets = False

        self._devices: dict[str, Device] = {}
        self._ble_devices: dict[str, BLEDevice] = {}
        self._clients: dict[str, BleakClient] = {}
        self._pressed: dict[str, frozenset[ControllerButton]] = {}
        #: Devices the user disconnected on purpose: don't auto-reconnect until the next manual scan.
        self._user_disconnected: set[str] = set()
        self._scanner: BleakScanner | None = None
        self._scan_until = 0.0
        self._scan_task: asyncio.Task | None = None
        self._connect_lock = asyncio.Lock()
        self._connect_tasks: dict[str, asyncio.Task] = {}
        self._adapter_problem: str | None = None

    # MARK: Public API (call on the event loop)

    def start_scanning(self, duration: float = 60, manual: bool = True) -> None:
        """Scan for controllers for `duration` seconds (Zwift controllers advertise while awake)."""
        if manual:
            self._user_disconnected.clear()
        loop = asyncio.get_running_loop()
        self._scan_until = max(self._scan_until, loop.time() + duration)
        if self._scan_task is None or self._scan_task.done():
            self._scan_task = loop.create_task(self._scan_loop())

    def stop_scanning(self) -> None:
        self._scan_until = 0
        if self._scan_task:
            self._scan_task.cancel()

    def connect(self, address: str) -> None:
        if address in self._connect_tasks and not self._connect_tasks[address].done():
            return
        self._user_disconnected.discard(address)
        self._update(address, status=Status.CONNECTING)
        self._connect_tasks[address] = asyncio.get_running_loop().create_task(self._connect(address))

    async def disconnect(self, address: str) -> None:
        self._user_disconnected.add(address)
        if task := self._connect_tasks.get(address):
            task.cancel()
        if client := self._clients.get(address):
            try:
                await client.disconnect()
            except BleakError as e:
                self.log(f"{self._label(address)}: disconnect failed – {e}")
        self._clean_up(address)
        self.log(f"{self._label(address)}: disconnected")

    async def disconnect_all(self) -> None:
        for address in list(self._clients):
            await self.disconnect(address)

    async def resend_handshake(self) -> None:
        for address in list(self._clients):
            await self._send_handshake(address)

    async def shutdown(self) -> None:
        self.stop_scanning()
        await self.disconnect_all()

    # MARK: Scanning

    async def _scan_loop(self) -> None:
        loop = asyncio.get_running_loop()
        self.log("Scanning for Zwift controllers – press a button on each puck to wake it")
        try:
            while loop.time() < self._scan_until:
                # BlueZ often refuses to connect while discovery is running, so pause for connects.
                if self._connect_lock.locked():
                    await asyncio.sleep(0.5)
                    continue
                if not await self._start_scanner():
                    await asyncio.sleep(5)  # adapter off or missing: retry
                    continue
                # _connect stops the scanner itself, possibly between two checks here.
                while loop.time() < self._scan_until and self._scanner is not None:
                    await asyncio.sleep(0.5)
                await self._stop_scanner()
        finally:
            await self._stop_scanner()
            self._publish()

    async def _start_scanner(self) -> bool:
        try:
            self._scanner = BleakScanner(detection_callback=self._on_advertisement)
            await self._scanner.start()
        except Exception as e:  # BleakError, D-Bus errors, missing system bus…: report and retry
            self._scanner = None
            problem = _describe_adapter_error(e)
            if problem != self._adapter_problem:
                self.log(f"Bluetooth: {problem}")
            self._adapter_problem = problem
            self._publish()
            return False
        self._adapter_problem = None
        self._publish()
        return True

    async def _stop_scanner(self) -> None:
        scanner, self._scanner = self._scanner, None
        if scanner is not None:
            try:
                await scanner.stop()
            except (BleakError, OSError):
                pass
            self._publish()

    def _on_advertisement(self, device: BLEDevice, adv: AdvertisementData) -> None:
        zwift = zp.parse_manufacturer_data(adv.manufacturer_data)
        name = adv.local_name or device.name
        services = {u.lower() for u in adv.service_uuids}
        if zwift is None and not services & set(zp.SERVICE_UUIDS) and "zwift" not in (name or "").lower():
            return

        address = device.address
        self._ble_devices[address] = device
        existing = self._devices.get(address)
        if existing is None:
            type_text = zwift.type_text if zwift else "no Zwift manufacturer data"
            self.log(f"Found {name or 'unnamed'} ({type_text}), RSSI {adv.rssi}")
            self._devices[address] = Device(address, name or "Zwift controller", zwift.type if zwift else None, adv.rssi)
        else:
            self._devices[address] = replace(
                existing, rssi=adv.rssi, name=name or existing.name,
                type=(zwift.type if zwift and zwift.type else existing.type),
            )
        self._publish()
        if (self.auto_connect and self._devices[address].status is Status.DISCOVERED
                and address not in self._user_disconnected):
            self.connect(address)

    # MARK: Connecting

    async def _connect(self, address: str) -> None:
        label = self._label(address)
        async with self._connect_lock:
            await self._stop_scanner()
            self.log(f"Connecting to {label}…")
            client = BleakClient(
                self._ble_devices.get(address, address),
                disconnected_callback=lambda c: self._on_disconnected(address, c),
                timeout=20,
            )
            try:
                await client.connect()
                self._clients[address] = client
                self._update(address, status=Status.SETTING_UP)
                self.log(f"{label}: connected, setting up…")
                await self._set_up(address, client)
            except asyncio.CancelledError:
                self._clients.pop(address, None)
                await _quietly_disconnect(client)
                raise
            except (BleakError, OSError, asyncio.TimeoutError) as e:
                self.log(f"{label}: connection failed – {e or type(e).__name__}")
                self._clients.pop(address, None)  # so the disconnect callback ignores it
                await _quietly_disconnect(client)
                self._clean_up(address)
                self._reconnect_later(address)

    async def _set_up(self, address: str, client: BleakClient) -> None:
        label = self._label(address)
        service = next((s for uuid in zp.SERVICE_UUIDS for s in client.services if s.uuid.lower() == uuid), None)
        if service is None:
            raise BleakError("Zwift service not found. The controller may need a firmware update "
                             "(Zwift Companion app) or is locked to Zwift.")
        chars = {c.uuid.lower(): c for c in service.characteristics}
        rx = chars.get(zp.SYNC_RX_CHARACTERISTIC_UUID)
        notify = chars.get(zp.ASYNC_CHARACTERISTIC_UUID)
        if rx is None or notify is None:
            raise BleakError("expected characteristics missing")

        def on_packet(_, data: bytearray) -> None:
            self._handle(address, bytes(data))

        await client.start_notify(notify, on_packet)
        if tx := chars.get(zp.SYNC_TX_CHARACTERISTIC_UUID):
            try:
                await client.start_notify(tx, on_packet)  # indications
            except BleakError as e:
                self.log(f"{label}: subscribe to command responses failed – {e}")
        await self._send_handshake(address)

    async def _send_handshake(self, address: str) -> None:
        client = self._clients.get(address)
        if client is None:
            return
        for packet in self.handshake_mode.packets:
            try:
                await client.write_gatt_char(zp.SYNC_RX_CHARACTERISTIC_UUID, packet, response=False)
                self.log(f"→ {self._label(address)}: {zp.hex_string(packet)}")
            except BleakError as e:
                self.log(f"{self._label(address)}: handshake failed – {e}")

    def _on_disconnected(self, address: str, client: BleakClient) -> None:
        if self._clients.get(address) is not client:
            return  # an old client, or one we're already cleaning up
        self._clean_up(address)
        if address in self._user_disconnected:
            return
        self.log(f"{self._label(address)}: connection lost")
        self._reconnect_later(address)

    def _reconnect_later(self, address: str) -> None:
        """Scan again so the controller reconnects as soon as it wakes up and advertises."""
        if self.auto_connect and address not in self._user_disconnected:
            self.start_scanning(duration=600, manual=False)

    # MARK: Packets

    def _handle(self, address: str, packet: bytes) -> None:
        label = self._label(address)
        if self.log_raw_packets:
            self.log(f"← {label}: {zp.hex_string(packet)}")

        message = zp.decode(packet)
        if isinstance(message, zp.Buttons):
            if self._pressed.get(address) != message.pressed:  # the controller repeats frames
                self._pressed[address] = message.pressed
                self._publish_buttons()
        elif isinstance(message, zp.Battery):
            if self._devices[address].battery != message.level:
                self._update(address, battery=message.level)
                self.log(f"{label}: battery {message.level}%")
        elif isinstance(message, zp.Unknown) and not self.log_raw_packets:
            self.log(f"{label}: unrecognised packet {zp.hex_string(message.packet)}")

        # Some firmware never echoes the handshake; any decodable message proves the link works.
        if self._devices[address].status is Status.SETTING_UP and not isinstance(message, zp.Unknown):
            self._update(address, status=Status.CONNECTED)
            self.log(f"{label}: ready ✓")

    # MARK: State

    def _label(self, address: str) -> str:
        device = self._devices.get(address)
        return device.label if device else address

    def _update(self, address: str, **changes) -> None:
        if address in self._devices:
            self._devices[address] = replace(self._devices[address], **changes)
            self._publish()

    def _clean_up(self, address: str) -> None:
        self._clients.pop(address, None)
        if self._pressed.pop(address, None) is not None:
            self._publish_buttons()
        self._update(address, status=Status.DISCOVERED, battery=None)

    def _publish_buttons(self) -> None:
        self.on_buttons(frozenset().union(*self._pressed.values()))

    def _publish(self) -> None:
        devices = sorted(self._devices.values(), key=lambda d: (d.status is Status.DISCOVERED, d.label))
        connected = [d for d in devices if d.status is Status.CONNECTED]
        batteries = [d.battery for d in connected if d.battery is not None]
        if self._adapter_problem:
            text = self._adapter_problem
        elif connected:
            text = "Connected: " + ", ".join(sorted(d.label for d in connected))
        elif any(d.status is not Status.DISCOVERED for d in devices):
            text = "Connecting…"
        elif self._scanner is not None or self._connect_lock.locked():
            text = "Searching for controller…"
        else:
            text = "Not connected"
        self.on_change(Snapshot(tuple(devices), self._scan_task is not None and not self._scan_task.done(),
                                text, min(batteries) if batteries else None))


async def _quietly_disconnect(client: BleakClient) -> None:
    try:
        await client.disconnect()
    except (BleakError, OSError):
        pass


def _describe_adapter_error(error: Exception) -> str:
    text = str(error)
    if "adapter" in text.lower() or "NotReady" in text:
        return "Bluetooth is off or no adapter found"
    if "ServiceUnknown" in text or "org.freedesktop.DBus.Error" in text:
        return "BlueZ isn't running (sudo systemctl enable --now bluetooth)"
    return f"Bluetooth unavailable – {text}"
