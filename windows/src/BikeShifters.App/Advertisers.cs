using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using BikeShifters.Core;

namespace BikeShifters.App;

internal static class Advertisers
{
    /// <summary>
    /// Bonjour if it's installed (MyWhoosh for Windows discovers OpenBikeControl through it), otherwise
    /// Windows' built-in mDNS service registration (Windows 10 1809+).
    /// </summary>
    public static IServiceAdvertiser Create() =>
        BonjourAdvertiser.IsAvailable ? new BonjourAdvertiser() : new WindowsDnsAdvertiser();

    /// <summary>TXT record entries the OpenBikeControl spec asks for.</summary>
    public static Dictionary<string, string> Txt(string deviceId) => new()
    {
        ["version"] = "1",
        ["id"] = deviceId,
        ["name"] = "BikeShifters",
        ["service-uuids"] = OpenBikeControl.ServiceUuid,
        ["manufacturer"] = "BikeShifters",
        ["model"] = "BikeShifters Windows",
    };
}

/// <summary>Registers the service with Apple's Bonjour service (dnssd.dll).</summary>
internal sealed class BonjourAdvertiser : IServiceAdvertiser
{
    private IntPtr _ref;

    public string Name => "Bonjour";

    public static bool IsAvailable
    {
        get
        {
            if (!NativeLibrary.TryLoad("dnssd.dll", out var handle)) return false;
            NativeLibrary.Free(handle);
            return true;
        }
    }

    public void Register(string instanceName, int port, IReadOnlyDictionary<string, string> txt, Action<string?> completed)
    {
        Dispose();
        var record = txt.SelectMany(p =>
        {
            var entry = Encoding.UTF8.GetBytes($"{p.Key}={p.Value}");
            return new[] { (byte)Math.Min(entry.Length, 255) }.Concat(entry.Take(255));
        }).ToArray();
        var networkPort = (ushort)IPAddress.HostToNetworkOrder((short)port);
        int error;
        try
        {
            // A null callback is allowed: we don't need to hear about the (default) name being accepted.
            error = DNSServiceRegister(out _ref, 0, 0, Utf8(instanceName), Utf8(OpenBikeControl.ServiceType),
                IntPtr.Zero, IntPtr.Zero, networkPort, (ushort)record.Length, record, IntPtr.Zero, IntPtr.Zero);
        }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException)
        {
            completed($"Bonjour is not available ({e.Message})");
            return;
        }
        completed(error == 0 ? null : $"Bonjour error {error}");
    }

    public void Dispose()
    {
        if (_ref == IntPtr.Zero) return;
        DNSServiceRefDeallocate(_ref);
        _ref = IntPtr.Zero;
    }

    private static byte[] Utf8(string s) => [.. Encoding.UTF8.GetBytes(s), 0];

    [DllImport("dnssd.dll", CallingConvention = CallingConvention.StdCall)]
    private static extern int DNSServiceRegister(out IntPtr sdRef, uint flags, uint interfaceIndex, byte[] name,
        byte[] regtype, IntPtr domain, IntPtr host, ushort port, ushort txtLen, byte[] txtRecord, IntPtr callBack, IntPtr context);

    [DllImport("dnssd.dll", CallingConvention = CallingConvention.StdCall)]
    private static extern void DNSServiceRefDeallocate(IntPtr sdRef);
}

/// <summary>Registers the service with Windows' own mDNS responder (DnsServiceRegister, Windows 10 1809+).</summary>
internal sealed class WindowsDnsAdvertiser : IServiceAdvertiser
{
    private const uint DnsRequestPending = 9506;

    [StructLayout(LayoutKind.Sequential)]
    private struct DNS_SERVICE_REGISTER_REQUEST
    {
        public uint Version;
        public uint InterfaceIndex;
        public IntPtr pServiceInstance;
        public IntPtr pRegisterCompletionCallback;
        public IntPtr pQueryContext;
        public IntPtr hCredentials;
        public int unicastEnabled;
    }

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate void RegisterComplete(uint status, IntPtr context, IntPtr instance);

    // Kept alive for as long as Windows may call back.
    private static readonly RegisterComplete Callback = OnComplete;
    private static readonly IntPtr CallbackPointer = Marshal.GetFunctionPointerForDelegate(Callback);
    private static readonly Dictionary<IntPtr, Action<uint>> Pending = [];

    private IntPtr _request;
    private IntPtr _instance;
    private IntPtr _ip4;

    public string Name => "Windows mDNS";

