using BikeShifters.Core;

namespace BikeShifters.Core.Tests;

public class MappingTests
{
    private sealed class FakeDirect : IDirectOutput
    {
        public SendResult Result = SendResult.Sent;
        public readonly List<(ObcAction, bool)> Sent = [];
        public SendResult Send(ObcAction action, bool pressed)
        {
            if (Result == SendResult.Sent) Sent.Add((action, pressed));
            return Result;
        }
    }

    private sealed class FakeKeys : IKeyOutput
    {
        public string? BlockReason;
        public readonly List<string> Events = [];
        public string? Blocker(Profile profile) => BlockReason;
        public void Press(KeyCombo combo) => Events.Add("down " + combo.DisplayName);
        public void Release(KeyCombo combo) => Events.Add("up " + combo.DisplayName);
    }

    private static ButtonStateTracker.Edge Down(ControllerButton b) => new(b, true);
    private static ButtonStateTracker.Edge Up(ControllerButton b) => new(b, false);

    [Fact]
    public void TrackerEmitsEdgesOnlyOnChange()
    {
        var t = new ButtonStateTracker();
        Assert.Equal([Down(ControllerButton.ShiftUpRight)], t.Update(new HashSet<ControllerButton> { ControllerButton.ShiftUpRight }));
        Assert.Empty(t.Update(new HashSet<ControllerButton> { ControllerButton.ShiftUpRight }));
        Assert.Equal([Up(ControllerButton.ShiftUpRight), Down(ControllerButton.B)], t.Update(new HashSet<ControllerButton> { ControllerButton.B }));
    }

    [Fact]
    public void Defaults()
    {
        var p = Profile.MyWhooshDefault();
        Assert.Equal(ObcAction.ShiftUp, p.Mapping(ControllerButton.ShiftUpRight).Direct);
        Assert.Equal("K", p.Mapping(ControllerButton.ShiftUpRight).Key!.Value.DisplayName);
        Assert.Equal(ObcAction.ShiftDown, p.Mapping(ControllerButton.B).Direct);
        Assert.Equal(PressAction.Hold, p.Mapping(ControllerButton.NavigationLeft).Action);
        Assert.Null(p.Mapping(ControllerButton.Z).Direct);
        foreach (var m in p.Mappings.Values) Assert.NotNull(MyWhooshShortcuts.Action(m.Key!.Value));
    }

    [Fact]
    public void ProfileJsonRoundTripsAndToleratesGarbage()
    {
        var p = Profile.MyWhooshDefault().With(ControllerButton.Z, m => m with
        {
            Key = new KeyCombo(0x31, KeyModifiers.Control | KeyModifiers.Shift), Direct = null, Action = PressAction.Tap,
        }) with { OutputMode = OutputMode.Keystrokes, RepeatIntervalMs = 250 };
        var json = p.ToJson();
        Assert.Contains("\"ShiftUpRight\"", json);
        var again = Profile.FromJson(json);
        Assert.Equal(p.OutputMode, again.OutputMode);
        Assert.Equal(p.RepeatIntervalMs, again.RepeatIntervalMs);
        Assert.Equal(p.Mapping(ControllerButton.Z), again.Mapping(ControllerButton.Z));
        Assert.Equal(p.Mappings.Count, again.Mappings.Count);
        Assert.Equal(ObcAction.ShiftUp, Profile.FromJson("{not json").Mapping(ControllerButton.ShiftUpRight).Direct);
        Assert.Equal(ObcAction.ShiftUp, Profile.FromJson(null).Mapping(ControllerButton.ShiftUpRight).Direct);
    }

    [Fact]
    public void DirectTapAndHold()
    {
        var direct = new FakeDirect();
        var engine = new MappingEngine(direct, new FakeKeys());
        engine.Handle(Down(ControllerButton.Y));                // tap: show/hide UI
        engine.Handle(Down(ControllerButton.NavigationLeft));   // hold: steer left
        Assert.Equal([(ObcAction.HudToggle, true), (ObcAction.HudToggle, false), (ObcAction.SteerLeft, true)], direct.Sent);
        engine.Handle(Up(ControllerButton.NavigationLeft));
        Assert.Equal((ObcAction.SteerLeft, false), direct.Sent[^1]);
    }

    [Fact]
    public void SharedHoldIsReleasedByTheLastButton()
    {
        var keys = new FakeKeys();
        var profile = Profile.MyWhooshDefault() with { OutputMode = OutputMode.Keystrokes };
        profile = profile.With(ControllerButton.A, m => m with { Key = new KeyCombo(0x41), Action = PressAction.Hold })
                         .With(ControllerButton.NavigationLeft, m => m with { Key = new KeyCombo(0x41), Action = PressAction.Hold });
        var engine = new MappingEngine(new FakeDirect(), keys) { Profile = profile };
        engine.Handle(Down(ControllerButton.A));
        engine.Handle(Down(ControllerButton.NavigationLeft));
        engine.Handle(Up(ControllerButton.A));
        Assert.DoesNotContain("up A", keys.Events);
        engine.Handle(Up(ControllerButton.NavigationLeft));
        Assert.Equal("up A", keys.Events[^1]);
    }

    [Fact]
    public void SkipsAndLogsWhenBlocked()
    {
        var direct = new FakeDirect { Result = SendResult.NoClient };
        var keys = new FakeKeys { BlockReason = "MyWhoosh is not in front" };
        var engine = new MappingEngine(direct, keys);
        var log = new List<string>();
        engine.Log += log.Add;
        engine.Handle(Down(ControllerButton.ShiftUpRight));
        Assert.Contains("MyWhoosh is not connected", log[^1]);
        engine.Profile = engine.Profile with { OutputMode = OutputMode.Keystrokes };
        engine.Handle(Down(ControllerButton.B));
        Assert.Contains("not in front", log[^1]);
        Assert.Empty(keys.Events);
    }

    [Fact]
    public async Task RepeatKeepsShiftingUntilReleased()
    {
        var direct = new FakeDirect();
        var engine = new MappingEngine(direct, new FakeKeys())
        {
            Profile = Profile.MyWhooshDefault() with { RepeatDelayMs = 100, RepeatIntervalMs = 100 },
        };
        engine.Handle(Down(ControllerButton.ShiftUpRight));
        await Task.Delay(450);
        engine.Handle(Up(ControllerButton.ShiftUpRight));
        var presses = direct.Sent.Count(s => s.Item2);
        Assert.InRange(presses, 3, 5);
        await Task.Delay(300);
        Assert.Equal(presses, direct.Sent.Count(s => s.Item2));
        Assert.Equal(presses, direct.Sent.Count(s => !s.Item2));
    }

    [Fact]
    public void ModeChangeReleasesHeldButtons()
    {
        var direct = new FakeDirect();
        var engine = new MappingEngine(direct, new FakeKeys());
        engine.Handle(Down(ControllerButton.NavigationRight));
        engine.Profile = engine.Profile with { OutputMode = OutputMode.Keystrokes };
        Assert.Equal((ObcAction.SteerRight, false), direct.Sent[^1]);
    }
}
