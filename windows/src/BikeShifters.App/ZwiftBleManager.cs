using BikeShifters.Core;
using Windows.Devices.Bluetooth;
using Windows.Foundation;
using Windows.Devices.Bluetooth.Advertisement;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Storage.Streams;

namespace BikeShifters.App;

/// <summary>
/// Finds and connects to Zwift controllers with Windows' Bluetooth LE APIs. A Click v2 appears as two devices
/// (one per puck); the union of their pressed buttons is reported. All members are used from the UI thread;
/// Bluetooth callbacks are posted back to it.
/// </summary>
internal sealed class ZwiftBleManager : IDisposable
{
    public enum Status { Discovered, Connecting, SettingUp, Connected, Reconnecting }

    public sealed class Device
    {
        public ulong Address { get; init; }
        public string Name { get; set; } = "Zwift controller";
        public ZwiftProtocol.DeviceType? Type { get; set; }
        public short Rssi { get; set; }
        public Status Status { get; set; }
        public int? Battery { get; set; }
        public string Label => Type?.Label() ?? Name;

        internal BluetoothLEDevice? Ble;
        internal GattSession? Session;
        internal GattCharacteristic? Rx;
        internal GattCharacteristic? Async;
        internal GattCharacteristic? Tx;
        internal IReadOnlySet<ControllerButton> Pressed = new HashSet<ControllerButton>();
        internal bool UserDisconnected;
        internal TypedEventHandler<GattCharacteristic, GattValueChangedEventArgs>? OnValue;
        internal int Generation;
    }

    private readonly Action<Action> _post;
    private readonly BluetoothLEAdvertisementWatcher _watcher = new() { ScanningMode = BluetoothLEScanningMode.Active };
    private readonly Dictionary<ulong, Device> _devices = [];

    public bool AutoConnect { get; set; } = true;
    public bool LogRawPackets { get; set; }
    public ZwiftProtocol.HandshakeMode Handshake { get; set; } = ZwiftProtocol.HandshakeMode.ClickV2Split;
    public bool IsScanning => _watcher.Status == BluetoothLEAdvertisementWatcherStatus.Started;
    public string? Problem { get; private set; }

    public event Action? Changed;
    public event Action<string>? Log;
    public event Action<IReadOnlySet<ControllerButton>>? ButtonsChanged;

    public ZwiftBleManager(Action<Action> post)
    {
        _post = post;
        _watcher.Received += (_, args) =>
        {
            var name = args.Advertisement.LocalName;
            var zwiftData = args.Advertisement.ManufacturerData.FirstOrDefault(m => m.CompanyId == ZwiftProtocol.CompanyId);
            byte[]? payload = zwiftData == null ? null : ReadBytes(zwiftData.Data);
            var services = args.Advertisement.ServiceUuids.ToList();
            var address = args.BluetoothAddress;
            var rssi = args.RawSignalStrengthInDBm;
            _post(() => OnAdvertisement(address, name, payload, services, rssi));
        };
        _watcher.Stopped += (_, args) => _post(() =>
        {
            if (args.Error != BluetoothError.Success)
            {
                Problem = args.Error == BluetoothError.RadioNotAvailable ? "Bluetooth is off or unavailable" : $"Bluetooth error: {args.Error}";
                Log?.Invoke(Problem);
            }
            Changed?.Invoke();
        });
    }

    public IEnumerable<Device> Devices => _devices.Values.OrderBy(d => d.Status == Status.Discovered).ThenBy(d => d.Label);
    public IEnumerable<Device> Connected => _devices.Values.Where(d => d.Status == Status.Connected);
    public int? BatteryLevel => Connected.Select(d => d.Battery).Where(b => b != null).Min();

    public string StatusText
    {
        get
        {
            if (Problem != null && !IsScanning && !_devices.Values.Any(d => d.Status != Status.Discovered)) return Problem;
            var connected = Connected.Select(d => d.Label).Order().ToList();
            if (connected.Count > 0) return "Connected: " + string.Join(", ", connected);
            if (_devices.Values.Any(d => d.Status != Status.Discovered)) return "Connecting…";
            return IsScanning ? "Searching for controller…" : "Not connected";
        }
    }

    /// <summary>Scans continuously (Zwift controllers advertise while awake).</summary>
    public void StartScanning()
    {
        Problem = null;
        foreach (var d in _devices.Values) d.UserDisconnected = false;
        try
        {
            _watcher.Start();
            Log?.Invoke("Scanning for Zwift controllers – press a button on each puck to wake it");
        }
        catch (Exception e)
        {
            Problem = $"Bluetooth unavailable: {e.Message}";
            Log?.Invoke(Problem);
        }
        Changed?.Invoke();
    }

    public void StopScanning()
    {
        _watcher.Stop();
        Changed?.Invoke();
    }

    public void Connect(ulong address)
    {
        if (!_devices.TryGetValue(address, out var d) || d.Status != Status.Discovered) return;
        d.UserDisconnected = false;
        _ = ConnectAsync(d);
    }

