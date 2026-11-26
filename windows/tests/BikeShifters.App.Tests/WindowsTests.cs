using System.Diagnostics;
using BikeShifters.App;
using BikeShifters.Core;

namespace BikeShifters.App.Tests;

public class WindowsTests
{
    /// <summary>Checks the DnsServiceRegister interop: Windows must accept and confirm the registration.</summary>
    [Fact]
    public async Task WindowsMdnsRegistrationCompletes()
    {
        var done = new TaskCompletionSource<string?>();
        using (var advertiser = new WindowsDnsAdvertiser())
        {
            advertiser.Register($"BikeShifters CI {Environment.ProcessId}", 36999, Advertisers.Txt("ci"), error => done.TrySetResult(error));
            var finished = await Task.WhenAny(done.Task, Task.Delay(TimeSpan.FromSeconds(20)));
            Assert.True(finished == done.Task, "Windows never confirmed the registration");
            Assert.Null(await done.Task);
        }
        await Task.Delay(500); // let de-registration complete before the process exits
    }

    [Fact]
    public void BonjourDetectionDoesNotThrow()
    {
        var available = BonjourAdvertiser.IsAvailable;
        Debug.WriteLine($"Bonjour available: {available}");
    }

    [Fact]
    public void KeySenderBlocksWhenTargetIsNotInFront()
    {
        var profile = Profile.MyWhooshDefault() with { OutputMode = OutputMode.Keystrokes, TargetAppName = "NoSuchApp-7f3a" };
        Assert.NotNull(new KeySender().Blocker(profile));
        Assert.Null(new KeySender().Blocker(profile with { OnlyWhenTargetFrontmost = false }));
    }
}
