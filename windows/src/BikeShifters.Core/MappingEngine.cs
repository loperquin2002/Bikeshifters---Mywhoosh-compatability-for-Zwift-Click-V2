namespace BikeShifters.Core;

/// <summary>Sends keystrokes (implemented per platform).</summary>
public interface IKeyOutput
{
    /// <summary>Why keys can't be sent right now (e.g. the target app isn't in front), or null if they can.</summary>
    string? Blocker(Profile profile);
    void Press(KeyCombo combo);
    void Release(KeyCombo combo);
}

/// <summary>
/// Turns button press/release edges into OpenBikeControl actions or keystrokes, per the current profile.
/// Not thread-safe: call it from one thread (the UI thread). Repeats continue on that thread's context.
/// </summary>
public sealed class MappingEngine(IDirectOutput direct, IKeyOutput keys)
{
    private abstract record Command
    {
        public sealed record Key(KeyCombo Combo) : Command { public override string ToString() => Combo.DisplayName; }
        public sealed record Direct(ObcAction Action) : Command { public override string ToString() => Action.Label(); }
    }

    private readonly Dictionary<ControllerButton, CancellationTokenSource> _repeats = [];
    /// <summary>Commands held down by Hold buttons, so release sends the same one even if the mapping changed.</summary>
    private readonly Dictionary<ControllerButton, Command> _held = [];
    private Profile _profile = Profile.MyWhooshDefault();

    public bool IsEnabled { get; set; } = true;
    public event Action<string>? Log;

    public Profile Profile
    {
        get => _profile;
        set
        {
            var modeChanged = value.OutputMode != _profile.OutputMode;
            _profile = value;
            if (modeChanged) ReleaseAll();
        }
    }

    public void Handle(ButtonStateTracker.Edge edge)
    {
        if (edge.Pressed) Pressed(edge.Button); else Released(edge.Button);
    }

    /// <summary>Release anything still held (on disconnect, disable, mode change, or exit).</summary>
    public void ReleaseAll()
    {
        foreach (var cts in _repeats.Values) cts.Cancel();
        _repeats.Clear();
        var held = _held.Values.ToList();
        _held.Clear();
        foreach (var command in held) Up(command);
    }

    /// <summary>Send one direct action, independent of any controller button.</summary>
    public void Test(ObcAction action)
    {
        var command = new Command.Direct(action);
        if (Down(command) is { } problem) { Log?.Invoke($"Test {action.Label()}: skipped – {problem}"); return; }
        Up(command);
        Log?.Invoke($"Test → {action.Label()}");
    }

    private Command? CommandFor(ButtonMapping mapping) => _profile.OutputMode switch
    {
        OutputMode.OpenBikeControl => mapping.Direct is { } d ? new Command.Direct(d) : null,
        _ => mapping.Key is { } k ? new Command.Key(k) : null,
    };

    private void Pressed(ControllerButton button)
    {
        var mapping = _profile.Mapping(button);
        if (!IsEnabled || CommandFor(mapping) is not { } command) return;
        if (Down(command) is { } problem)
        {
            Log?.Invoke($"{button.DisplayName()}: {command} skipped – {problem}");
            return;
        }
        switch (mapping.Action)
        {
            case PressAction.Tap:
                Up(command);
                Log?.Invoke($"{button.DisplayName()} → {command}");
                break;
            case PressAction.Hold:
                _held[button] = command;
                Log?.Invoke($"{button.DisplayName()} → {command} (down)");
                break;
            case PressAction.RepeatWhileHeld:
                Up(command);
                Log?.Invoke($"{button.DisplayName()} → {command}");
                if (_repeats.Remove(button, out var old)) old.Cancel();
                var cts = new CancellationTokenSource();
                _repeats[button] = cts;
                _ = Repeat(command, cts.Token);
                break;
        }
    }

    private async Task Repeat(Command command, CancellationToken ct)
    {
        var delay = TimeSpan.FromMilliseconds(Math.Max(50, _profile.RepeatDelayMs));
        // A direct press + release takes two 50 ms message slots, so don't queue faster than that.
        var interval = TimeSpan.FromMilliseconds(Math.Max(100, _profile.RepeatIntervalMs));
        try
        {
            await Task.Delay(delay, ct);
            while (!ct.IsCancellationRequested && IsEnabled && Down(command) == null)
            {
                Up(command);
                await Task.Delay(interval, ct);
            }
        }
        catch (TaskCanceledException) { }
    }

    private void Released(ControllerButton button)
    {
        if (_repeats.Remove(button, out var cts)) cts.Cancel();
        if (!_held.Remove(button, out var command)) return;
        // Another button may still be holding the same key or action.
        if (!_held.Values.Contains(command)) Up(command);
        Log?.Invoke($"{button.DisplayName()} → {command} (up)");
    }

    /// <summary>Press. Returns why it couldn't be sent, or null on success.</summary>
    private string? Down(Command command)
    {
        switch (command)
        {
            case Command.Key key:
                if (keys.Blocker(_profile) is { } blocker) return blocker;
                keys.Press(key.Combo);
                return null;
            case Command.Direct d:
                return direct.Send(d.Action, true) switch
                {
                    SendResult.Sent => null,
                    SendResult.NoClient => "MyWhoosh is not connected",
                    _ => "MyWhoosh doesn't support it",
                };
            default:
                return "unknown command";
        }
    }

    private void Up(Command command)
    {
        switch (command)
        {
            case Command.Key key: keys.Release(key.Combo); break;
            case Command.Direct d: direct.Send(d.Action, false); break;
        }
    }
}
