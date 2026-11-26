using BikeShifters.Core;

namespace BikeShifters.App;

/// <summary>App-wide state: controller connection, MyWhoosh connection, mapping profile and log. UI thread only.</summary>
internal sealed class AppController : IDisposable
{
    public sealed record LogLine(DateTime Time, string Text);

    private readonly SynchronizationContext _ui;
    private readonly MappingEngine _engine;
    private readonly ButtonStateTracker _tracker = new();
    private readonly List<LogLine> _log = [];
    private readonly string _deviceId = SettingsStore.DeviceId();
    private IServiceAdvertiser? _advertiser;
    private Profile _profile;
    private bool _enabled = true;

    public ZwiftBleManager Controller { get; }
    public ObcServer Server { get; }
    public IReadOnlySet<ControllerButton> PressedButtons { get; private set; } = new HashSet<ControllerButton>();
    public IReadOnlyList<LogLine> Log => _log;
    public string? AdvertiserProblem { get; private set; }
    public string? AdvertiserName => _advertiser?.Name;

    /// <summary>Something visible changed; the UI should refresh.</summary>
    public event Action? Changed;
    public event Action<LogLine>? LogAdded;

    public AppController()
    {
        _ui = SynchronizationContext.Current ?? throw new InvalidOperationException("Create on the UI thread");
        void Post(Action a) => _ui.Post(_ => a(), null);

        _profile = SettingsStore.Load();
        Server = new ObcServer(Post);
        Controller = new ZwiftBleManager(Post) { Handshake = _profile.Handshake };
        _engine = new MappingEngine(Server, new KeySender()) { Profile = _profile };

        _engine.Log += Append;
        Server.Log += Append;
        Controller.Log += Append;
        Server.Changed += () => Changed?.Invoke();
        Controller.Changed += () => Changed?.Invoke();
        Controller.ButtonsChanged += ButtonsChanged;

        ApplyOutputMode();
        Controller.StartScanning();
    }

    public Profile Profile
    {
        get => _profile;
        set
        {
            var modeChanged = value.OutputMode != _profile.OutputMode;
            _profile = value;
            _engine.Profile = value; // releases held buttons if the mode changed
            Controller.Handshake = value.Handshake;
            SettingsStore.Save(value);
            if (modeChanged) ApplyOutputMode();
            Changed?.Invoke();
        }
    }

    public bool IsEnabled
    {
        get => _enabled;
        set
        {
            _enabled = value;
            _engine.IsEnabled = value;
            if (!value) _engine.ReleaseAll();
            Changed?.Invoke();
        }
    }

    public string MyWhooshStatus
    {
        get
        {
            if (Server.AppInfo is { } info) return $"Connected: {info.AppId} {info.Version}";
            if (Server.IsConnected) return "Connected";
            if (!Server.IsRunning) return "Off";
            if (AdvertiserProblem != null) return $"Problem: {AdvertiserProblem}";
            return "Waiting for MyWhoosh";
        }
    }

    public void Test(ObcAction action) => _engine.Test(action);

    public void SetDirect(ControllerButton button, ObcAction? action) => Profile = Profile.With(button, m => m with { Direct = action });
    public void SetKey(ControllerButton button, KeyCombo? key) => Profile = Profile.With(button, m => m with { Key = key });
    public void SetPressAction(ControllerButton button, PressAction action) => Profile = Profile.With(button, m => m with { Action = action });

    public void ResetToDefaults() => Profile = Profile.MyWhooshDefault() with
    {
        OutputMode = Profile.OutputMode,
        Handshake = Profile.Handshake,
        TargetAppName = Profile.TargetAppName,
        OnlyWhenTargetFrontmost = Profile.OnlyWhenTargetFrontmost,
    };

    public void ClearLog()
    {
        _log.Clear();
        Changed?.Invoke();
    }

    public void Dispose()
    {
        _engine.ReleaseAll();
        StopDirect();
        Controller.Dispose();
    }

    private void ApplyOutputMode()
    {
        if (_profile.OutputMode == OutputMode.OpenBikeControl) StartDirect(); else StopDirect();
    }

    private void StartDirect()
    {
        if (Server.IsRunning) return;
        int port;
        try { port = Server.Start(); }
        catch (Exception e) { AdvertiserProblem = e.Message; Append($"OpenBikeControl: {e.Message}"); return; }
        _advertiser = Advertisers.Create();
        AdvertiserProblem = null;
        _advertiser.Register("BikeShifters", port, Advertisers.Txt(_deviceId), error =>
        {
            AdvertiserProblem = error;
            Append(error == null ? $"Advertising to MyWhoosh via {_advertiser?.Name}" : $"Advertising failed: {error}");
            Changed?.Invoke();
        });
    }

    private void StopDirect()
    {
        _advertiser?.Dispose();
        _advertiser = null;
        Server.Stop();
    }

    private void ButtonsChanged(IReadOnlySet<ControllerButton> buttons)
    {
        PressedButtons = buttons;
        foreach (var edge in _tracker.Update(buttons)) _engine.Handle(edge);
        Changed?.Invoke();
    }

    private void Append(string text)
    {
        var line = new LogLine(DateTime.Now, text);
        _log.Add(line);
        if (_log.Count > 500) _log.RemoveRange(0, _log.Count - 500);
        LogAdded?.Invoke(line);
    }
}
