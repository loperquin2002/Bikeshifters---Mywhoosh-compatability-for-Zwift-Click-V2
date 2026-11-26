using System.Net;
using System.Net.Sockets;

namespace BikeShifters.Core;

public enum SendResult { Sent, NoClient, Unsupported }

/// <summary>Something that can deliver OpenBikeControl actions (the server, or a fake in tests).</summary>
public interface IDirectOutput
{
    SendResult Send(ObcAction action, bool pressed);
}

/// <summary>Announces the server on the local network (Bonjour or Windows' own mDNS).</summary>
public interface IServiceAdvertiser : IDisposable
{
    string Name { get; }
    /// <summary>Starts advertising. Calls <paramref name="completed"/> with null on success or an error.</summary>
    void Register(string instanceName, int port, IReadOnlyDictionary<string, string> txt, Action<string?> completed);
}

/// <summary>
/// OpenBikeControl TCP server: apps connect, optionally send App Information, and receive button states.
/// Thread-safe; events are raised through the <c>post</c> callback (e.g. onto the UI thread).
/// </summary>
public sealed class ObcServer : IDirectOutput, IDisposable
{
    /// <summary>Button messages have no length prefix, so they're spaced out (and Nagle is off).</summary>
    public static readonly TimeSpan MessageGap = TimeSpan.FromMilliseconds(50);
    private const int MaxClients = 4;

    private sealed class Client(TcpClient tcp)
    {
        public readonly TcpClient Tcp = tcp;
        public readonly OpenBikeControl.StreamParser Parser = new();
        public readonly Queue<OpenBikeControl.Change> Queue = new();
        public OpenBikeControl.AppInfo? Info;
        public bool Pumping;
    }

    private readonly Action<Action> _post;
    private readonly object _lock = new();
    private readonly List<Client> _clients = [];
    private TcpListener? _listener;
    private CancellationTokenSource? _cts;

    public int Port { get; private set; }
    public bool IsRunning => _listener != null;

    public event Action? Changed;
    public event Action<string>? Log;

    public ObcServer(Action<Action>? post = null) => _post = post ?? (a => a());

    public int ClientCount { get { lock (_lock) return _clients.Count; } }
    public bool IsConnected => ClientCount > 0;

    /// <summary>App Information from the most recently connected app that sent it.</summary>
    public OpenBikeControl.AppInfo? AppInfo
    {
        get { lock (_lock) return _clients.LastOrDefault(c => c.Info != null)?.Info; }
    }

    public bool Supports(ObcAction action) => AppInfo?.Supports(action) ?? true;

    /// <summary>Listens on <paramref name="port"/>, or any free port if it's taken. Returns the bound port.</summary>
    public int Start(int port = OpenBikeControl.PreferredPort)
    {
        if (_listener != null) return Port;
        var listener = Bind(port) ?? Bind(0) ?? throw new InvalidOperationException("Couldn't open a TCP port");
        _listener = listener;
        Port = ((IPEndPoint)listener.LocalEndpoint).Port;
        _cts = new CancellationTokenSource();
        _ = AcceptLoop(listener, _cts.Token);
        Emit($"OpenBikeControl: waiting for MyWhoosh on port {Port}");
        return Port;
    }

    public void Stop()
    {
        _cts?.Cancel();
        _listener?.Stop();
        _listener = null;
        List<Client> clients;
        lock (_lock) { clients = [.. _clients]; _clients.Clear(); }
        foreach (var c in clients) c.Tcp.Dispose();
        RaiseChanged();
    }

    public void Dispose() => Stop();

    public SendResult Send(ObcAction action, bool pressed)
    {
        List<Client> targets;
        lock (_lock)
        {
            if (_clients.Count == 0) return SendResult.NoClient;
            targets = _clients.Where(c => c.Info?.Supports(action) ?? true).ToList();
            if (targets.Count == 0) return SendResult.Unsupported;
            foreach (var c in targets) c.Queue.Enqueue(new(action, pressed));
        }
        foreach (var c in targets) _ = Pump(c);
        return SendResult.Sent;
    }

