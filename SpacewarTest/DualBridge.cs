using System;
using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Threading;

// Alternative to ReplayPeer for the two-client test only.
internal class ReplayPeer
{
    internal static void Run(bool server,IntPtr net,ulong peer,Action pump,int parent)
    {
        int port=int.Parse(Environment.GetEnvironmentVariable("NOAH_PORT"))+(server?1:0);
        using(var owner=Process.GetProcessById(parent))
        using(var udp=new UdpClient(new IPEndPoint(IPAddress.Loopback,port+2))){
            udp.Client.ReceiveBufferSize=1048576;
            udp.Connect(IPAddress.Loopback,port);
            byte[] buffer=new byte[294];
            var time=Stopwatch.StartNew();
            long next=0,sent=0,read=0,failed=0;
            while(!owner.HasExited){
                pump();
                for(int i=0;i<256 && udp.Available>0;i++){
                    IPEndPoint source=null;
                    byte[] b=udp.Receive(ref source);
                    if(b.Length<18 || b.Length>294 || b[17]>6)continue;
                    if(SteamLobbyApi.SteamAPI_ISteamNetworking_SendP2PPacket(net,peer,b,(uint)b.Length,(b[17]==1 || (b[17]==6 && server))?2:0,server?174:175))sent++;
                    else failed++;
                }
                uint size; ulong from;
                for(int i=0;i<256 && SteamLobbyApi.SteamAPI_ISteamNetworking_ReadP2PPacket(net,buffer,294,out size,out from,server?175:174);i++){
                    if(from!=peer || size<18 || size>294)continue;
                    udp.Send(buffer,(int)size);
                    read++;
                }
                if(time.ElapsedMilliseconds>=next){
                    Console.WriteLine("Dual bridge {0} sent={1} received={2} rejected={3}",server?"guest":"host",sent,read,failed);
                    next=time.ElapsedMilliseconds+5000;
                }
                Thread.Sleep(2);
            }
        }
    }
}


