using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using HarmonyLib;

// Opt-in two-process QA. The shipped lobby and all gameplay packets stay untouched.
internal static class DualTransport
{
    const int Header = 18; // Session GUID, sender role, channel.
    static readonly string[] Channels = { "Pose", "Effect", "Health", "Party", "Damage", "Chest", "World", "Session" };
    static readonly int[] Sizes = { 132, 62, 24, 276, 28, 48, 72, 120 };
    static readonly Dictionary<string, int> routes = new();
    static readonly Queue<byte[]>[] incoming = new Queue<byte[]>[Channels.Length];
    static readonly int[] sent = new int[Channels.Length], read = new int[Channels.Length];
    static readonly byte[] envelope = new byte[Header + 276];
    static UdpClient socket;
    static IPEndPoint partner;
    static bool isHost;
    static byte remoteRole;
    static ulong lobby;
    static long nextReport, nextError;

    internal static void Start(Harmony h, bool host, Guid token, int port)
    {
        if (socket != null) throw new InvalidOperationException("Dual QA already started.");
        if (token == Guid.Empty) throw new ArgumentException("Missing QA session token.", nameof(token));
        if (port < 1 || port > 65534) throw new ArgumentOutOfRangeException(nameof(port));

        var type = Type.GetType("NoahCoop.SteamLobby, NoahCoop", true);
        const BindingFlags flags = BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic;
        var patches = new List<(MethodInfo target, MethodInfo prefix)>();
        void Add(string target, string prefix)
        {
            var original = type.GetMethod(target, flags) ?? throw new MissingMethodException(type.FullName, target);
            var replacement = typeof(DualTransport).GetMethod(prefix, flags) ?? throw new MissingMethodException(prefix);
            patches.Add((original, replacement));
        }
        Add("Tick", nameof(Poll));

        Add("get_PlayingOnline", nameof(Online));
        Add("get_Hosting", nameof(Hosting));
        Add("get_LauncherGuest", nameof(Guest));
        Add("get_CanTest", nameof(Disabled));
        Add("IsPeer", nameof(IsPeer));
        Add("Persona", nameof(Persona));
        Add("get_LobbyId", nameof(LobbyId));
        for (int i = 0; i < Channels.Length; i++)
        {
            incoming[i] = new Queue<byte[]>();
            if (type.GetMethod("Send" + Channels[i], flags) == null) continue; // older mod builds lack some channels
            string send = "Send" + Channels[i], receive = "Read" + Channels[i];
            routes[send] = routes[receive] = i;
            Add(send, nameof(Send));
            Add(receive, nameof(Read));
        }

        Directory.CreateDirectory(DriverLoop.Dir);
        isHost = host;
        remoteRole = (byte)(host ? 2 : 1);
        token.TryWriteBytes(envelope);
        envelope[16] = (byte)(host ? 1 : 2);
        lobby = BinaryPrimitives.ReadUInt64LittleEndian(envelope) | 1UL;
        var local = new IPEndPoint(IPAddress.Loopback, host ? port : port + 1);
        bool bridge = Environment.GetEnvironmentVariable("NOAH_BRIDGE")=="1";
        partner = new IPEndPoint(IPAddress.Loopback, bridge ? port+(host ? 2 : 3) : host ? port+1 : port);
        int installed = 0;
        try
        {
            socket = new UdpClient(AddressFamily.InterNetwork);
            socket.ExclusiveAddressUse = true;
            socket.Client.ReceiveBufferSize=1048576;
            socket.Client.Bind(local);
            socket.Connect(partner);
            foreach (var patch in patches)
            {
                h.Patch(patch.target, prefix: new HarmonyMethod(patch.prefix));
                installed++;
            }
            DriverLoop.Log($"Dual QA {(host ? "host" : "guest")} {local} -> {partner}, Steam bridge={bridge}");
            nextReport = Environment.TickCount64 + 10000;
        }
        catch
        {
            socket?.Dispose();
            socket = null;
            for (int i = installed - 1; i >= 0; i--)
                h.Unpatch(patches[i].target, patches[i].prefix);
            throw;
        }
    }

    // OnlinePlayers performs its own pose freshness and room checks. Let both
    // instances start publishing immediately, even when one launches first.
    static bool Online(ref bool __result) { __result = socket != null && DualSession.Ready; return false; }
    static bool Guest(ref bool __result) { __result = !isHost && DualSession.Ready; return false; }
    static bool Hosting(ref bool __result) { __result = isHost; return false; }
    static bool Disabled(ref bool __result) { __result = false; return false; }
    static bool LobbyId(ref ulong __result) { __result = lobby; return false; }
    static bool IsPeer(ulong __0, ref bool __result) { __result = __0 == remoteRole; return false; }
    static bool Persona(bool __0, ref string __result)
    {
        __result = isHost != __0 ? "QA Host" : "QA Guest";
        return false;
    }

    static void Warn(SocketException ex)
    {
        // Windows reports ICMP port-unreachable while the other game is starting.
        if (ex.SocketErrorCode == SocketError.ConnectionReset || Environment.TickCount64 < nextError) return;
        nextError = Environment.TickCount64 + 5000;
        DriverLoop.Log("Dual QA socket: " + ex.SocketErrorCode);
    }

    static bool Send(MethodBase __originalMethod, byte[] __0)
    {
        int channel = routes[__originalMethod.Name];
        if (__0 == null || __0.Length != Sizes[channel]) return false;
        envelope[17] = (byte)channel;
        Buffer.BlockCopy(__0, 0, envelope, Header, __0.Length);
        try
        {
            socket.Send(envelope, Header + __0.Length);
            sent[channel]++;
        }
        catch (SocketException ex) { Warn(ex); }
        return false;
    }

    static bool Poll()
    {
        try
        {
            for (int n = 0; n < 768 && socket.Available > 0; n++)
            {
                IPEndPoint source = null;
                var packet = socket.Receive(ref source);
                if (!partner.Equals(source) || packet.Length < Header || packet[16] != remoteRole ||
                    !packet.AsSpan(0, 16).SequenceEqual(envelope.AsSpan(0, 16))) continue;
                int channel = packet[17];
                if (channel >= Channels.Length || packet.Length != Header + Sizes[channel] ||
                    BinaryPrimitives.ReadUInt64LittleEndian(packet.AsSpan(Header)) != lobby) continue;
                var queue = incoming[channel];
                if (queue.Count >= 768) queue.Dequeue();
                queue.Enqueue(packet);
            }
        }
        catch (SocketException ex) { Warn(ex); }
        if (Environment.TickCount64 >= nextReport)
        {
            nextReport = Environment.TickCount64 + 10000;
            DriverLoop.Log($"Dual QA pose/effect/health/party/damage/chest/world/session sent={string.Join("/", sent)} read={string.Join("/", read)}");
        }
        return false;
    }

    static bool Read(MethodBase __originalMethod, byte[] __0, ref uint __1, ref ulong __2, ref bool __result)
    {
        __result = false;
        __1 = 0;
        __2 = 0;
        int channel = routes[__originalMethod.Name];
        if (__0 == null || __0.Length < Sizes[channel] || !incoming[channel].TryDequeue(out var packet)) return false;
        Buffer.BlockCopy(packet, Header, __0, 0, Sizes[channel]);
        __1 = (uint)Sizes[channel];
        __2 = remoteRole;
        __result = true;
        if (++read[channel] == 1) DriverLoop.Log("Dual QA first peer packet: " + Channels[channel]);
        return false;
    }
}






