using BikeShifters.Core;
using static BikeShifters.Core.ZwiftProtocol;

namespace BikeShifters.Core.Tests;

public class ZwiftProtocolTests
{
    private static byte[] Varint(ulong v)
    {
        var bytes = new List<byte>();
        do
        {
            var b = (byte)(v & 0x7F);
            v >>= 7;
            if (v != 0) b |= 0x80;
            bytes.Add(b);
        } while (v != 0);
        return [.. bytes];
    }

    /// <summary>A 0x23 controller notification with the given buttons held (active-low bitmap).</summary>
    private static byte[] RidePacket(params ControllerButton[] pressed)
    {
        var map = 0xFFFF_FFFFu;
        foreach (var b in pressed) map &= ~b.RideMask()!.Value;
        return [0x23, 0x08, .. Varint(map)];
    }

    private static IReadOnlySet<ControllerButton> Buttons(Message m) => Assert.IsType<Message.Buttons>(m).Pressed;

    [Fact] public void AllReleasedFrameDecodesToNoButtons() =>
        Assert.Empty(Buttons(Decode([0x23, 0x08, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F])));

    [Fact] public void PlusButtonOnRightPuck() =>
        Assert.Equal([ControllerButton.ShiftUpRight], Buttons(Decode(RidePacket(ControllerButton.ShiftUpRight))));

    [Fact]
    public void EveryRideMaskIsDistinctAndRoundTrips()
    {
        var masks = ControllerButtons.RideButtons.Select(b => b.RideMask()).ToList();
        Assert.Equal(masks.Count, masks.Distinct().Count());
        foreach (var b in ControllerButtons.RideButtons) Assert.Equal([b], Buttons(Decode(RidePacket(b))));
    }

    [Fact]
    public void MultipleButtonsAndAnalogPaddles()
    {
        byte[] analog = [0x1A, 0x05, 0x08, 0x00, 0x10, .. Varint(199)];
        var packet = RidePacket(ControllerButton.A, ControllerButton.NavigationLeft).Concat(analog).ToArray();
        Assert.Equal(new HashSet<ControllerButton> { ControllerButton.A, ControllerButton.NavigationLeft }, Buttons(Decode(packet)));
    }

    [Fact]
    public void ClickV1Notification()
    {
        Assert.Equal([ControllerButton.ClickPlus], Buttons(Decode([0x37, 0x10, 0x01])));
        Assert.Empty(Buttons(Decode([0x37, 0x08, 0x01, 0x10, 0x01])));
        Assert.Equal(2, Buttons(Decode([0x37, 0x08, 0x00, 0x10, 0x00])).Count);
    }

    [Fact] public void Battery() => Assert.Equal(75, Assert.IsType<Message.Battery>(Decode([0x19, 0x10, 0x4B])).Level);

    [Fact] public void HandshakeEcho() => Assert.IsType<Message.HandshakeAccepted>(Decode([.. RideOn, 0x02, 0x03, 0xAA]));

    [Fact]
    public void IgnoredAndUnknown()
    {
        Assert.IsType<Message.Ignored>(Decode([0x15]));
        Assert.IsType<Message.Ignored>(Decode([0xFF, 0x03, 0x01]));
        Assert.IsType<Message.Unknown>(Decode([0x99, 0x01]));
        Assert.IsType<Message.Unknown>(Decode([0x23, 0x08])); // truncated varint
        Assert.IsType<Message.Unknown>(Decode([]));
    }

    [Fact]
    public void HandshakePackets()
    {
        Assert.Equal([0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E, 0x02, 0x03], HandshakeMode.ClickV2Split.Packets().Single());
        Assert.Equal([0xFF, 0x04, 0x00], HandshakeMode.UnlockedByZwift.Packets()[1]);
    }

    [Fact]
    public void DeviceTypes()
    {
        Assert.Equal(DeviceType.ClickV2Right, ParseDeviceType([0x0A, 0x01]));
        Assert.Equal(DeviceType.ClickV2Left, ParseDeviceType([0x0B]));
        Assert.Null(ParseDeviceType([0x42]));
        Assert.Null(ParseDeviceType([]));
    }

    [Fact]
    public void ProtobufWireTypesAndZigZag()
    {
        byte[] data = [0x08, 0x96, 0x01, 0x12, 0x02, 0xAB, 0xCD, 0x1D, 1, 0, 0, 0, 0x21, 0, 0, 0, 0, 0, 0, 0, 0];
        var fields = Protobuf.Fields(data);
        Assert.Equal([1, 2, 3, 4], fields.Select(f => f.Number));
        Assert.Equal(150ul, fields[0].Varint);
        Assert.Equal([0xAB, 0xCD], fields[1].Bytes!);
        Assert.Throws<Protobuf.DecodeException>(() => Protobuf.Fields([0x12, 0x05, 0x01]));
        Assert.Equal(-100, Protobuf.ZigZagDecode(199));
        Assert.Equal(1, Protobuf.ZigZagDecode(2));
    }
}
