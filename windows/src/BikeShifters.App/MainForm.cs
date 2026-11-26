using BikeShifters.Core;

namespace BikeShifters.App;

/// <summary>Main window (Controller / Buttons / Log tabs) plus the notification-area icon.</summary>
internal sealed class MainForm : Form
{
    private sealed class Row
    {
        public required Label Dot;
        public required Label Description;
        public required Control Selector;
        public required ComboBox Mode;
    }

    private readonly AppController _app;
    private readonly NotifyIcon _tray;
    private readonly ToolStripMenuItem _trayStatus = new() { Enabled = false };
    private readonly ToolStripMenuItem _trayMyWhoosh = new() { Enabled = false };
    private readonly ToolStripMenuItem _trayEnabled = new("Send button presses") { CheckOnClick = true };
    private bool _exiting;
    private bool _trayTipShown;
    private bool _updating;

    // Controller tab
    private readonly Label _btStatus = AutoLabel();
    private readonly Label _battery = AutoLabel();
    private readonly CheckBox _enabled = new() { Text = "Send button presses", AutoSize = true };
    private readonly ComboBox _mode = DropDown(260);
    private readonly Label _myWhoosh = AutoLabel();
    private readonly Button _testDown = new() { Text = "Test: Shift down", AutoSize = true };
    private readonly Button _testUp = new() { Text = "Test: Shift up", AutoSize = true };
    private readonly Label _modeHelp = HelpLabel();
    private readonly ListView _devices = new()
    {
        View = View.Details, FullRowSelect = true, MultiSelect = false, HeaderStyle = ColumnHeaderStyle.Nonclickable,
        Width = 540, Height = 110,
    };
    private readonly Button _scan = new() { AutoSize = true };
    private readonly Button _connect = new() { Text = "Connect", AutoSize = true };
    private readonly Button _disconnect = new() { Text = "Disconnect", AutoSize = true };
    private readonly Button _forget = new() { Text = "Forget", AutoSize = true };
    private readonly CheckBox _autoConnect = new() { Text = "Connect automatically", AutoSize = true, Checked = true };
    private readonly ComboBox _handshake = DropDown(220);
    private readonly Button _resend = new() { Text = "Re-send handshake", AutoSize = true };

    // Buttons tab
    private readonly Label _buttonsHeader = new() { AutoSize = true, Font = new Font(SystemFonts.MessageBoxFont!, FontStyle.Bold) };
    private readonly CheckBox _showAll = new() { Text = "Show Ride / Click v1 buttons", AutoSize = true };
    private readonly TableLayoutPanel _rows = new() { AutoSize = true, ColumnCount = 4 };
    private readonly Dictionary<ControllerButton, Row> _rowMap = [];
    private readonly Control _targetGroup;
    private readonly CheckBox _onlyFront = new() { Text = "Only send keys when the target app is in front", AutoSize = true };
    private readonly TextBox _target = new() { Width = 200 };
    private readonly NumericUpDown _delay = new() { Minimum = 100, Maximum = 2000, Increment = 50, Width = 80 };
    private readonly NumericUpDown _interval = new() { Minimum = 100, Maximum = 1000, Increment = 10, Width = 80 };
    private readonly Label _resetHelp = HelpLabel();
    private ControllerButton? _recording;

    // Log tab
    private readonly ListBox _log = new() { Dock = DockStyle.Fill, IntegralHeight = false, HorizontalScrollbar = true };
    private readonly CheckBox _raw = new() { Text = "Log raw Bluetooth packets", AutoSize = true };

    public MainForm()
    {
        Text = "BikeShifters";
        Font = SystemFonts.MessageBoxFont!;
        AutoScaleDimensions = new SizeF(96F, 96F);
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(640, 720);
        MinimumSize = new Size(600, 500);
        StartPosition = FormStartPosition.CenterScreen;
        Icon = AppIcon();

        _app = new AppController();

        _targetGroup = Group("Target app (keystroke mode)", Stack(_onlyFront, Grid(("App name contains", _target))));

        var tabs = new TabControl { Dock = DockStyle.Fill };
        tabs.TabPages.Add(Page("Controller", BuildControllerTab()));
        tabs.TabPages.Add(Page("Buttons", BuildButtonsTab()));
        var logPage = new TabPage("Log") { Padding = new Padding(8) };
        logPage.Controls.Add(_log);
        logPage.Controls.Add(BuildLogToolbar());
        tabs.TabPages.Add(logPage);
        Controls.Add(tabs);

        _tray = new NotifyIcon
        {
            Icon = Icon, Text = "BikeShifters", Visible = true,
            ContextMenuStrip = new ContextMenuStrip(),
        };
        _tray.ContextMenuStrip.Items.AddRange(
        [
            _trayStatus, _trayMyWhoosh, new ToolStripSeparator(), _trayEnabled,
            new ToolStripMenuItem("Open BikeShifters", null, (_, _) => ShowWindow()),
            new ToolStripMenuItem("Exit", null, (_, _) => ExitApp()),
        ]);
        _tray.DoubleClick += (_, _) => ShowWindow();
        _trayEnabled.CheckedChanged += (_, _) => { if (!_updating) _app.IsEnabled = _trayEnabled.Checked; };

        foreach (var line in _app.Log) AddLogLine(line);
        _app.LogAdded += AddLogLine;
        _app.Changed += RefreshUi;
        RebuildRows();
        RefreshUi();
    }

