using System.Text;

namespace BikeShifters.Core;

/// <summary>Actions a button can trigger over OpenBikeControl. Values are the protocol's button IDs.</summary>
public enum ObcAction : byte
{
    ShiftUp = 0x01, ShiftDown = 0x02,
    Up = 0x10, Down = 0x11, Left = 0x12, Right = 0x13,
    Select = 0x14, Back = 0x15, Menu = 0x16, Home = 0x17,
    SteerLeft = 0x18, SteerRight = 0x19,
    Emote = 0x20,
    IncreaseDifficulty = 0x30, DecreaseDifficulty = 0x31, SkipInterval = 0x32, Pause = 0x33, Resume = 0x34,
    Lap = 0x35, UTurn = 0x37,
    CameraView = 0x40, HudToggle = 0x44, MapToggle = 0x45,
    PowerUp = 0x50,
}

/// <summary>
/// OpenBikeControl wire protocol v1 (https://github.com/OpenBikeControl/openbikecontrol-protocol).
/// We play the device: the trainer app (MyWhoosh) discovers us over mDNS and connects over TCP.
/// </summary>
public static class OpenBikeControl
{
    public const string ServiceType = "_openbikecontrol._tcp";
    public const string ServiceUuid = "d273f680-d548-419d-b9d1-fa0472345229";
    /// <summary>BikeControl's port. Apps read the real port from mDNS, so this is only a preference.</summary>
    public const int PreferredPort = 36867;

    public const byte ButtonStateMessage = 0x01;
    public const byte HapticMessage = 0x03;
    public const byte AppInfoMessage = 0x04;

    public static string Label(this ObcAction action) => action switch
    {
        ObcAction.ShiftUp => "Shift up",
        ObcAction.ShiftDown => "Shift down",
        ObcAction.SteerLeft => "Steer left",
        ObcAction.SteerRight => "Steer right",
        ObcAction.Up => "Menu up",
        ObcAction.Down => "Menu down",
        ObcAction.Left => "Left / look left",
        ObcAction.Right => "Right / look right",
        ObcAction.Select => "Select / confirm",
        ObcAction.Back => "Back / cancel",
        ObcAction.Menu => "Open menu",
        ObcAction.Home => "Home screen",
        ObcAction.CameraView => "Change camera",
        ObcAction.HudToggle => "Show / hide UI",
        ObcAction.MapToggle => "Show / hide map",
        ObcAction.Emote => "Emote",
        ObcAction.UTurn => "U-turn",
        ObcAction.PowerUp => "Power-up",
        ObcAction.IncreaseDifficulty => "Increase difficulty",
        ObcAction.DecreaseDifficulty => "Decrease difficulty",
        ObcAction.SkipInterval => "Skip interval",
        ObcAction.Pause => "Pause",
        ObcAction.Resume => "Resume",
        ObcAction.Lap => "Lap",
        _ => action.ToString(),
    };

    /// <summary>The direct action matching one of MyWhoosh's default keyboard shortcuts.</summary>
    public static ObcAction? EquivalentTo(KeyCombo combo)
    {
        if (combo.Modifiers != KeyModifiers.None) return null;
        return KeyNames.Name(combo.VirtualKey) switch
        {
            "K" => ObcAction.ShiftUp,
            "I" => ObcAction.ShiftDown,
            "A" or "←" => ObcAction.SteerLeft,
            "D" or "→" => ObcAction.SteerRight,
            "H" => ObcAction.HudToggle,
            "1" or "2" or "3" or "4" or "5" or "6" or "7" => ObcAction.Emote,
            _ => null,
        };
    }

    public readonly record struct Change(ObcAction Action, bool Pressed);

    public static byte[] Encode(IEnumerable<Change> changes) =>
        [ButtonStateMessage, .. changes.SelectMany(c => new[] { (byte)c.Action, (byte)(c.Pressed ? 1 : 0) })];

    /// <summary>
    /// Takes as many queued changes as fit in one message: each action at most once and in order, so several
    /// buttons can share a message but a press and its release never do.
    /// </summary>
    public static List<Change> NextBatch(Queue<Change> queue)
    {
        var seen = new HashSet<ObcAction>();
        var batch = new List<Change>();
        while (queue.Count > 0 && seen.Add(queue.Peek().Action)) batch.Add(queue.Dequeue());
        return batch;
    }

    /// <summary>App Information: what the connected app is and which button IDs it supports (empty = all).</summary>
    public sealed record AppInfo(string AppId, string Version, byte[] ButtonIds)
    {
        public bool Supports(ObcAction action) => ButtonIds.Length == 0 || ButtonIds.Contains((byte)action);
    }

    public abstract record Incoming
    {
        public sealed record App(AppInfo Info) : Incoming;
        public sealed record Haptic : Incoming;
        public sealed record Unknown(byte[] Bytes) : Incoming;
    }

    /// <summary>Reassembles app messages from arbitrarily split or merged TCP chunks.</summary>
    public sealed class StreamParser
    {
        private readonly List<byte> _buffer = [];

        public List<Incoming> Append(ReadOnlySpan<byte> bytes)
        {
            _buffer.AddRange(bytes.ToArray());
            var output = new List<Incoming>();
            while (_buffer.Count > 0)
            {
                switch (_buffer[0])
                {
                    case HapticMessage:
                        if (_buffer.Count < 4) return output;
                        _buffer.RemoveRange(0, 4);
                        output.Add(new Incoming.Haptic());
                        break;
                    case AppInfoMessage:
                        if (_buffer.Count >= 2 && _buffer[1] != 0x01) { output.Add(DropAll()); break; }
                        if (TryParseAppInfo(out var info, out var length) is false) return output;
                        _buffer.RemoveRange(0, length);
                        output.Add(new Incoming.App(info!));
                        break;
                    default:
                        output.Add(DropAll());
                        break;
                }
            }
            return output;
        }

        private Incoming DropAll()
        {
            var bytes = _buffer.ToArray();
            _buffer.Clear();
            return new Incoming.Unknown(bytes);
        }

        /// <summary>[04][version][idLen][id…][verLen][ver…][count][ids…]</summary>
        private bool TryParseAppInfo(out AppInfo? info, out int length)
        {
            info = null;
            length = 0;
            var i = 2;
            byte[]? Block()
            {
                if (i >= _buffer.Count) return null;
                var end = i + 1 + _buffer[i];
                if (end > _buffer.Count) return null;
                var block = _buffer.GetRange(i + 1, _buffer[i]).ToArray();
                i = end;
                return block;
            }
            if (Block() is not { } id || Block() is not { } version || Block() is not { } buttons) return false;
            info = new AppInfo(Encoding.UTF8.GetString(id), Encoding.UTF8.GetString(version), buttons);
            length = i;
            return true;
        }
    }
}