    public void Disconnect(ulong address)
    {
        if (!_devices.TryGetValue(address, out var d)) return;
        d.UserDisconnected = true;
        Close(d);
        Log?.Invoke($"{d.Label}: disconnected");
        Changed?.Invoke();
    }

    public void DisconnectAll()
    {
        foreach (var d in _devices.Values.Where(d => d.Status != Status.Discovered).ToList()) Disconnect(d.Address);
    }

    public void Forget(ulong address)
    {
        Disconnect(address);
        _devices.Remove(address);
        Changed?.Invoke();
    }

    public void ResendHandshake()
    {
        foreach (var d in _devices.Values.Where(d => d.Rx != null)) _ = SendHandshake(d);
    }

    public void Dispose()
    {
        _watcher.Stop();
        foreach (var d in _devices.Values) Close(d);
    }

    private void OnAdvertisement(ulong address, string name, byte[]? zwiftPayload, List<Guid> services, short rssi)
    {
        var isZwift = zwiftPayload != null
            || services.Contains(ZwiftProtocol.RideService) || services.Contains(ZwiftProtocol.LegacyService)
            || name.Contains("zwift", StringComparison.OrdinalIgnoreCase);
        if (!isZwift) return;

        var type = zwiftPayload == null ? null : ZwiftProtocol.ParseDeviceType(zwiftPayload);
        if (!_devices.TryGetValue(address, out var d))
        {
            d = new Device { Address = address };
            _devices[address] = d;
            var typeText = zwiftPayload == null ? "no Zwift manufacturer data"
                : type?.Label() ?? $"unknown type 0x{(zwiftPayload.Length > 0 ? zwiftPayload[0] : 0):X2}";
            Log?.Invoke($"Found {(string.IsNullOrEmpty(name) ? "unnamed device" : name)} ({typeText}), RSSI {rssi}");
        }
        if (!string.IsNullOrEmpty(name)) d.Name = name;
        if (type != null) d.Type = type;
        d.Rssi = rssi;
        if (AutoConnect && d.Status == Status.Discovered && !d.UserDisconnected) _ = ConnectAsync(d);
        Changed?.Invoke();
    }

    private async Task ConnectAsync(Device d)
    {
        var generation = ++d.Generation;
        d.Status = Status.Connecting;
        Log?.Invoke($"Connecting to {d.Label}…");
        Changed?.Invoke();
        try
        {
            var ble = await BluetoothLEDevice.FromBluetoothAddressAsync(d.Address);
            if (generation != d.Generation) { ble?.Dispose(); return; }
            if (ble == null) throw new InvalidOperationException("device not reachable");
            d.Ble = ble;
            ble.ConnectionStatusChanged += (sender, _) =>
            {
                var status = sender.ConnectionStatus;
                _post(() => OnConnectionStatus(d, generation, status));
            };
            // Keeps the link up and lets Windows reconnect by itself when the controller wakes up again.
            d.Session = await GattSession.FromDeviceIdAsync(ble.BluetoothDeviceId);
            d.Session.MaintainConnection = true;
            await SetUpAsync(d, generation);
        }
        catch (Exception e)
        {
            if (generation != d.Generation) return;
            Log?.Invoke($"{d.Label}: connection failed – {e.Message}");
            Close(d);
            Changed?.Invoke();
        }
    }

    /// <summary>Find the Zwift service, subscribe, and send the handshake. Repeated after each reconnect.</summary>
    private async Task SetUpAsync(Device d, int generation)
    {
        d.Status = Status.SettingUp;
        Changed?.Invoke();
        var ble = d.Ble!;
        GattDeviceService? service = null;
        foreach (var uuid in new[] { ZwiftProtocol.RideService, ZwiftProtocol.LegacyService })
        {
            var result = await ble.GetGattServicesForUuidAsync(uuid, BluetoothCacheMode.Uncached);
            if (result.Status == GattCommunicationStatus.Success && result.Services.Count > 0) { service = result.Services[0]; break; }
        }
        if (generation != d.Generation) return;
        if (service == null)
            throw new InvalidOperationException("Zwift service not found. The controller may need a firmware update " +
                                                "(Zwift Companion app) or is locked to Zwift.");

        var chars = await service.GetCharacteristicsAsync(BluetoothCacheMode.Uncached);
        if (chars.Status != GattCommunicationStatus.Success) throw new InvalidOperationException($"couldn't read characteristics ({chars.Status})");
        GattCharacteristic? Find(Guid id) => chars.Characteristics.FirstOrDefault(c => c.Uuid == id);
        d.Async = Find(ZwiftProtocol.AsyncCharacteristic) ?? throw new InvalidOperationException("button characteristic missing");
        d.Rx = Find(ZwiftProtocol.SyncRxCharacteristic) ?? throw new InvalidOperationException("command characteristic missing");
        d.Tx = Find(ZwiftProtocol.SyncTxCharacteristic);

        // One handler per device, swapped out on each setup so a reconnect never attaches it twice.
        if (d.OnValue != null) { d.Async.ValueChanged -= d.OnValue; if (d.Tx != null) d.Tx.ValueChanged -= d.OnValue; }
        d.OnValue = (_, args) =>
        {
            var bytes = ReadBytes(args.CharacteristicValue);
            _post(() => { if (generation == d.Generation) OnPacket(d, bytes); });
        };
        d.Async.ValueChanged += d.OnValue;
        await Subscribe(d.Async, GattClientCharacteristicConfigurationDescriptorValue.Notify);
        if (d.Tx != null && d.Tx.CharacteristicProperties.HasFlag(GattCharacteristicProperties.Indicate))
        {
            d.Tx.ValueChanged += d.OnValue;
            await Subscribe(d.Tx, GattClientCharacteristicConfigurationDescriptorValue.Indicate);
        }
        if (generation != d.Generation) return;
        await SendHandshake(d);
    }

