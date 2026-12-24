using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.1-b step 12 (S51): is the link between a player's game and the server alive?
    // Both sides send a small pulse four times a second and note when they last heard one. A thread of its own does this,
    // because a game that loads a room draws no frame for seconds: that is no lost link. The main thread only reads the
    // result (ServerLinks on the server, RouteLink and LinkHold in a game).
    //   N S 1 20 + attachment + ms since the sender's last frame (4) + ms since the sender last heard this side (4) + state
    //            + process ID (4) + the sender's clock (4), sent unreliably. The clock tells a late pulse from a new one, also when
    //            one side has begun to follow the link anew (a player who left and came straight back)
    // to the server on channel 91, to P1's game on 92 and to P2's on 93. "Since the sender last heard this side" makes a
    // link that works in one direction only count as lost on both sides.
    internal enum LinkState : byte { None, Playing, Waiting, Lost, Leaving }

    internal static class LinkPulse
    {
        internal const float LostAfter = 3, Keep = 10;
        const int Size = 29, ToServer = 91, Every = 250;
        const string Dll = "steam_api64";
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamNetworking_SendP2PPacket(IntPtr n, ulong to, byte[] data, uint len, int type, int channel);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamNetworking_ReadP2PPacket(IntPtr n, [Out] byte[] dest, uint cap, out uint len, out ulong from, int channel);

        sealed class End
        {
            internal ulong To, Attachment;
            internal long Since, HeardAt, SentAt;
            internal uint Deaf, Busy, Last;
            internal int Pid;
            internal LinkState State, Says;
        }
        // What the main thread sees of one link, in seconds.
        // Age counts from the last pulse, or from when this
        // side began to follow the link: one that never brings a pulse is lost after the same 3 s.
        internal struct View { internal bool Followed, Heard; internal float Age, Deaf, Busy; internal int Pid; internal LinkState Says; internal bool Down => Followed && (Age > LostAfter || Deaf > LostAfter); internal bool Up => Heard && !Down && Age < 1; }

        static readonly object gate = new();
        // The server: one per slot. A game: its own slot's. The third is a game's that has asked to come in and has no answer yet:
        // it only sends, so the server hears it from the first moment even if that game loads just then and reads the answer late.
        static readonly End[] ends = new End[3];
        const int Asking = 3;
        internal static void Ask(IntPtr through, ulong to, ulong attachment) => Follow(through, false, Asking, to, attachment, LinkState.None);
        static readonly byte[] inbox = new byte[64], outbox = new byte[Size];
        static readonly int pid = Environment.ProcessId;
        static IntPtr net;
        static bool server, stopped;
        static Thread thread;
        static long frame = Environment.TickCount64;

        // Every frame, on the main thread.
        internal static void Frame() => Interlocked.Exchange(ref frame, Environment.TickCount64);

        internal static void Follow(IntPtr through, bool asServer, int number, ulong to, ulong attachment, LinkState state)
        {
            lock (gate)
            {
                net = through; server = asServer;
                if (!asServer && number != Asking) ends[Asking - 1] = null;
                var e = ends[number - 1];
                if (e == null || e.Attachment != attachment || e.To != to)
                    ends[number - 1] = e = new End { To = to, Attachment = attachment, Since = Environment.TickCount64 };
                e.State = state;
                if (thread != null || stopped) return;
                thread = new Thread(Run) { IsBackground = true, Name = "NoahCoop link" };
                thread.Start();
            }
        }
        internal static void Say(int number, LinkState state) { lock (gate) if (ends[number - 1] is { } e) e.State = state; }
        internal static void Forget(int number) { lock (gate) { ends[number - 1] = null; if (!server) ends[Asking - 1] = null; } }

        internal static View Of(int number)
        {
            lock (gate)
            {
                var e = number is 1 or 2 ? ends[number - 1] : null;
                if (e == null) return default;
                return new View { Followed = true, Heard = e.HeardAt != 0, Age = (Environment.TickCount64 - Math.Max(e.Since, e.HeardAt)) / 1000f, Deaf = e.Deaf / 1000f, Busy = e.Busy / 1000f, Pid = e.Pid, Says = e.Says };
            }
        }

        // This process ends, or the server ends hosting: said a few times, so the other side need not wait for silence.
        internal static void Stop(bool leaving)
        {
            lock (gate)
            {
                if (stopped) return;
                stopped = true;
                for (int i = 0; leaving && i < 3; i++)
                {
                    foreach (var e in ends) if (e != null) { e.State = LinkState.Leaving; Send(e, Environment.TickCount64); }
                    Thread.Sleep(30);
                }
            }
        }

        // Its own method so the test driver can cut the link: then nothing leaves and nothing counts as arrived.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static bool Open() => true;

        static int ChannelTo(int number) => server ? ToServer + number : ToServer;
        static void Run()
        {
            while (true)
            {
                Thread.Sleep(50);
                lock (gate)
                {
                    if (stopped) return;
                    if (net == IntPtr.Zero) continue;
                    if (server) Receive(ToServer);
                    else for (int i = 0; i < 2; i++) if (ends[i] != null) Receive(ToServer + i + 1);
                    long now = Environment.TickCount64;
                    foreach (var e in ends) if (e != null && now - e.SentAt >= Every) Send(e, now);
                }
            }
        }

        static void Receive(int channel)
        {
            for (int i = 0; i < 64 && SteamAPI_ISteamNetworking_ReadP2PPacket(net, inbox, (uint)inbox.Length, out uint size, out ulong from, channel); i++)
            {
                if (size != Size || inbox[0] != 78 || inbox[1] != 83 || inbox[2] != 1 || inbox[3] != 20 || !Open()) continue;
                ulong attachment = BitConverter.ToUInt64(inbox, 4);
                foreach (var e in ends)
                {
                    if (e == null || e.To != from || e.Attachment != attachment) continue;
                    uint sent = BitConverter.ToUInt32(inbox, 25);
                    if (e.HeardAt != 0 && unchecked((int)(sent - e.Last)) <= 0) break;   // late
                    e.Last = sent; e.HeardAt = Environment.TickCount64;
                    e.Busy = BitConverter.ToUInt32(inbox, 12); e.Deaf = BitConverter.ToUInt32(inbox, 16);
                    e.Says = (LinkState)inbox[20]; e.Pid = BitConverter.ToInt32(inbox, 21);
                    break;
                }
            }
        }

        static void Send(End e, long now)
        {
            e.SentAt = now;
            if (net == IntPtr.Zero || !Open()) return;
            var b = outbox;
            b[0] = 78; b[1] = 83; b[2] = 1; b[3] = 20; BitConverter.GetBytes(e.Attachment).CopyTo(b, 4);
            BitConverter.GetBytes((uint)Math.Max(0, now - Interlocked.Read(ref frame))).CopyTo(b, 12);
            BitConverter.GetBytes(e == ends[Asking - 1] ? 0 : (uint)Math.Max(0, now - Math.Max(e.Since, e.HeardAt))).CopyTo(b, 16);
            b[20] = (byte)e.State; BitConverter.GetBytes(pid).CopyTo(b, 21); BitConverter.GetBytes(unchecked((uint)now)).CopyTo(b, 25);
            SteamAPI_ISteamNetworking_SendP2PPacket(net, e.To, b, Size, 0, ChannelTo(Array.IndexOf(ends, e) + 1));
        }

        // Only for a game on this same PC (P1's): whether its process is really gone.
        internal static bool Ended(int process)
        {
            if (process == 0) return false;
            try { using var p = Process.GetProcessById(process); return p.HasExited; }
            catch (ArgumentException) { return true; }
            catch (Exception) { return false; }
        }
    }
}