    // MARK: Layout

    private Control BuildControllerTab()
    {
        foreach (var mode in Enum.GetValues<OutputMode>()) _mode.Items.Add(mode.Label());
        foreach (var mode in Enum.GetValues<ZwiftProtocol.HandshakeMode>()) _handshake.Items.Add(mode.Label());
        _devices.Columns.Add("Device", 260);
        _devices.Columns.Add("Status", 160);
        _devices.Columns.Add("Battery", 80);

        _enabled.CheckedChanged += (_, _) => { if (!_updating) _app.IsEnabled = _enabled.Checked; };
        _mode.SelectedIndexChanged += (_, _) =>
        {
            if (_updating) return;
            _app.Profile = _app.Profile with { OutputMode = (OutputMode)_mode.SelectedIndex };
            RebuildRows();
        };
        _testDown.Click += (_, _) => _app.Test(ObcAction.ShiftDown);
        _testUp.Click += (_, _) => _app.Test(ObcAction.ShiftUp);
        _scan.Click += (_, _) => { if (_app.Controller.IsScanning) _app.Controller.StopScanning(); else _app.Controller.StartScanning(); };
        _connect.Click += (_, _) => { if (SelectedDevice() is { } a) _app.Controller.Connect(a); };
        _disconnect.Click += (_, _) => { if (SelectedDevice() is { } a) _app.Controller.Disconnect(a); };
        _forget.Click += (_, _) => { if (SelectedDevice() is { } a) _app.Controller.Forget(a); };
        _devices.SelectedIndexChanged += (_, _) => RefreshUi();
        _autoConnect.CheckedChanged += (_, _) => _app.Controller.AutoConnect = _autoConnect.Checked;
        _handshake.SelectedIndexChanged += (_, _) =>
        {
            if (!_updating) _app.Profile = _app.Profile with { Handshake = (ZwiftProtocol.HandshakeMode)_handshake.SelectedIndex };
        };
        _resend.Click += (_, _) => _app.Controller.ResendHandshake();

        return Stack(
            Group("Status", Stack(Grid(("Bluetooth", _btStatus), ("Battery", _battery)), _enabled)),
            Group("MyWhoosh", Stack(
                Grid(("Send using", _mode), ("MyWhoosh", _myWhoosh)),
                Flow(_testDown, _testUp),
                _modeHelp)),
            Group("Devices", Stack(
                _devices,
                Flow(_scan, _connect, _disconnect, _forget),
                HelpLabel("A Zwift Click v2 appears as two devices – one per puck. Zwift locks the left puck to its own app; " +
                          "if it doesn't respond, connect the Click to the Zwift app once (the unlock lasts about 24 h), choose " +
                          "\"Unlocked by Zwift app\" below and click Re-send handshake – or use only the right puck."))),
            Group("Connection", Stack(_autoConnect, Grid(("Handshake", _handshake)), _resend)));
    }

    private Control BuildButtonsTab()
    {
        _showAll.CheckedChanged += (_, _) => RebuildRows();
        _onlyFront.CheckedChanged += (_, _) =>
        {
            if (!_updating) _app.Profile = _app.Profile with { OnlyWhenTargetFrontmost = _onlyFront.Checked };
        };
        _target.TextChanged += (_, _) => { if (!_updating) _app.Profile = _app.Profile with { TargetAppName = _target.Text }; };
        _delay.ValueChanged += (_, _) => { if (!_updating) _app.Profile = _app.Profile with { RepeatDelayMs = (int)_delay.Value }; };
        _interval.ValueChanged += (_, _) => { if (!_updating) _app.Profile = _app.Profile with { RepeatIntervalMs = (int)_interval.Value }; };
        var reset = new Button { Text = "Reset to MyWhoosh defaults", AutoSize = true };
        reset.Click += (_, _) => { _app.ResetToDefaults(); RebuildRows(); };

        return Stack(
            Group("Buttons", Stack(
                Flow(_buttonsHeader, _showAll),
                _rows,
                HelpLabel("Press a button on the controller to see its dot light up. Tap = once, Hold = held with the button " +
                          "(steering), Repeat = keeps shifting while held. In keystroke mode, click a key field and press the " +
                          "key to send (Esc cancels, Delete clears)."))),
            _targetGroup,
            Group("Repeat", Grid(("Repeat starts after (ms)", _delay), ("Repeat every (ms)", _interval))),
            Group("Defaults", Stack(reset, _resetHelp)));
    }

