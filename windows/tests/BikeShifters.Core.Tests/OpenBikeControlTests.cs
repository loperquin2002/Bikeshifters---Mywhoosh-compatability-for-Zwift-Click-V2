using System.Net.Sockets;
using System.Text;
using BikeShifters.Core;
using static BikeShifters.Core.OpenBikeControl;

namespace BikeShifters.Core.Tests;

public class OpenBikeControlTests
{
    internal static byte[] AppInfoBytes(byte[] buttons, string id = "mywhoosh", string version = "6.3.0") =>
        [0x04, 0x01, (byte)id.Length, .. Encoding.UTF8.GetBytes(id), (byte)version.Length, .. Encoding.UTF8.GetBytes(version),
         (byte)buttons.Length, .. buttons];

    [Fact]
    public void EncodesSpecExamples()
    {
        Assert.Equal([0x01, 0x01, 0x01], Encode([new(ObcAction.ShiftUp, true)]));
        Assert.Equal([0x01, 0x01, 0x01, 0x02, 0x00], Encode([new(ObcAction.ShiftUp, true), new(ObcAction.ShiftDown, false)]));
    }

    [Fact]
    public void BatchesNeverMergePressAndRelease()
    {
        var queue = new Queue<Change>([
            new(ObcAction.ShiftUp, true), new(ObcAction.SteerLeft, true),
            new(ObcAction.ShiftUp, false), new(ObcAction.SteerLeft, false)]);
        Assert.Equal([true, true], NextBatch(queue).Select(c => c.Pressed));
        Assert.Equal([false, false], NextBatch(queue).Select(c => c.Pressed));
        Assert.Empty(queue);
    }

    [Fact]
    public void ParsesSplitAndMergedMessages()
    {
        var info = AppInfoBytes([0x01, 0x02]);
        var parser = new StreamParser();
        var got = new List<Incoming>();
        foreach (var b in info) got.AddRange(parser.Append([b]));
        var app = Assert.IsType<Incoming.App>(Assert.Single(got));
        Assert.Equal("mywhoosh", app.Info.AppId);
        Assert.Equal([0x01, 0x02], app.Info.ButtonIds);

        var merged = parser.Append([0x03, 0x01, 0x00, 0x00, .. info]);
        Assert.IsType<Incoming.Haptic>(merged[0]);
        Assert.IsType<Incoming.App>(merged[1]);
        Assert.IsType<Incoming.Unknown>(Assert.Single(parser.Append([0x77, 0x01])));
        Assert.IsType<Incoming.Unknown>(Assert.Single(parser.Append([0x04, 0x09, 0x00])));
        Assert.IsType<Incoming.App>(Assert.Single(parser.Append(info))); // recovers
    }

    [Fact]
    public void SupportedButtons()
    {
        var some = new AppInfo("x", "1", [0x01]);
        Assert.True(some.Supports(ObcAction.ShiftUp));
        Assert.False(some.Supports(ObcAction.HudToggle));
        Assert.True(new AppInfo("x", "1", []).Supports(ObcAction.HudToggle));
    }

    [Fact]
    public void KeysMapToMatchingActions()
    {
        Assert.Equal(ObcAction.ShiftUp, EquivalentTo(new KeyCombo(KeyNames.Code("K")!.Value)));
        Assert.Equal(ObcAction.SteerLeft, EquivalentTo(new KeyCombo(0x25)));
        Assert.Null(EquivalentTo(new KeyCombo(KeyNames.Code("K")!.Value, KeyModifiers.Shift)));
        Assert.Null(EquivalentTo(new KeyCombo(KeyNames.Code("Q")!.Value)));
    }
}

/// <summary>End-to-end over real loopback sockets.</summary>
public class ObcServerTests
{
    private static async Task<bool> WaitUntil(Func<bool> condition)
    {
        for (var i = 0; i < 150 && !condition(); i++) await Task.Delay(20);
        return condition();
    }

    private static async Task<List<byte[]>> ReadChunks(NetworkStream stream, int count)
    {
        var chunks = new List<byte[]>();
        var buffer = new byte[256];
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(3));
        while (chunks.Count < count)
        {
            var n = await stream.ReadAsync(buffer, cts.Token);
            if (n == 0) break;
            chunks.Add(buffer[..n]);
        }
        return chunks;
    }

    [Fact]
    public async Task PressAndReleaseArriveAsSeparateMessages()
    {
        using var server = new ObcServer();
        var port = server.Start(0);
        Assert.Equal(SendResult.NoClient, server.Send(ObcAction.ShiftUp, true));
        using var client = new TcpClient();
        await client.ConnectAsync("127.0.0.1", port);
        Assert.True(await WaitUntil(() => server.IsConnected));
        Assert.Equal(SendResult.Sent, server.Send(ObcAction.ShiftUp, true));
        Assert.Equal(SendResult.Sent, server.Send(ObcAction.ShiftUp, false));
        var chunks = await ReadChunks(client.GetStream(), 2);
        Assert.Equal([0x01, 0x01, 0x01], chunks[0]);
        Assert.Equal([0x01, 0x01, 0x00], chunks[1]);
        client.Close();
        Assert.True(await WaitUntil(() => !server.IsConnected));
    }

    [Fact]
    public async Task RespectsAppInfo()
    {
        using var server = new ObcServer();
        var port = server.Start(0);
        using var client = new TcpClient();
        await client.ConnectAsync("127.0.0.1", port);
        await client.GetStream().WriteAsync(OpenBikeControlTests.AppInfoBytes([0x01, 0x02]));
        Assert.True(await WaitUntil(() => server.AppInfo != null));
        Assert.Equal("mywhoosh", server.AppInfo!.AppId);
        Assert.Equal(SendResult.Unsupported, server.Send(ObcAction.HudToggle, true));
        Assert.Equal(SendResult.Sent, server.Send(ObcAction.ShiftDown, true));
        Assert.Equal([0x01, 0x02, 0x01], (await ReadChunks(client.GetStream(), 1))[0]);
    }

    [Fact]
    public void PortInUseFallsBack()
    {
        using var first = new ObcServer();
        var port = first.Start(0);
        using var second = new ObcServer();
        Assert.NotEqual(port, second.Start(port));
    }

    [Fact]
    public void CanRestart()
    {
        using var server = new ObcServer();
        server.Start(0);
        server.Stop();
        Assert.False(server.IsRunning);
        server.Start(0);
        Assert.True(server.IsRunning);
    }
}
