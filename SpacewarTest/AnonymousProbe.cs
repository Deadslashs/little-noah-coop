using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

internal static class AnonymousProbe
{
    const string Dll = "steam_api64";
    const int Channel = 73;
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamInternal_GameServer_Init(uint ip, ushort steamPort, ushort gamePort, ushort queryPort, int mode, string version);
    [DllImport(Dll)] static extern void SteamGameServer_RunCallbacks();
    [DllImport(Dll)] static extern void SteamGameServer_Shutdown();
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamGameServer_v013();
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamGameServerNetworking_v006();
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamGameServerUtils_v009();
    [DllImport(Dll)] static extern void SteamAPI_ISteamGameServer_SetProduct(IntPtr server, string product);
    [DllImport(Dll)] static extern void SteamAPI_ISteamGameServer_SetGameDescription(IntPtr server, string description);
    [DllImport(Dll)] static extern void SteamAPI_ISteamGameServer_SetModDir(IntPtr server, string mod);
    [DllImport(Dll)] static extern void SteamAPI_ISteamGameServer_LogOnAnonymous(IntPtr server);
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamGameServer_BLoggedOn(IntPtr server);
    [DllImport(Dll)] static extern ulong SteamAPI_ISteamGameServer_GetSteamID(IntPtr server);
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_Init();
    [DllImport(Dll)] static extern void SteamAPI_RunCallbacks();
    [DllImport(Dll)] static extern void SteamAPI_Shutdown();
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamUser_v020();
    [DllImport(Dll)] static extern ulong SteamAPI_ISteamUser_GetSteamID(IntPtr user);
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamNetworking_v006();
    [DllImport(Dll)] static extern uint SteamAPI_ISteamUtils_GetAppID(IntPtr utils);

    static void WriteId(string path, ulong id)
    {
        File.WriteAllText(path+".tmp",id.ToString());
        File.Move(path+".tmp",path);
    }
    static void Check(bool ok, string message) { if(!ok) throw new InvalidOperationException(message); }
    static void Report(string text) { Console.WriteLine(DateTime.UtcNow.ToString("O")+" "+text); Console.Out.Flush(); }

    static int Main(string[] args)
    {
        if((args.Length!=2 && args.Length!=3) || (args[0]!="server" && args[0]!="client")) return 2;
        bool server=args[0]=="server", initialized=false;
        Action pump = server ? (Action)SteamGameServer_RunCallbacks : SteamAPI_RunCallbacks;
        string dir=Path.GetFullPath(args[1]);
        Directory.SetCurrentDirectory(AppDomain.CurrentDomain.BaseDirectory);
        try
        {
            Report(server ? "Starting anonymous Spacewar server." : "Starting signed-in Spacewar client.");
            ushort gamePort=Environment.GetEnvironmentVariable("NOAH_BRIDGE")=="1" ? (ushort)(int.Parse(Environment.GetEnvironmentVariable("NOAH_PORT"))+4) : (ushort)27025;
            initialized=server ? SteamInternal_GameServer_Init(0,0,gamePort,(ushort)(gamePort+1),2,"1.0.0.0") : SteamAPI_Init();
            Check(initialized,"Steam initialization failed. Check Steam availability and server ports "+gamePort+"/"+(gamePort+1)+".");
            var utils=server ? SteamAPI_SteamGameServerUtils_v009() : SteamLobbyApi.SteamAPI_SteamUtils_v009();
            Check(utils!=IntPtr.Zero && SteamAPI_ISteamUtils_GetAppID(utils)==480,"Expected Spacewar AppID 480.");
            ulong self;
            if(server)
            {
                var gs=SteamAPI_SteamGameServer_v013();
                Check(gs!=IntPtr.Zero,"Missing Steam game-server interface.");
                SteamAPI_ISteamGameServer_SetProduct(gs,"480");
                SteamAPI_ISteamGameServer_SetModDir(gs,"spacewar");
                SteamAPI_ISteamGameServer_SetGameDescription(gs,"Spacewar networking test");
                SteamAPI_ISteamGameServer_LogOnAnonymous(gs);
                var login=Stopwatch.StartNew();
                while(!SteamAPI_ISteamGameServer_BLoggedOn(gs)){
                    pump(); Check(login.ElapsedMilliseconds<90000,"Steam anonymous login timed out."); Thread.Sleep(25);
                }
                self=SteamAPI_ISteamGameServer_GetSteamID(gs);
                Check(((self>>52)&15)==4,"Steam did not assign an anonymous server identity.");
            }
            else {
                var user=SteamAPI_SteamUser_v020();
                Check(user!=IntPtr.Zero,"Steam user unavailable.");
                self=SteamAPI_ISteamUser_GetSteamID(user);
                Check(((self>>52)&15)==1,"A signed-in individual Steam account is required.");
            }
            WriteId(Path.Combine(dir,args[0]+".id"),self);
            Report(server ? "Steam anonymous login confirmed, AppID 480." : "Signed-in Steam client confirmed, AppID 480.");
            string peerPath=Path.Combine(dir,server?"client.id":"server.id");
            var timer=Stopwatch.StartNew();
            while(!File.Exists(peerPath)){
                pump(); Check(timer.ElapsedMilliseconds<120000,"Timed out waiting for the other process.");Thread.Sleep(30);
            }
            ulong peer=ulong.Parse(File.ReadAllText(peerPath));
            Check(peer!=0 && peer!=self,"Invalid peer identity.");
            var net=server ? SteamAPI_SteamGameServerNetworking_v006() : SteamAPI_SteamNetworking_v006();
            Check(net!=IntPtr.Zero,"Missing Steam packet interface.");
            SteamLobbyApi.SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(net,peer);
            byte[] challenge=Guid.NewGuid().ToByteArray(), packet=new byte[17], buffer=new byte[17];
            Array.Copy(challenge,0,packet,1,16);packet[0]=1;
            bool passed=false; long next=0,finish=0;timer.Restart();
            while(!passed || timer.ElapsedMilliseconds<finish)
            {
                pump(); long now=timer.ElapsedMilliseconds;
                Check(now<45000,"Timed out waiting for authenticated peer packet round trip.");
                if(now>=next){
                    SteamLobbyApi.SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(net,peer);
                    if(!passed) Check(SteamLobbyApi.SteamAPI_ISteamNetworking_SendP2PPacket(net,peer,packet,17,2,Channel),"Steam rejected send.");
                    next=now+600;
                }
                uint length;ulong from;
                while(SteamLobbyApi.SteamAPI_ISteamNetworking_ReadP2PPacket(net,buffer,17,out length,out from,Channel)){
                    if(length!=17 || from!=peer)continue;
                    if(buffer[0]==1){buffer[0]=2;SteamLobbyApi.SteamAPI_ISteamNetworking_SendP2PPacket(net,peer,buffer,17,2,Channel);}
                    else if(buffer[0]==2 && !passed){
                        bool matches=true;for(int i=0;i<16;i++)matches &= buffer[i+1]==challenge[i];
                        if(matches){passed=true;finish=now+2000;Report("PASS: received my random challenge echoed by the other Steam identity on channel 73.");}
                    }
                }
                Thread.Sleep(10);
            }
            if(args.Length==3) ReplayPeer.Run(server,net,peer,pump,int.Parse(args[2]));
            return 0;
        }
        catch(Exception ex){Report("ERROR: "+ex.Message);return 1;}
        finally{if(initialized){if(server)SteamGameServer_Shutdown();else SteamAPI_Shutdown();}}
    }
}