    private static async Task Subscribe(GattCharacteristic c, GattClientCharacteristicConfigurationDescriptorValue value)
    {
        var status = await c.WriteClientCharacteristicConfigurationDescriptorAsync(value);
        if (status != GattCommunicationStatus.Success) throw new InvalidOperationException($"couldn't subscribe ({status})");
    }

    private async Task SendHandshake(Device d)
    {
        if (d.Rx == null) return;
        foreach (var packet in Handshake.Packets())
        {
            var writer = new DataWriter();
            writer.WriteBytes(packet);
            var status = await d.Rx.WriteValueAsync(writer.DetachBuffer(), GattWriteOption.WriteWithoutResponse);
            Log?.Invoke($"→ {d.Label}: {packet.ToHex()}{(status == GattCommunicationStatus.Success ? "" : $" ({status})")}");
        }
    }

    private void OnPacket(Device d, byte[] packet)
    {
        if (LogRawPackets) Log?.Invoke($"← {d.Label}: {packet.ToHex()}");
        switch (ZwiftProtocol.Decode(packet))
        {
            case ZwiftProtocol.Message.Buttons b:
                if (d.Pressed.SetEquals(b.Pressed)) break; // the controller repeats frames
                d.Pressed = b.Pressed;
                PublishButtons();
                break;
            case ZwiftProtocol.Message.Battery battery:
                if (d.Battery != battery.Level) { d.Battery = battery.Level; Log?.Invoke($"{d.Label}: battery {battery.Level}%"); }
                break;
            case ZwiftProtocol.Message.Unknown u:
                if (!LogRawPackets) Log?.Invoke($"{d.Label}: unrecognised packet {u.Packet.ToHex()}");
                break;
        }
        // Any decodable message proves the link works, even if the handshake echo never came.
        if (d.Status is Status.SettingUp or Status.Reconnecting)
        {
            d.Status = Status.Connected;
            Log?.Invoke($"{d.Label}: ready ✓");
        }
        Changed?.Invoke();
    }

    private void OnConnectionStatus(Device d, int generation, BluetoothConnectionStatus status)
    {
        if (generation != d.Generation || d.Ble == null) return;
        if (status == BluetoothConnectionStatus.Disconnected)
        {
            if (d.Status == Status.Reconnecting) return;
            d.Status = Status.Reconnecting;
            ClearButtons(d);
            Log?.Invoke($"{d.Label}: connection lost – will reconnect when it wakes up");
        }
        else if (d.Status == Status.Reconnecting)
        {
            Log?.Invoke($"{d.Label}: reconnected");
            _ = SetUpAfterReconnect(d, generation);
        }
        Changed?.Invoke();
    }

    private async Task SetUpAfterReconnect(Device d, int generation)
    {
        try { await SetUpAsync(d, generation); }
        catch (Exception e) { Log?.Invoke($"{d.Label}: setup after reconnect failed – {e.Message}"); }
    }

    private void Close(Device d)
    {
        d.Generation++;
        if (d.Session != null) { d.Session.MaintainConnection = false; d.Session.Dispose(); }
        d.Ble?.Dispose();
        d.Session = null;
        d.Ble = null;
        if (d.OnValue != null)
        {
            if (d.Async != null) d.Async.ValueChanged -= d.OnValue;
            if (d.Tx != null) d.Tx.ValueChanged -= d.OnValue;
            d.OnValue = null;
        }
        d.Rx = d.Async = d.Tx = null;
        d.Battery = null;
        d.Status = Status.Discovered;
        ClearButtons(d);
    }

    private void ClearButtons(Device d)
    {
        if (d.Pressed.Count == 0) return;
        d.Pressed = new HashSet<ControllerButton>();
        PublishButtons();
    }

    private void PublishButtons() =>
        ButtonsChanged?.Invoke(_devices.Values.SelectMany(d => d.Pressed).ToHashSet());

    private static byte[] ReadBytes(IBuffer buffer)
    {
        using var reader = DataReader.FromBuffer(buffer);
        var bytes = new byte[reader.UnconsumedBufferLength];
        reader.ReadBytes(bytes);
        return bytes;
    }
}
