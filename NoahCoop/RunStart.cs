using System;
using System.Linq;
using Game;
using HarmonyLib;

namespace NoahCoop
{
    // v0.5.1-b step 07 (S02, S10): only P1 starts a run, one command per run; P2's "ready" is advice and holds nothing up.
    //   game -> server   N S 1 10 + attachment + counter + run (4 bytes) + 1 or 0     P2 is ready or not
    //                    N S 1 11 + attachment + counter + wait (4 bytes)             P1 starts a run
    //   server -> game   N S 1 12 + the same attachment and counter + a StartCode     the answer to 11
    // Ready names the number of runs the sender knows of. A start command names the waiting period P1 gave it in: each time
    // the server begins to wait in town it takes a new number and tells it, and while it does not wait there is none (0).
    // A command given in an earlier period, during a run or while the server was held up therefore does nothing, however
    // late or often it arrives. The server decides who P1 is by the account that holds slot 1, not by what the game says.
    // The launcher's Start run button writes NoahServer.start as before (ServerStartCommand).
    internal enum StartCode : byte { None, Accepted, NotHost, NotWaiting, Running, Late }

    internal static class RunStart
    {
        // Leaving town the game's own way (running off the airship's edge) asks for EnterDungeon, as anything else that starts a run does. In the co-op world
        // that is P1's start command to the server and nothing at all for P2; this game itself stays in town.
        [HarmonyPrefix, HarmonyPatch(typeof(GameStateTarget), nameof(GameStateTarget.Reserve))]
        static bool Depart(BaseStateTarget __0)
        {
            // Step 12: a run that stands still is not left through its doors either.
            if (__0 != null && LinkHold.Holding && !GuestEntry.OwnTransfer && __0.Type is (StateTargetType.MapJump or StateTargetType.NextStage or StateTargetType.EnterDungeon)) return false;
            if (__0 == null || GuestEntry.OwnTransfer || RouteLink.Admission != JoinCode.Admitted) return true;
            var gm = ProbeBehaviour.Manager;
            // In the run's room the server's world decides when to go on (D5). A step back keeps Noah on screen: exits lie past its edge.
            if (__0.Type is StateTargetType.MapJump or StateTargetType.NextStage && PlayerLink.InServerRoom)
            {
                SteamLobby.Notice("The way on is not open yet.");
                var ctrl = gm.GetPlayerCtrl(); var me = ctrl?.Character;
                if (me?.Character != null) ctrl.Warp(me.transform.position + new UnityEngine.Vector3(me.Character.GetCharaWay() == ActionWay.Right ? -2.5f : 2.5f, 0, 0), true);
                return false;
            }
            if (__0.Type != StateTargetType.EnterDungeon) return true;
            if (gm == null || gm.WasCollected || !gm.IsGameStarted() || gm.GetStageMng() is not { } st || st.GetDungeonId().IsValid()) return true;
            if (RouteLink.Slot == 1) RouteLink.StartRun();
            else SteamLobby.Notice(RouteLink.HostAway ? "Only the host can start a run. The host is away." : "Only the host can start a run.");
            Plugin.L.LogInfo($"[route] this game's own departure stays in town; it is P{RouteLink.Slot} in the co-op world");
            return false;
        }

        internal static string Explain(StartCode code) => code switch
        {
            StartCode.Accepted => "The co-op run is starting.",
            StartCode.NotHost => "Only the host can start a run.",
            StartCode.Running => "The co-op run has already started.",
            StartCode.Late => "That start came too late. Start the run again.",
            _ => "The co-op server cannot start a run yet. Try again in a moment.",
        };
    }

    internal static partial class ServerSlots
    {
        // What every player and the launcher are told: who is in, whether P2 is ready, the number of runs and where the world is.
        static string Party => $"players={string.Join(",", slots.Where(s => s.Connected).Select(s => s.Number))}\nready={(slots[1].Ready ? "2" : "")}\nrun={ServerMode.Runs}\nwait={ServerMode.Wait}\nfailed={ServerMode.FailedStarts}\n{LinkLines}\nworld={(run ? "run" : "town")}\nlobby={ServerAccess.Lobby()}\nwaits={ServerMode.Waits}\nfault={ServerMode.SaveFault}\n{PauseLines}";
        internal static string Published { get; private set; } = "";
        // For the launcher: a player who waits or whose link is lost is not gone (step 14 correction).
        static void Publish() => Published = $"players={Numbers(s => s.Connected)}{Environment.NewLine}host={Here(slots[0], "in")}{Environment.NewLine}guest={Here(slots[1], slots[1].Ready ? "ready" : "not ready")}{Environment.NewLine}";
        static string Here(Slot s, string part) => s.Connected ? part : s.LostAt > 0 ? "lost" : s.Waiting ? "waiting" : "absent";
        internal static void TellAll()
        {
            Publish();
            foreach (var s in slots) if ((s.Connected || s.Waiting) && s.From != 0) Tell(s.From, BitConverter.GetBytes(s.Attachment), 0, s.Connected ? JoinCode.Admitted : JoinCode.Reserved, s.Connected ? s.Number : 0, s.Number);
        }

        // The slot this very connection holds, or null.
        static Slot Holder(ulong from, byte[] packet)
        {
            ulong attachment = BitConverter.ToUInt64(packet, 4);
            if (ServerAccess.Current(from, attachment, out _, out _) == JoinCode.None || !ServerAccess.Counts(attachment)) return null;
            return slots.FirstOrDefault(s => s.Connected && s.Attachment == attachment);
        }

        internal static void SetReady(ulong from, byte[] packet)
        {
            var s = Holder(from, packet);
            bool ready = packet[24] == 1;
            if (s == null || s.Number != 2 || run || BitConverter.ToInt32(packet, 20) != ServerMode.Runs || s.Ready == ready) return;
            s.Ready = ready;
            ServerMode.Log($"Slots: P2 is {(ready ? "ready" : "not ready")}. P1 starts the run either way");
            TellAll();
        }

        internal static void Start(ulong from, byte[] packet)
        {
            var s = Holder(from, packet);
            var code = s == null || s.Number != 1 ? StartCode.NotHost
                : run ? StartCode.Running
                : ServerMode.Wait == 0 ? StartCode.NotWaiting
                : BitConverter.ToInt32(packet, 20) != ServerMode.Wait ? StartCode.Late
                : ServerMode.StartFromGame() ? StartCode.Accepted : StartCode.NotWaiting;
            ServerMode.Log($"Start command from {(s == null ? "a game without a slot" : Name(s) + "'s game")}: {code}{(code == StartCode.NotWaiting ? $" ({ServerMode.StatusStep})" : "")}");
            var reply = new byte[24];
            Array.Copy(packet, reply, 20); reply[3] = 12; reply[20] = (byte)code;
            ServerSteam.Send(from, reply);
        }
    }

    internal static partial class ServerMode
    {
        internal static int Runs => runsStarted;
        // The number of the present waiting period in town; 0 while the server does not take a start command.
        internal static int Wait { get; private set; }
        static int waits;
        static void FollowWaiting()
        {
            if (AcceptingStart == (Wait != 0)) return;
            Wait = AcceptingStart ? ++waits : 0;
            ServerSlots.TellAll();
        }
        static bool gameStart;
        // P1's game asks while the server waits in town: taken by the next EnterDungeon, never kept for later.
        internal static bool StartFromGame() => gameStart = Ready && AcceptingStart && !Stopping;
    }
}