    /// <summary>Binds <paramref name="port"/> (IPv6 + IPv4), or returns null if it's taken.</summary>
    private static TcpListener? Bind(int port)
    {
        try { return Listen(IPAddress.IPv6Any, port, dualMode: true); }
        catch (SocketException e) when (e.SocketErrorCode == SocketError.AddressAlreadyInUse) { return null; }
        catch (SocketException)
        {
            // No IPv6 on this machine: IPv4 only.
            try { return Listen(IPAddress.Any, port, dualMode: false); }
            catch (SocketException) { return null; }
        }
    }

    private static TcpListener Listen(IPAddress address, int port, bool dualMode)
    {
        var listener = new TcpListener(address, port);
        if (dualMode) listener.Server.DualMode = true;
        // Windows otherwise lets another socket bind the same port, so two apps could share it silently.
        if (OperatingSystem.IsWindows()) listener.ExclusiveAddressUse = true;
        listener.Start();
        return listener;
    }

    private async Task AcceptLoop(TcpListener listener, CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            TcpClient tcp;
            try { tcp = await listener.AcceptTcpClientAsync(ct); }
            catch (Exception) when (ct.IsCancellationRequested) { return; }
            catch (Exception e) { Emit($"OpenBikeControl: accept failed – {e.Message}"); continue; }

            Client client;
            lock (_lock)
            {
                if (_clients.Count >= MaxClients) { tcp.Dispose(); continue; }
                tcp.NoDelay = true;
                client = new Client(tcp);
                _clients.Add(client);
            }
            Emit("OpenBikeControl: app connected");
            RaiseChanged();
            _ = ReceiveLoop(client, ct);
        }
    }

    private async Task ReceiveLoop(Client client, CancellationToken ct)
    {
        var buffer = new byte[4096];
        try
        {
            var stream = client.Tcp.GetStream();
            while (true)
            {
                var n = await stream.ReadAsync(buffer, ct);
                if (n == 0) break;
                List<OpenBikeControl.Incoming> messages;
                lock (_lock) messages = client.Parser.Append(buffer.AsSpan(0, n));
                foreach (var message in messages) Handle(client, message);
            }
        }
        catch (Exception) { /* connection closed or server stopped */ }
        Remove(client);
    }

    private void Handle(Client client, OpenBikeControl.Incoming message)
    {
        switch (message)
        {
            case OpenBikeControl.Incoming.App app:
                lock (_lock) client.Info = app.Info;
                var ids = app.Info.ButtonIds.Length == 0 ? "all buttons" : app.Info.ButtonIds.ToHex();
                Emit($"OpenBikeControl: {app.Info.AppId} {app.Info.Version}, supports {ids}");
                RaiseChanged();
                break;
            case OpenBikeControl.Incoming.Unknown unknown:
                Emit($"OpenBikeControl: unrecognised data {unknown.Bytes.Take(32).ToHex()}");
                break;
        }
    }

    private async Task Pump(Client client)
    {
        lock (_lock)
        {
            if (client.Pumping) return;
            client.Pumping = true;
        }
        try
        {
            while (true)
            {
                byte[] bytes;
                lock (_lock)
                {
                    if (client.Queue.Count == 0 || !_clients.Contains(client)) { client.Pumping = false; return; }
                    bytes = OpenBikeControl.Encode(OpenBikeControl.NextBatch(client.Queue));
                }
                await client.Tcp.GetStream().WriteAsync(bytes);
                await Task.Delay(MessageGap);
            }
        }
        catch (Exception)
        {
            lock (_lock) client.Pumping = false;
            Remove(client);
        }
    }

    private void Remove(Client client)
    {
        bool removed;
        lock (_lock) removed = _clients.Remove(client);
        client.Tcp.Dispose();
        if (!removed) return;
        Emit("OpenBikeControl: app disconnected");
        RaiseChanged();
    }

    private void Emit(string text) => _post(() => Log?.Invoke(text));
    private void RaiseChanged() => _post(() => Changed?.Invoke());
}