    private Control BuildLogToolbar()
    {
        var copy = new Button { Text = "Copy", AutoSize = true };
        var clear = new Button { Text = "Clear", AutoSize = true };
        copy.Click += (_, _) =>
        {
            var text = string.Join(Environment.NewLine, _app.Log.Select(l => $"{l.Time:HH:mm:ss.fff}  {l.Text}"));
            if (text.Length > 0) Clipboard.SetText(text);
        };
        clear.Click += (_, _) => { _app.ClearLog(); _log.Items.Clear(); };
        _raw.CheckedChanged += (_, _) => _app.Controller.LogRawPackets = _raw.Checked;
        var bar = Flow(_raw, copy, clear);
        bar.Dock = DockStyle.Top;
        return bar;
    }

    private bool IsDirect => _app.Profile.OutputMode == OutputMode.OpenBikeControl;

    private void RebuildRows()
    {
        _rows.SuspendLayout();
        _rows.Controls.Clear();
        _rows.RowStyles.Clear();
        _rowMap.Clear();
        var buttons = _showAll.Checked ? ControllerButtons.All : ControllerButtons.ClickV2Buttons;
        _rows.RowCount = buttons.Length;
        for (var i = 0; i < buttons.Length; i++)
        {
            var button = buttons[i];
            var dot = new Label { Text = "●", AutoSize = true, Margin = new Padding(3, 8, 3, 3) };
            var name = new Label { Text = button.DisplayName(), AutoSize = true };
            var description = new Label { AutoSize = true, ForeColor = SystemColors.GrayText };
            var mode = DropDown(90);
            foreach (var action in Enum.GetValues<PressAction>()) mode.Items.Add(action.Label());
            mode.SelectedIndexChanged += (_, _) => { if (!_updating) _app.SetPressAction(button, (PressAction)mode.SelectedIndex); };

            Control selector;
            if (IsDirect)
            {
                var combo = DropDown(170);
                combo.Items.Add("None");
                foreach (var action in Enum.GetValues<ObcAction>()) combo.Items.Add(action.Label());
                combo.SelectedIndexChanged += (_, _) =>
                {
                    if (_updating) return;
                    _app.SetDirect(button, combo.SelectedIndex <= 0 ? null : Enum.GetValues<ObcAction>()[combo.SelectedIndex - 1]);
                };
                selector = combo;
            }
            else
            {
                var record = new Button { Width = 170, Height = 26 };
                record.Click += (_, _) => StartRecording(button);
                selector = record;
            }

            _rows.Controls.Add(dot, 0, i);
            _rows.Controls.Add(Stack(name, description), 1, i);
            _rows.Controls.Add(selector, 2, i);
            _rows.Controls.Add(mode, 3, i);
            _rowMap[button] = new Row { Dot = dot, Description = description, Selector = selector, Mode = mode };
        }
        _rows.ResumeLayout();
        _recording = null;
        RefreshUi();
    }

    // MARK: Refresh