    public void Register(string instanceName, int port, IReadOnlyDictionary<string, string> txt, Action<string?> completed)
    {
        Dispose();
        var host = Dns.GetHostName() + ".local";
        if (PreferredIPv4() is { } address)
        {
            _ip4 = Marshal.AllocHGlobal(4);
            Marshal.Copy(address.GetAddressBytes(), 0, _ip4, 4);
        }
        try
        {
            _instance = DnsServiceConstructInstance($"{instanceName}.{OpenBikeControl.ServiceType}.local", host, _ip4,
                IntPtr.Zero, (ushort)port, 0, 0, (uint)txt.Count, txt.Keys.ToArray(), txt.Values.ToArray());
        }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException)
        {
            completed("This version of Windows can't advertise network services. Install Bonjour.");
            return;
        }
        if (_instance == IntPtr.Zero) { completed("Couldn't create the service record"); return; }

        _request = Marshal.AllocHGlobal(Marshal.SizeOf<DNS_SERVICE_REGISTER_REQUEST>());
        Marshal.StructureToPtr(new DNS_SERVICE_REGISTER_REQUEST
        {
            Version = 1, // DNS_QUERY_REQUEST_VERSION1
            pServiceInstance = _instance,
            pRegisterCompletionCallback = CallbackPointer,
            pQueryContext = _request,
        }, _request, false);

        var context = SynchronizationContext.Current;
        lock (Pending)
        {
            Pending[_request] = status =>
            {
                var error = status == 0 ? null : $"Windows mDNS error {status}";
                if (context != null) context.Post(_ => completed(error), null); else completed(error);
            };
        }
        var result = DnsServiceRegister(_request, IntPtr.Zero);
        if (result != DnsRequestPending)
        {
            lock (Pending) Pending.Remove(_request);
            completed($"Windows mDNS error {result}");
        }
    }

    public void Dispose()
    {
        if (_request != IntPtr.Zero)
        {
            var request = _request;
            var instance = _instance;
            var ip4 = _ip4;
            // Free the memory once Windows confirms the de-registration (it reads the request until then).
            lock (Pending)
            {
                Pending[request] = _ =>
                {
                    DnsServiceFreeInstance(instance);
                    Marshal.FreeHGlobal(request);
                    if (ip4 != IntPtr.Zero) Marshal.FreeHGlobal(ip4);
                };
            }
            if (DnsServiceDeRegister(request, IntPtr.Zero) != DnsRequestPending)
            {
                lock (Pending) Pending.Remove(request);
            }
        }
        _request = _instance = _ip4 = IntPtr.Zero;
    }

    private static void OnComplete(uint status, IntPtr context, IntPtr instance)
    {
        if (instance != IntPtr.Zero) DnsServiceFreeInstance(instance);
        Action<uint>? action;
        lock (Pending)
        {
            if (!Pending.Remove(context, out action)) return;
        }
        action(status);
    }

    /// <summary>The IPv4 address of the active network adapter with a default gateway, if any.</summary>
    private static IPAddress? PreferredIPv4() =>
        NetworkInterface.GetAllNetworkInterfaces()
            .Where(n => n.OperationalStatus == OperationalStatus.Up && n.NetworkInterfaceType != NetworkInterfaceType.Loopback)
            .Select(n => n.GetIPProperties())
            .Where(p => p.GatewayAddresses.Any(g => g.Address.AddressFamily == AddressFamily.InterNetwork))
            .SelectMany(p => p.UnicastAddresses)
            .Select(u => u.Address)
            .FirstOrDefault(a => a.AddressFamily == AddressFamily.InterNetwork);

    [DllImport("dnsapi.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr DnsServiceConstructInstance(string serviceName, string hostName, IntPtr ip4, IntPtr ip6,
        ushort port, ushort priority, ushort weight, uint propertiesCount,
        [MarshalAs(UnmanagedType.LPArray, ArraySubType = UnmanagedType.LPWStr)] string[] keys,
        [MarshalAs(UnmanagedType.LPArray, ArraySubType = UnmanagedType.LPWStr)] string[] values);

    [DllImport("dnsapi.dll")]
    private static extern uint DnsServiceRegister(IntPtr request, IntPtr cancel);

    [DllImport("dnsapi.dll")]
    private static extern uint DnsServiceDeRegister(IntPtr request, IntPtr cancel);

    [DllImport("dnsapi.dll")]
    private static extern void DnsServiceFreeInstance(IntPtr instance);
}
