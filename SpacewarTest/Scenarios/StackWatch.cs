using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

// QA only: a small debugger for one question about a test server (Probe-StackWrites.ps1). UnityPlayer's animation graph
// update stores a function pointer on the main thread's stack (+0x878247) and calls it some 60 instructions later
// (+0x879834). In two crashes its upper half had become 1.0. This holds the main thread right after the store while all
// other threads run, with a hardware write watch on those bytes in every one of them:
//   a watch hit                      another thread writes there, and its stack is logged
//   changed bytes without a hit      a write the watch cannot see (the kernel)
//   neither, over many holds         no software writer
public static class StackWatch
{
    const uint AfterStore = 0x87824B;      // mov [rbp-59h],rax has just run
    const uint BeforeStore = 0x878247;
    const int CtxSize = 1232, FlagsAt = 0x30, EFlagsAt = 0x44, Dr0At = 0x48, Dr6At = 0x68, Dr7At = 0x70, RegsAt = 0x78, RspAt = 0x98, RbpAt = 0xA0, RipAt = 0xF8;
    const uint DebugAndControl = 0x00100011, All = 0x0010001F;

    [DllImport("kernel32", SetLastError = true)] static extern bool DebugActiveProcess(int pid);
    [DllImport("kernel32", SetLastError = true)] static extern bool DebugActiveProcessStop(int pid);
    [DllImport("kernel32")] static extern bool DebugSetProcessKillOnExit(bool kill);
    [DllImport("kernel32", SetLastError = true)] static extern bool WaitForDebugEvent(IntPtr e, uint ms);
    [DllImport("kernel32")] static extern bool ContinueDebugEvent(int pid, int tid, uint status);
    [DllImport("kernel32", SetLastError = true)] static extern bool GetThreadContext(IntPtr t, IntPtr c);
    [DllImport("kernel32", SetLastError = true)] static extern bool SetThreadContext(IntPtr t, IntPtr c);
    [DllImport("kernel32")] static extern uint SuspendThread(IntPtr t);
    [DllImport("kernel32")] static extern uint ResumeThread(IntPtr t);
    [DllImport("kernel32")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32")] static extern bool ReadProcessMemory(IntPtr p, IntPtr a, byte[] b, IntPtr n, out IntPtr read);
    [DllImport("kernel32")] static extern bool WriteProcessMemory(IntPtr p, IntPtr a, byte[] b, IntPtr n, out IntPtr done);

    static IntPtr process, context;
    static readonly Dictionary<int, IntPtr> threads = new Dictionary<int, IntPtr>();
    static readonly List<string> lines = new List<string>();
    static List<KeyValuePair<string, ulong[]>> modules;
    static ulong unity, watched;
    static int pid, main;

    static void Log(string s) { lines.Add(DateTime.UtcNow.ToString("O") + " " + s); }
    static string Where(ulong a)
    {
        foreach (var m in modules) if (a >= m.Value[0] && a < m.Value[1]) return m.Key + "+0x" + (a - m.Value[0]).ToString("X");
        return null;
    }
    static byte[] Read(ulong a, int n) { var b = new byte[n]; IntPtr r; return ReadProcessMemory(process, (IntPtr)(long)a, b, (IntPtr)n, out r) ? b : null; }
    static bool Get(IntPtr t) { Marshal.WriteInt32(context, FlagsAt, unchecked((int)All)); return GetThreadContext(t, context); }
    static ulong Reg(int at) { return unchecked((ulong)Marshal.ReadInt64(context, at)); }

    // Main thread: stops at the instruction after the store. Every other thread: writes to the four watched bytes.
    static void Arm(int tid, IntPtr handle)
    {
        Marshal.WriteInt32(context, FlagsAt, unchecked((int)0x00100010));
        for (int i = 0; i < 4; i++) Marshal.WriteInt64(context, Dr0At + 8 * i, 0);
        Marshal.WriteInt64(context, Dr6At, 0);
        long dr7 = 0;
        if (main == 0 || tid == main) { Marshal.WriteInt64(context, Dr0At, (long)(unity + AfterStore)); Marshal.WriteInt64(context, Dr0At + 8, (long)(unity + BeforeStore)); dr7 = 0x5; }
        else if (watched != 0) { Marshal.WriteInt64(context, Dr0At, (long)watched); dr7 = 0x1 | (0xDL << 16); }   // write, 4 bytes
        Marshal.WriteInt64(context, Dr7At, dr7);
        SetThreadContext(handle, context);
    }

    // mode: "hold", or the file that tells the control thread the watched address.
    public static string[] Run(int target, int seconds, int holdMs, string mode)
    {
        pid = target; lines.Clear(); threads.Clear(); main = 0; watched = 0;
        modules = new List<KeyValuePair<string, ulong[]>>();
        foreach (ProcessModule m in Process.GetProcessById(pid).Modules)
        {
            ulong b = (ulong)m.BaseAddress.ToInt64();
            modules.Add(new KeyValuePair<string, ulong[]>(m.ModuleName, new[] { b, b + (ulong)m.ModuleMemorySize }));
            if (m.ModuleName.Equals("UnityPlayer.dll", StringComparison.OrdinalIgnoreCase)) unity = b;
        }
        IntPtr raw = Marshal.AllocHGlobal(CtxSize + 16); context = (IntPtr)((raw.ToInt64() + 15) & ~15L);
        IntPtr e = Marshal.AllocHGlobal(256);
        if (!DebugActiveProcess(pid)) return new[] { "attach failed " + Marshal.GetLastWin32Error() };
        DebugSetProcessKillOnExit(false);
        var clock = Stopwatch.StartNew();
        long holds = 0, hits = 0, changes = 0, stops = 0, held = 0; bool holding = false; long holdStart = 0; ulong slot = 0;
        var before = new Dictionary<uint, int>(); var slots = new HashSet<ulong>(); var writers = new Dictionary<string, int>();
        bool ended = false;
        byte[] expected = null;
        while (!ended && clock.Elapsed.TotalSeconds < seconds)
        {
            bool got = WaitForDebugEvent(e, holding ? 1u : 200u);
            if (got)
            {
                int code = Marshal.ReadInt32(e, 0), tid = Marshal.ReadInt32(e, 8); uint status = 0x00010002;
                if (code == 3) { process = Marshal.ReadIntPtr(e, 24); threads[tid] = Marshal.ReadIntPtr(e, 32); Arm(tid, threads[tid]); var f = Marshal.ReadIntPtr(e, 16); if (f != IntPtr.Zero) CloseHandle(f); }
                else if (code == 2) { threads[tid] = Marshal.ReadIntPtr(e, 16); Arm(tid, threads[tid]); }
                else if (code == 4) threads.Remove(tid);
                else if (code == 6) { var f = Marshal.ReadIntPtr(e, 16); if (f != IntPtr.Zero) CloseHandle(f); }
                else if (code == 5) { Log("the server ended"); ended = true; }
                else if (code == 1)
                {
                    uint ex = unchecked((uint)Marshal.ReadInt32(e, 16));
                    IntPtr h;
                    if (ex == 0x80000003) { }   // the attach break
                    else if (ex == 0x80000004 && threads.TryGetValue(tid, out h) && Get(h))
                    {
                        ulong rip = Reg(RipAt), rbp = Reg(RbpAt); stops++;
                        if (rip == unity + BeforeStore || rip == unity + AfterStore)
                        {
                            if (main == 0) { main = tid; Log("main thread " + tid); foreach (var t in threads) Arm(t.Key, t.Value); Get(h); }
                            slot = rbp - 0x59; slots.Add(slot);
                            if (rip == unity + BeforeStore) { var old = Read(slot + 4, 4); if (old != null) { uint v = BitConverter.ToUInt32(old, 0); int c; before.TryGetValue(v, out c); before[v] = c + 1; } }
                            else
                            {
                                expected = Read(slot, 8);
                                if (watched != slot + 4) { watched = slot + 4; if (mode != "hold") File.WriteAllText(mode, watched.ToString("X")); foreach (var t in threads) if (t.Key != main) Arm(t.Key, t.Value); Get(h); }
                                { SuspendThread(h); holding = true; holdStart = clock.ElapsedMilliseconds; holds++; }
                            }
                            // Resume flag: run the instruction instead of stopping on it again.
                            Marshal.WriteInt32(context, FlagsAt, unchecked((int)DebugAndControl));
                            Marshal.WriteInt32(context, EFlagsAt, Marshal.ReadInt32(context, EFlagsAt) | 0x10000);
                            Marshal.WriteInt64(context, Dr6At, 0);
                            SetThreadContext(h, context);
                        }
                        else if ((Reg(Dr6At) & 1) != 0 && tid != main)
                        {
                            hits++;
                            var now = Read(watched, 4);
                            var sb = new StringBuilder(); var stack = Read(Reg(RspAt), 1600); int n = 0;
                            if (stack != null) for (int i = 0; i + 8 <= stack.Length && n < 24; i += 8) { var w = Where(BitConverter.ToUInt64(stack, i)); if (w != null) { sb.Append("; ").Append(w); n++; } }
                            string who = Where(rip) ?? rip.ToString("X"); int k; writers.TryGetValue(who, out k); writers[who] = k + 1;
                            if (hits <= 20) Log("HIT thread " + tid + " wrote " + (now == null ? "?" : BitConverter.ToUInt32(now, 0).ToString("X8")) + " just before " + who + (holding ? " during a hold" : "") + sb);
                            Marshal.WriteInt32(context, FlagsAt, unchecked((int)DebugAndControl)); Marshal.WriteInt64(context, Dr6At, 0); SetThreadContext(h, context);
                        }
                        else status = 0x80010001;
                    }
                    else status = 0x80010001;   // the game's own exceptions stay the game's
                }
                ContinueDebugEvent(Marshal.ReadInt32(e, 4), tid, status);
            }
            else if (Marshal.GetLastWin32Error() != 121) { Log("wait failed " + Marshal.GetLastWin32Error()); break; }
            if (holding && clock.ElapsedMilliseconds - holdStart >= holdMs)
            {
                held += clock.ElapsedMilliseconds - holdStart;
                var now = Read(slot, 8);
                if (now != null && expected != null && BitConverter.ToUInt64(now, 0) != BitConverter.ToUInt64(expected, 0))
                {
                    changes++;
                    if (changes <= 20) Log("CHANGED while held: " + BitConverter.ToUInt64(expected, 0).ToString("X16") + " -> " + BitConverter.ToUInt64(now, 0).ToString("X16"));
                    IntPtr done; WriteProcessMemory(process, (IntPtr)(long)slot, expected, (IntPtr)8, out done);
                }
                holding = false; ResumeThread(threads[main]);
            }
        }
        if (!ended)
        {
            if (holding) ResumeThread(threads[main]);
            // Watches off everywhere before letting go, with the process stopped.
            foreach (var t in threads) { SuspendThread(t.Value); Marshal.WriteInt32(context, FlagsAt, 0x00100010); for (int i = 0; i < 4; i++) Marshal.WriteInt64(context, Dr0At + 8 * i, 0); Marshal.WriteInt64(context, Dr6At, 0); Marshal.WriteInt64(context, Dr7At, 0); SetThreadContext(t.Value, context); ResumeThread(t.Value); }
            while (WaitForDebugEvent(e, 100)) ContinueDebugEvent(Marshal.ReadInt32(e, 4), Marshal.ReadInt32(e, 8), Marshal.ReadInt32(e, 0) == 1 && unchecked((uint)Marshal.ReadInt32(e, 16)) != 0x80000004 ? 0x80010001 : 0x00010002);
            DebugActiveProcessStop(pid);
        }
        var top = new List<string>(); foreach (var b in before) top.Add(b.Key.ToString("X8") + " x" + b.Value);
        top.Sort((a, b) => int.Parse(b.Substring(b.IndexOf('x') + 1)).CompareTo(int.Parse(a.Substring(a.IndexOf('x') + 1))));
        var ws = new List<string>(); foreach (var w in writers) ws.Add(w.Key + " x" + w.Value);
        Log("stops=" + stops + " holds=" + holds + " heldMs=" + held + " threads=" + threads.Count + " slots=" + slots.Count + " hits=" + hits + " changed=" + changes);
        Log("bytes there before the store: " + string.Join(", ", top.GetRange(0, Math.Min(8, top.Count))));
        Log("writers: " + (ws.Count == 0 ? "none" : string.Join(", ", ws)));
        return lines.ToArray();
    }
}
