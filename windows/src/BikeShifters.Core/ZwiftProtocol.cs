namespace BikeShifters.Core;

/// <summary>
/// Zwift controller BLE protocol (Click, Click v2, Ride, Play), as reverse-engineered by the open-source
/// BikeControl (formerly SwiftControl) and qdomyos-zwift projects.
/// </summary>
public static class ZwiftProtocol
{
    public const ushort CompanyId = 0x094A;
    /// <summary>Ride / Click v2 service (16-bit SIG UUID 0xFC82).</summary>
    public static readonly Guid RideService = new("0000fc82-0000-1000-8000-00805f9b34fb");
    public static readonly Guid LegacyService = new("00000001-19ca-4651-86e5-fa29dcdd09d1");
    /// <summary>Notifications: button events, battery.</summary>
    public static readonly Guid AsyncCharacteristic = new("00000002-19ca-4651-86e5-fa29dcdd09d1");
    /// <summary>Write-without-response: commands to the controller.</summary>
    public static readonly Guid SyncRxCharacteristic = new("00000003-19ca-4651-86e5-fa29dcdd09d1");
    /// <summary>Indications: command responses.</summary>
    public static readonly Guid SyncTxCharacteristic = new("00000004-19ca-4651-86e5-fa29dcdd09d1");

    public static readonly byte[] RideOn = "RideOn"u8.ToArray();

    public enum HandshakeMode
    {
        /// <summary>"RideOn 02 03" – BikeControl's default for each Click v2 puck.</summary>
        ClickV2Split,
        /// <summary>"RideOn" then "FF 04 00" – for a controller unlocked through the Zwift app (~24 h).</summary>
        UnlockedByZwift,
        /// <summary>Plain "RideOn" – Zwift Ride and older firmware.</summary>
        Plain,
    }

    public static string Label(this HandshakeMode mode) => mode switch
    {
        HandshakeMode.ClickV2Split => "Click v2 (default)",
        HandshakeMode.UnlockedByZwift => "Unlocked by Zwift app",
        _ => "Plain RideOn (Ride / older)",
    };

    public static byte[][] Packets(this HandshakeMode mode) => mode switch
    {
        HandshakeMode.ClickV2Split => [[.. RideOn, 0x02, 0x03]],
        HandshakeMode.UnlockedByZwift => [RideOn, [0xFF, 0x04, 0x00]],
        _ => [RideOn],
    };

    public enum DeviceType : byte
    {
        PlayRight = 0x02, PlayLeft = 0x03, RideRight = 0x07, RideLeft = 0x08,
        Click = 0x09, ClickV2Right = 0x0A, ClickV2Left = 0x0B, PlayFw2 = 0x0E,
    }

    public static string Label(this DeviceType type) => type switch
    {
        DeviceType.PlayRight => "Zwift Play (right)",
        DeviceType.PlayLeft => "Zwift Play (left)",
        DeviceType.RideRight => "Zwift Ride (right)",
        DeviceType.RideLeft => "Zwift Ride (left)",
        DeviceType.Click => "Zwift Click",
        DeviceType.ClickV2Right => "Zwift Click v2 (right)",
        DeviceType.ClickV2Left => "Zwift Click v2 (left)",
        _ => "Zwift Play",
    };

    /// <summary>Device type from the Zwift manufacturer-data payload (the bytes after the company ID).</summary>
    public static DeviceType? ParseDeviceType(ReadOnlySpan<byte> payload) =>
        payload.Length > 0 && Enum.IsDefined(typeof(DeviceType), payload[0]) ? (DeviceType)payload[0] : null;

    public enum Opcode : byte
    {
        PlayNotification = 0x07, EmptyFrame = 0x15, BatteryNotification = 0x19, BatteryStatus = 0x1A,
        ControllerNotification = 0x23, LogData = 0x2A, ClickNotification = 0x37, GetResponse = 0x3C,
        StatusResponse = 0x3E, RideOnOpcode = 0x52, VendorMessage = 0xFF,
    }

    public abstract record Message
    {
        public sealed record Buttons(IReadOnlySet<ControllerButton> Pressed) : Message;
        public sealed record Battery(int Level) : Message;
        public sealed record HandshakeAccepted : Message;
        public sealed record Ignored(byte Opcode) : Message;
        public sealed record Unknown(byte[] Packet) : Message;
    }

    public static Message Decode(byte[] packet)
    {
        if (packet.Length == 0) return new Message.Unknown(packet);
        if (packet.AsSpan().StartsWith(RideOn)) return new Message.HandshakeAccepted();
        var body = packet.AsSpan(1);
        switch ((Opcode)packet[0])
        {
            case Opcode.ControllerNotification:
                return DecodeRideButtons(body) is { } ride ? new Message.Buttons(ride) : new Message.Unknown(packet);
            case Opcode.ClickNotification:
                return DecodeClickV1Buttons(body) is { } click ? new Message.Buttons(click) : new Message.Unknown(packet);
            case Opcode.BatteryNotification:
                // BatteryNotification { uint32 newPercLevel = 2; }
                var level = TryFields(body)?.FirstOrDefault(f => f.Number == 2 && f.WireType == 0);
                return level is { Number: 2 } l ? new Message.Battery((int)l.Varint) : new Message.Unknown(packet);
            default:
                return Enum.IsDefined(typeof(Opcode), packet[0]) ? new Message.Ignored(packet[0]) : new Message.Unknown(packet);
        }
    }

    /// <summary>RideKeyPadStatus { uint32 buttonMap = 1; ... } – active-low bitmap.</summary>
    public static IReadOnlySet<ControllerButton>? DecodeRideButtons(ReadOnlySpan<byte> body)
    {
        var map = TryFields(body)?.FirstOrDefault(f => f.Number == 1 && f.WireType == 0);
        if (map is not { Number: 1 } m) return null;
        var buttonMap = (uint)m.Varint;
        return ControllerButtons.RideButtons.Where(b => (buttonMap & b.RideMask()!.Value) == 0).ToHashSet();
    }

    /// <summary>ClickKeyPadStatus { buttonPlus = 1; buttonMinus = 2; } – ON = 0 (omitted), OFF = 1.</summary>
    public static IReadOnlySet<ControllerButton>? DecodeClickV1Buttons(ReadOnlySpan<byte> body)
    {
        var fields = TryFields(body);
        if (fields == null) return null;
        bool Pressed(int n) => (fields.FirstOrDefault(f => f.Number == n && f.WireType == 0) is { Number: > 0 } f ? f.Varint : 0) == 0;
        var set = new HashSet<ControllerButton>();
        if (Pressed(1)) set.Add(ControllerButton.ClickPlus);
        if (Pressed(2)) set.Add(ControllerButton.ClickMinus);
        return set;
    }

    private static List<Protobuf.Field>? TryFields(ReadOnlySpan<byte> body)
    {
        try { return Protobuf.Fields(body); }
        catch (Protobuf.DecodeException) { return null; }
    }
}