    private void RefreshUi()
    {
        if (IsDisposed) return;
        _updating = true;
        try
        {
            var profile = _app.Profile;
            var controller = _app.Controller;

            _btStatus.Text = controller.StatusText;
            _battery.Text = controller.BatteryLevel is { } b ? $"{b}%" : "–";
            _enabled.Checked = _trayEnabled.Checked = _app.IsEnabled;
            _mode.SelectedIndex = (int)profile.OutputMode;
            _myWhoosh.Text = IsDirect ? _app.MyWhooshStatus : "Not used in keystroke mode";
            _testDown.Visible = _testUp.Visible = IsDirect;
            _testDown.Enabled = _testUp.Enabled = _app.Server.IsConnected;
            _modeHelp.Text = IsDirect
                ? "In MyWhoosh, open Device Connection, click the handlebar icon at the top right and choose Yes. " +
                  "If Windows Firewall asks, allow BikeShifters on private networks."
                : "Types keys into the app in front. Works with any app. Make sure the target app's window is active.";
            _handshake.SelectedIndex = (int)profile.Handshake;
            _scan.Text = controller.IsScanning ? "Stop scanning" : "Scan";

            RefreshDevices();
            var selected = SelectedDevice() is { } address ? controller.Devices.FirstOrDefault(d => d.Address == address) : null;
            _connect.Enabled = selected?.Status == ZwiftBleManager.Status.Discovered;
            _disconnect.Enabled = selected != null && selected.Status != ZwiftBleManager.Status.Discovered;
            _forget.Enabled = selected != null;

            _buttonsHeader.Text = IsDirect ? "Button → MyWhoosh action" : "Button → Key";
            foreach (var (button, row) in _rowMap)
            {
                var mapping = profile.Mapping(button);
                row.Dot.ForeColor = _app.PressedButtons.Contains(button) ? Color.LimeGreen : Color.LightGray;
                row.Mode.SelectedIndex = (int)mapping.Action;
                if (row.Selector is ComboBox combo)
                {
                    combo.SelectedIndex = mapping.Direct is { } d ? Array.IndexOf(Enum.GetValues<ObcAction>(), d) + 1 : 0;
                    row.Mode.Enabled = mapping.Direct != null;
                    var unsupported = mapping.Direct is { } a && !_app.Server.Supports(a);
                    row.Description.Text = unsupported ? "Not supported by the connected app" : "";
                    row.Description.ForeColor = unsupported ? Color.DarkOrange : SystemColors.GrayText;
                }
                else if (row.Selector is Button record)
                {
                    record.Text = _recording == button ? "Press a key…" : mapping.Key?.DisplayName ?? "Not set";
                    row.Mode.Enabled = mapping.Key != null;
                    row.Description.Text = mapping.Key is { } k ? MyWhooshShortcuts.Action(k) ?? "Not a known MyWhoosh shortcut" : "";
                    row.Description.ForeColor = SystemColors.GrayText;
                }
            }
            _targetGroup.Visible = !IsDirect;
            _onlyFront.Checked = profile.OnlyWhenTargetFrontmost;
            if (_target.Text != profile.TargetAppName) _target.Text = profile.TargetAppName;
            _target.Enabled = profile.OnlyWhenTargetFrontmost;
            _delay.Value = Math.Clamp(profile.RepeatDelayMs, (int)_delay.Minimum, (int)_delay.Maximum);
            _interval.Value = Math.Clamp(profile.RepeatIntervalMs, (int)_interval.Minimum, (int)_interval.Maximum);
            _resetHelp.Text = IsDirect
                ? "Resets every button's action and key."
                : "MyWhoosh keys: K = shift up, I = shift down, A / D = steer, H = show/hide UI, 1–7 = emotes.";

            _trayStatus.Text = Truncate(controller.StatusText);
            _trayMyWhoosh.Text = Truncate("MyWhoosh: " + _myWhoosh.Text);
            _trayMyWhoosh.Visible = IsDirect;
            _tray.Text = Truncate("BikeShifters – " + controller.StatusText, 63);
        }
        finally { _updating = false; }
    }

    private void RefreshDevices()
    {
        var selected = SelectedDevice();
        _devices.BeginUpdate();
        _devices.Items.Clear();
        foreach (var d in _app.Controller.Devices)
        {
            var status = d.Status switch
            {
                ZwiftBleManager.Status.Discovered => $"Found ({d.Rssi} dBm)",
                ZwiftBleManager.Status.Connecting => "Connecting…",
                ZwiftBleManager.Status.SettingUp => "Setting up…",
                ZwiftBleManager.Status.Reconnecting => "Waiting to reconnect…",
                _ => "Connected",
            };
            var item = new ListViewItem([d.Label, status, d.Battery is { } b ? $"{b}%" : ""]) { Tag = d.Address };
            _devices.Items.Add(item);
            if (d.Address == selected) item.Selected = true;
        }
        if (_devices.Items.Count == 0)
            _devices.Items.Add(new ListViewItem([_app.Controller.IsScanning ? "Searching… press a button on each puck" : "No controllers found yet", "", ""]));
        _devices.EndUpdate();
    }

    private ulong? SelectedDevice() =>
        _devices.SelectedItems.Count > 0 && _devices.SelectedItems[0].Tag is ulong address ? address : null;

    private void AddLogLine(AppController.LogLine line)
    {
        _log.Items.Add($"{line.Time:HH:mm:ss.fff}  {line.Text}");
        while (_log.Items.Count > 500) _log.Items.RemoveAt(0);
        _log.TopIndex = Math.Max(0, _log.Items.Count - 1);
    }

    // MARK: Key recording (keystroke mode)

