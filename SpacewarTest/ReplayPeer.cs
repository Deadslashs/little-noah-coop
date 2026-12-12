using System;

using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Threading;

internal class ReplayPeer
{
    const int Pose=132, Effect=62;
    internal static void Run(bool server,IntPtr net,ulong peer,Action pump,int parent)
    {

        using(var owner=Process.GetProcessById(parent))
        using(var udp=server?null:new UdpClient(new IPEndPoint(IPAddress.Loopback,35480))){

            IPEndPoint game=null;
            var buffer=new byte[Pose];
            Action<byte[]> send=b=>SteamLobbyApi.SteamAPI_ISteamNetworking_SendP2PPacket(net,peer,b,(uint)b.Length,b.Length==Effect?2:0,74);
            Console.WriteLine(server?"P2 companion server ready.":"Game bridge ready. Enter a playable room and press F4.");
            while(!owner.HasExited){
                pump();
                if(!server){
                    for(int i=0;i<96 && udp.Available>0;i++){
                        IPEndPoint src=null;byte[] b=udp.Receive(ref src);
                        if(b.Length!=Pose && b.Length!=Effect)continue;
                        game=src;send(b);
                    }
                }
                uint n;ulong from;
                for(int i=0;i<96 && SteamLobbyApi.SteamAPI_ISteamNetworking_ReadP2PPacket(net,buffer,Pose,out n,out from,74);i++){
                    if(from!=peer || (n!=Pose && n!=Effect))continue;
                    var b=new byte[n];Buffer.BlockCopy(buffer,0,b,0,(int)n);
                    if(server){
                        if(n!=Pose)continue;
                        // Return the current room and a point just behind the host.
                        float x=BitConverter.ToSingle(b,16);
                        float yaw=(BitConverter.ToUInt16(b,38)&8191);
                        BitConverter.GetBytes(x+(yaw<4096?-1.6f:1.6f)).CopyTo(b,16);
                        b[36]=1;
                        b[37]=2;
                        send(b);
                    }
                    else if(game!=null)udp.Send(b,b.Length,game);
                }

                Thread.Sleep(3);
            }
        }
    }
}

