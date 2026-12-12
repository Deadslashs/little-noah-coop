using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

internal static class SpacewarProbe
{
    const string Dll = "steam_api64";
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_Init();
    [DllImport(Dll)] static extern void SteamAPI_Shutdown();
    [DllImport(Dll)] static extern void SteamAPI_RunCallbacks();
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamUser_v020();
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamNetworking_v006();
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamMatchmaking_v009();
    [DllImport(Dll)] static extern ulong SteamAPI_ISteamUser_GetSteamID(IntPtr user);
    [DllImport(Dll)] static extern uint SteamAPI_ISteamUtils_GetAppID(IntPtr utils);
    static StreamWriter log;
    static void Report(string s) { string line = DateTime.UtcNow.ToString("O")+" "+s; Console.WriteLine(line); log.WriteLine(line); }
    static volatile bool stop;
    static int Main(string[] a)
    {
        if(a.Length!=3 || (a[0]!="host" && a[0]!="guest")) {Console.WriteLine("Usage: Probe host|guest logfile lobby-file"); return 2;}
        bool host=a[0]=="host";
        Directory.SetCurrentDirectory(AppDomain.CurrentDomain.BaseDirectory);
        using(log=new StreamWriter(a[1],true)) {
            log.AutoFlush=true;
            Console.CancelKeyPress+=(s,e)=>{e.Cancel=true;stop=true;};
            bool started=false;
            ulong lobby=0;
            IntPtr mm=IntPtr.Zero;
            try {
                Report("Starting "+a[0]+" Spacewar probe.");
                if(!(started=SteamAPI_Init())) throw new Exception("Start Steam and sign in, then run the probe again.");
                var u=SteamLobbyApi.SteamAPI_SteamUtils_v009(); var net=SteamAPI_SteamNetworking_v006();
                mm=SteamAPI_SteamMatchmaking_v009();
                if(u==IntPtr.Zero || net==IntPtr.Zero || mm==IntPtr.Zero || SteamAPI_ISteamUtils_GetAppID(u)!=480) throw new Exception("Spacewar AppID 480 and the Steam interfaces are required.");
                ulong me=SteamAPI_ISteamUser_GetSteamID(SteamAPI_SteamUser_v020());
                ulong requested=host ? 0 : ulong.Parse(File.ReadAllText(a[2]).Trim(),CultureInfo.InvariantCulture);
                ulong call=host ? SteamLobbyApi.SteamAPI_ISteamMatchmaking_CreateLobby(mm,1,2) : SteamLobbyApi.SteamAPI_ISteamMatchmaking_JoinLobby(mm,requested);
                bool failed=false;
                var timer=Stopwatch.StartNew();
                while(call!=0 && !SteamLobbyApi.SteamAPI_ISteamUtils_IsAPICallCompleted(u,call,out failed)){
                    SteamAPI_RunCallbacks(); if(stop || timer.ElapsedMilliseconds>30000)throw new Exception("Lobby request timed out or was cancelled."); Thread.Sleep(20);
                }
                byte[] result=new byte[host?16:24];
                if(call==0 || failed || !SteamLobbyApi.SteamAPI_ISteamUtils_GetAPICallResult(u,call,result,result.Length,host?513:504,out failed) || failed)throw new Exception("Steam lobby call failed.");
                uint status=BitConverter.ToUInt32(result,host?0:16);
                if(status!=1)throw new Exception("Steam lobby status "+status+". Check that the accounts are friends and the host is running.");
                lobby=BitConverter.ToUInt64(result,host?8:0);
                Report("AppID 480; "+(host?"created":"joined")+" lobby "+lobby+". Ctrl+C ends test.");
                if(host)File.WriteAllText(a[2],lobby.ToString(CultureInfo.InvariantCulture));
                long next=0, nextReport=0; ulong lastPeer=0; uint seq=0, poses=0; bool ack=false;
                byte[] hello={78,67,3,1},reply={78,67,3,2},control=new byte[4],pose=new byte[132];
                while(!stop){
                    SteamAPI_RunCallbacks();
                    ulong peer=0;
                    for(int i=0;i<SteamLobbyApi.SteamAPI_ISteamMatchmaking_GetNumLobbyMembers(mm,lobby);i++){
                        ulong id=SteamLobbyApi.SteamAPI_ISteamMatchmaking_GetLobbyMemberByIndex(mm,lobby,i); if(id!=0 && id!=me){peer=id;break;}
                    }
                    if(peer!=lastPeer){ Report(peer==0?"Peer left.":"Distinct Steam peer joined."); lastPeer=peer;ack=false;poses=0;next=0; }
                    if(peer!=0){
                        SteamLobbyApi.SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(net,peer);
                        long now=timer.ElapsedMilliseconds;
                        if(now>=next){
                            if(!ack)SteamLobbyApi.SteamAPI_ISteamNetworking_SendP2PPacket(net,peer,hello,4,2,73);
                            byte[] packet=new byte[132]; BitConverter.GetBytes(lobby).CopyTo(packet,0); BitConverter.GetBytes(++seq).CopyTo(packet,8);
                            BitConverter.GetBytes((float)Math.Sin(now/1000.0)).CopyTo(packet,16);
                            SteamLobbyApi.SteamAPI_ISteamNetworking_SendP2PPacket(net,peer,packet,132,0,74); next=now+(ack?33:250);
                        }
                        uint n; ulong sender;
                        while(SteamLobbyApi.SteamAPI_ISteamNetworking_ReadP2PPacket(net,control,4,out n,out sender,73)){
                            if(sender!=peer || n!=4 || control[0]!=78 || control[1]!=67 || control[2]!=3)continue;
                            if(control[3]==1)SteamLobbyApi.SteamAPI_ISteamNetworking_SendP2PPacket(net,peer,reply,4,2,73);
                            if(control[3]==2 && !ack){ack=true;Report("PASS: two-account Steam handshake round trip.");}
                        }
                        while(SteamLobbyApi.SteamAPI_ISteamNetworking_ReadP2PPacket(net,pose,132,out n,out sender,74))
                            if(n==132 && sender==peer && BitConverter.ToUInt64(pose,0)==lobby)poses++;
                        if(now>=nextReport){Report("Received "+poses+" simulated movement packets; handshake "+(ack?"confirmed":"pending"));nextReport=now+5000;}
                    }
                    Thread.Sleep(10);
                }
                return 0;
            } catch(Exception ex){Report("ERROR: "+ex.Message);return 1;}
            finally{if(lobby!=0){SteamLobbyApi.SteamAPI_ISteamMatchmaking_LeaveLobby(mm,lobby);if(host && File.Exists(a[2]) && File.ReadAllText(a[2]).Trim()==lobby.ToString())File.Delete(a[2]);}if(started)SteamAPI_Shutdown();}
        }
    }
}    internal static class SteamLobbyApi
    {
        const string Dll = "steam_api64";
        [DllImport(Dll)] internal static extern IntPtr SteamAPI_SteamUtils_v009();
        [DllImport(Dll)] internal static extern ulong SteamAPI_ISteamMatchmaking_CreateLobby(IntPtr mm, int type, int max);
        [DllImport(Dll)] internal static extern ulong SteamAPI_ISteamMatchmaking_JoinLobby(IntPtr mm, ulong id);
        [DllImport(Dll)] internal static extern void SteamAPI_ISteamMatchmaking_LeaveLobby(IntPtr mm, ulong id);
        [DllImport(Dll)] internal static extern int SteamAPI_ISteamMatchmaking_GetNumLobbyMembers(IntPtr mm, ulong id);
        [DllImport(Dll)] internal static extern ulong SteamAPI_ISteamMatchmaking_GetLobbyMemberByIndex(IntPtr mm, ulong id, int index);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamUtils_IsAPICallCompleted(IntPtr utils, ulong call, [MarshalAs(UnmanagedType.I1)] out bool failed);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamUtils_GetAPICallResult(IntPtr utils, ulong call, [Out] byte[] result, int size, int callback, [MarshalAs(UnmanagedType.I1)] out bool failed);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamNetworking_SendP2PPacket(IntPtr net, ulong peer, byte[] data, uint size, int mode, int channel);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamNetworking_ReadP2PPacket(IntPtr net, [Out] byte[] data, uint max, out uint size, out ulong sender, int channel);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(IntPtr net, ulong peer);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamNetworking_CloseP2PChannelWithUser(IntPtr net, ulong peer, int channel);
    }
