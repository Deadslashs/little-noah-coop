// Lists the Windows audio sessions (what the volume mixer shows) on every active playback and
// recording device, with the process that owns each. Used by Test-HeadlessServer.ps1 to check
// that the server process never opens one. Loaded with Add-Type; testing only.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class AudioSessions
{
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumerator { }

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator
    {
        int EnumAudioEndpoints(int dataFlow, int stateMask, out IMMDeviceCollection devices);
    }

    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceCollection
    {
        int GetCount(out uint count);
        int Item(uint index, out IMMDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice
    {
        int Activate(ref Guid iid, int clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object iface);
    }

    [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioSessionManager2
    {
        int GetAudioSessionControl(IntPtr sessionGuid, int flags, out IntPtr control);
        int GetSimpleAudioVolume(IntPtr sessionGuid, int flags, out IntPtr volume);
        int GetSessionEnumerator(out IAudioSessionEnumerator sessions);
    }

    [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioSessionEnumerator
    {
        int GetCount(out int count);
        int GetSession(int index, out IAudioSessionControl2 session);
    }

    [ComImport, Guid("bfb7ff88-7239-4fc9-8fa2-07c950be9c6d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioSessionControl2
    {
        int GetState(out int state);
        int GetDisplayName(out IntPtr name);
        int SetDisplayName(string name, IntPtr context);
        int GetIconPath(out IntPtr path);
        int SetIconPath(string path, IntPtr context);
        int GetGroupingParam(out Guid param);
        int SetGroupingParam(ref Guid param, IntPtr context);
        int RegisterAudioSessionNotification(IntPtr client);
        int UnregisterAudioSessionNotification(IntPtr client);
        int GetSessionIdentifier(out IntPtr id);
        int GetSessionInstanceIdentifier(out IntPtr id);
        int GetProcessId(out uint pid);
    }

    // "<flow> pid=<process id> state=<0 inactive, 1 active, 2 expired>" for each session.
    public static List<string> List()
    {
        var found = new List<string>();
        var devices = (IMMDeviceEnumerator)new MMDeviceEnumerator();
        for (int flow = 0; flow < 2; flow++)   // 0 = playback, 1 = recording
        {
            IMMDeviceCollection list;
            if (devices.EnumAudioEndpoints(flow, 1, out list) != 0) continue;   // 1 = active devices
            uint count; list.GetCount(out count);
            for (uint i = 0; i < count; i++)
            {
                IMMDevice device; list.Item(i, out device);
                var iid = typeof(IAudioSessionManager2).GUID;
                object o;
                if (device.Activate(ref iid, 23, IntPtr.Zero, out o) != 0) continue;   // CLSCTX_ALL
                IAudioSessionEnumerator sessions;
                ((IAudioSessionManager2)o).GetSessionEnumerator(out sessions);
                int n; sessions.GetCount(out n);
                for (int s = 0; s < n; s++)
                {
                    IAudioSessionControl2 session; sessions.GetSession(s, out session);
                    uint pid; session.GetProcessId(out pid);
                    int state; session.GetState(out state);
                    found.Add((flow == 0 ? "playback" : "recording") + " pid=" + pid + " state=" + state);
                }
            }
        }
        return found;
    }
}
