using System;
using System.Collections.Generic;
using System.Net;
using System.Net.Sockets;
using UnityEngine;

namespace NoahCoop
{
    // The Spacewar client runs out of process so the game retains its own Steam AppID.
    internal static class TestPeer
    {
        static UdpClient socket;
        static readonly Queue<byte[]> poses = new(), effects = new();
        internal static bool Active => socket != null;
        internal static ulong Id { get; private set; }
        internal static void Toggle()
        {
            if (Active)
            {
                socket.Dispose(); socket = null;
                poses.Clear(); effects.Clear();
                OnlinePlayers.Reset();
                SteamLobby.Report("Server P2 test stopped.");
                return;
            }
            if (!SteamLobby.CanTest || SecondPlayer.Active)
            { SteamLobby.Report("Leave the lobby and remove any local P2 before testing."); return; }
            try
            {
                var udp = new UdpClient(new IPEndPoint(IPAddress.Loopback, 0));
                try { udp.Connect(IPAddress.Loopback, 35480); }
                catch { udp.Dispose(); throw; }
                socket = udp;
                Id = BitConverter.ToUInt64(Guid.NewGuid().ToByteArray(),0) | 1UL;
                SteamLobby.Report("Connecting P2 companion…");
            }
            catch (SocketException e) { SteamLobby.Report("Test connection failed: " + e.Message); }
        }
        internal static void Send(byte[] data)
        {
            try { socket.Send(data,data.Length); }
            catch (SocketException) { } // Helper can start after the game.
        }
        internal static void Poll()
        {
            try
            {
                for (int i=0; i<96 && socket.Available>0; i++)
                {
                    IPEndPoint endpoint=null;
                    var data=socket.Receive(ref endpoint);
                    if ((data.Length!=132 && data.Length!=62) || BitConverter.ToUInt64(data,0)!=Id) continue;
                    var queue=data.Length==132 ? poses : effects;
                    if(queue.Count>=64)queue.Dequeue();
                    queue.Enqueue(data);
                }
            }
            catch(SocketException) { }
        }
        internal static bool Read(byte[] buffer, out uint size, out ulong sender)
        {
            var queue=buffer.Length==132 ? poses : effects;
            size=0; sender=0;
            if(queue.Count==0)return false;
            var data=queue.Dequeue(); data.CopyTo(buffer,0);
            size=(uint)data.Length; sender=Id; return true;
        }
    }
}