    private void StartRecording(ControllerButton button)
    {
        _recording = _recording == button ? null : button;
        RefreshUi();
    }

    protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
    {
        if (_recording is not { } button) return base.ProcessCmdKey(ref msg, keyData);
        var key = keyData & Keys.KeyCode;
        var modifiers = keyData & Keys.Modifiers;
        if (key is Keys.ShiftKey or Keys.ControlKey or Keys.Menu or Keys.LWin or Keys.RWin) return true; // wait for the real key
        if (modifiers == Keys.None && key == Keys.Escape) { _recording = null; RefreshUi(); return true; }
        if (modifiers == Keys.None && key is Keys.Delete or Keys.Back) { _recording = null; _app.SetKey(button, null); return true; }
        var mods = KeyModifiers.None;
        if (modifiers.HasFlag(Keys.Control)) mods |= KeyModifiers.Control;
        if (modifiers.HasFlag(Keys.Alt)) mods |= KeyModifiers.Alt;
        if (modifiers.HasFlag(Keys.Shift)) mods |= KeyModifiers.Shift;
        _recording = null;
        _app.SetKey(button, new KeyCombo((ushort)key, mods));
        return true;
    }

    // MARK: Window & tray

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (!_exiting && e.CloseReason == CloseReason.UserClosing)
        {
            // Keep running in the notification area.
            e.Cancel = true;
            Hide();
            if (!_trayTipShown)
            {
                _trayTipShown = true;
                _tray.ShowBalloonTip(3000, "BikeShifters is still running",
                    "It keeps your controller connected. Right-click the icon to exit.", ToolTipIcon.Info);
            }
            return;
        }
        base.OnFormClosing(e);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _app.Dispose();
            _tray.Visible = false;
            _tray.Dispose();
        }
        base.Dispose(disposing);
    }

    private void ShowWindow()
    {
        Show();
        if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
        Activate();
    }

    private void ExitApp()
    {
        _exiting = true;
        Close();
    }

    // MARK: Helpers

    private static Icon AppIcon()
    {
        try { return Icon.ExtractAssociatedIcon(Environment.ProcessPath!) ?? SystemIcons.Application; }
        catch (Exception) { return SystemIcons.Application; }
    }

    private static string Truncate(string s, int max = 100) => s.Length <= max ? s : s[..(max - 1)] + "…";

    private static Label AutoLabel() => new() { AutoSize = true, Margin = new Padding(3, 6, 3, 3) };

    private static Label HelpLabel(string text = "") =>
        new() { Text = text, AutoSize = true, MaximumSize = new Size(540, 0), ForeColor = SystemColors.GrayText, Margin = new Padding(3, 6, 3, 3) };

    private static ComboBox DropDown(int width) => new() { DropDownStyle = ComboBoxStyle.DropDownList, Width = width };

    private static TabPage Page(string title, Control content)
    {
        var page = new TabPage(title) { AutoScroll = true, Padding = new Padding(8) };
        page.Controls.Add(content);
        return page;
    }

    private static FlowLayoutPanel Stack(params Control[] controls)
    {
        var panel = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, WrapContents = false, AutoSize = true, Margin = new Padding(0) };
        panel.Controls.AddRange(controls);
        return panel;
    }

    private static FlowLayoutPanel Flow(params Control[] controls)
    {
        var panel = new FlowLayoutPanel { FlowDirection = FlowDirection.LeftToRight, WrapContents = true, AutoSize = true, MaximumSize = new Size(560, 0) };
        panel.Controls.AddRange(controls);
        return panel;
    }

    private static TableLayoutPanel Grid(params (string Label, Control Control)[] rows)
    {
        var grid = new TableLayoutPanel { ColumnCount = 2, RowCount = rows.Length, AutoSize = true };
        for (var i = 0; i < rows.Length; i++)
        {
            grid.Controls.Add(new Label { Text = rows[i].Label, AutoSize = true, Margin = new Padding(3, 6, 12, 3) }, 0, i);
            grid.Controls.Add(rows[i].Control, 1, i);
        }
        return grid;
    }

    /// <summary>A section: bold heading with its content indented below.</summary>
    private static Control Group(string title, Control content)
    {
        var heading = new Label
        {
            Text = title, AutoSize = true, Margin = new Padding(0, 6, 3, 2),
            Font = new Font(SystemFonts.MessageBoxFont!.FontFamily, SystemFonts.MessageBoxFont.Size + 1, FontStyle.Bold),
        };
        content.Margin = new Padding(8, 0, 3, 8);
        var section = Stack(heading, content);
        section.Margin = new Padding(0, 0, 0, 6);
        return section;
    }
}
