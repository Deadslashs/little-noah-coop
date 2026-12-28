using System;
using System.Collections.Generic;
using System.Text;
using BepInEx;
using BepInEx.Logging;
using BepInEx.Unity.IL2CPP;
using HarmonyLib;
using UnityEngine;
using UnityEngine.InputSystem;

[assembly: System.Reflection.AssemblyFileVersion(NoahCoop.Plugin.Version)]

namespace NoahCoop
{
    // v0.0 "probe": no gameplay changes. It only logs what we need to know before
    // building online co-op: how the player is created, which controller slots the
    // game asks for, and whether Steam (our network transport) is usable from a plugin.
    [BepInPlugin(Guid, Name, Version)]
    public class Plugin : BasePlugin
    {
        public const string Guid = "noahcoop";
        public const string Name = "NoahCoop";
        public const string Version = "0.5.2";

        internal static ManualLogSource L;

        public override void Load()
        {
            L = Log;
            SecondPlayer.Init(Config);
            GuestEntry.Init(Config);
            GoldShare.Init(Config);
            var h = new Harmony(Guid);
            try { ServerMode.Init(h); }
            catch (Exception ex)
            {
                L.LogError("[server] Server mode failed to start: " + ex);
                // A server that cannot start must never go on as a player's game, even for the frames before
                // Unity quits: its saves would not be redirected. Release the lock, then end the process now.
                var a = Environment.GetCommandLineArgs();
                if (Array.IndexOf(a, "-noah-server") >= 0 || Array.IndexOf(a, "-noah-sessions") >= 0)
                {
                    ServerMode.ReleaseHostLock();
                    Environment.Exit(3);
                }
                UnityEngine.Application.Quit();
            }
            try { h.PatchAll(typeof(Playthroughs)); }
            catch (Exception ex) { L.LogWarning("[playthrough] Playthrough IDs unavailable: " + ex.Message); }
            h.PatchAll(typeof(Probes));
            h.PatchAll(typeof(ChestSync));
            h.PatchAll(typeof(WorldSync));
        h.PatchAll(typeof(RunStart));
        h.PatchAll(typeof(PlayerLink));
        h.PatchAll(typeof(ServerEncounters));
            h.PatchAll(typeof(ServerEnemies));
            h.PatchAll(typeof(EnemyPuppet));
            h.PatchAll(typeof(RemoteSummons));
            h.PatchAll(typeof(SecondPlayer));
            PhaseProbe.Init();
            try { h.PatchAll(typeof(GoldShare)); } catch (System.Exception e) { L.LogWarning("[gold] patch failed: " + e.Message); }
            try { h.PatchAll(typeof(PhaseProbe)); }
            catch (Exception ex) { L.LogWarning("[phase] Transition request logging unavailable: " + ex.Message); }
            try { h.PatchAll(typeof(HitOwnership)); }
            catch (Exception ex) { L.LogWarning("[party] Hit ownership unavailable: " + ex); }
            try { h.PatchAll(typeof(DamageRelay)); }
            catch (Exception ex) { L.LogWarning("[party] Damage relay unavailable: " + ex); }
            try { h.PatchAll(typeof(DamageCheck)); }
            catch (Exception ex) { L.LogWarning("[companion] Damage observation unavailable: " + ex.Message); }
            try { h.PatchAll(typeof(RemoteEffects)); }
            catch (Exception ex) { L.LogWarning("[online] Visual effect capture unavailable: " + ex.Message); }
            if (!ServerMode.Active) UnityEngine.Application.quitting += (Action)RouteLink.Quit;
            AddComponent<ProbeBehaviour>();
            Watchdog.Start(BepInEx.Paths.BepInExRootPath);
            L.LogInfo($"{Name} {Version} loaded. In a run: F9 = spawn P2 (as Ally), Shift+F9 = spawn P2 (as Player type), " +
                      "F10 = remove P2, F11 = bring P2 to P1, F8 = debug dump. P2 test controls: IJKL move, U jump, O attack, H dash, Y/P skills.");
        }
    }

    internal static class Probes
    {
        static readonly HashSet<int> seenControllerIndex = new();

        [HarmonyPostfix, HarmonyPatch(typeof(Game.GameManager), nameof(Game.GameManager.InitGame))]
        static void InitGame() => Plugin.L.LogInfo("[probe] GameManager.InitGame");

        [HarmonyPostfix, HarmonyPatch(typeof(Game.GameManager), nameof(Game.GameManager.StartGame))]
        static void StartGame() => Plugin.L.LogInfo("[probe] GameManager.StartGame");

        [HarmonyPostfix, HarmonyPatch(typeof(Game.GameManager), nameof(Game.GameManager.CreatePlayer))]
        static void CreatePlayer(Game.GameManager __instance)
        {
            Plugin.L.LogInfo("[probe] GameManager.CreatePlayer finished");
            ProbeBehaviour.Manager = __instance;
            Dump.Player(__instance);
            Dump.Steam();
        }

        [HarmonyPostfix, HarmonyPatch(typeof(Game.Core.InputSystem), nameof(Game.Core.InputSystem.GetController))]
        static void GetController(int playerIndex, Game.Core.IGameController __result)
        {
            if (seenControllerIndex.Add(playerIndex))
                Plugin.L.LogInfo($"[probe] InputSystem.GetController({playerIndex}) -> {(__result == null ? "null" : new Il2CppSystem.Object(__result.Pointer).GetIl2CppType().FullName)}");
        }
    }

    public class ProbeBehaviour : MonoBehaviour
    {
        internal static Game.GameManager Manager;

        public ProbeBehaviour(IntPtr ptr) : base(ptr) { }

        

        void FixedUpdate() { if (!ServerMode.Active) ExitHold.Keep(); }

        void LateUpdate()
        {
            if (!ServerMode.Active) ExitHold.Keep();
            if (!ServerMode.Active) { Watchdog.At("Enemies"); EnemyPuppet.Render(); Watchdog.Beat(); }
            if (!ServerMode.Active && PlayerLink.Active) { Watchdog.At("Render"); PlayerLink.Render(); Watchdog.Beat(); return; }
            if (ServerMode.Active || !SteamLobby.PlayingOnline) return;
            Watchdog.At("Render"); OnlinePlayers.Render(); Watchdog.Beat();
        }
        void OnGUI()
        {
            if (ServerMode.Active) return;
            Watchdog.At("OnGUI");
            PartyHud.Draw();
            HitOwnership.Draw();
            SteamLobby.DrawPanel();
            Watchdog.Beat();
        }

        void Update()
        {
            LinkPulse.Frame();
            Watchdog.At("PhaseProbe"); PhaseProbe.Tick();
            if (ServerMode.Active) { Watchdog.At("ServerMode"); ServerMode.Tick(); Watchdog.Beat(); return; }
            Watchdog.At("SessionSync"); SessionSync.Tick();
            Watchdog.At("GoldShare"); GoldShare.Tick();
            Watchdog.At("FallRescue"); FallRescue.Tick();
            Watchdog.At("GameNotice"); GameNotice.Tick();
            Watchdog.At("GameShow"); GameShow.Tick();
            if (Keyboard.current?.f4Key.wasPressedThisFrame == true) TestPeer.Toggle();
            Watchdog.At("SteamLobby"); if (TestPeer.Active) TestPeer.Poll(); else SteamLobby.Tick();
            PauseVote.Tick(); HostDecision.Tick();
            Watchdog.At("OnlinePlayers"); if (SteamLobby.PlayingOnline) OnlinePlayers.Tick();
            else if (PlayerLink.Tick()) { }   // the other Noah is the other player's: no test keys move it
            else SecondPlayer.Tick();
            LinkHold.Tick();
            Watchdog.Beat();

            var kb = Keyboard.current;
            if (kb == null) return;
            if (!SteamLobby.PlayingOnline && !PlayerLink.Active && kb.f9Key.wasPressedThisFrame)
                SecondPlayer.Spawn(kb.shiftKey.isPressed ? Game.BattleCharaData.CharaType.Player : Game.BattleCharaData.CharaType.Ally);
            if (!SteamLobby.PlayingOnline && !PlayerLink.Active && kb.f10Key.wasPressedThisFrame) SecondPlayer.Despawn("F10");
            if (!SteamLobby.PlayingOnline && !PlayerLink.Active && kb.f11Key.wasPressedThisFrame) SecondPlayer.TeleportToP1();
            if (!kb.f8Key.wasPressedThisFrame) return;

            Plugin.L.LogInfo("[probe] ---- F8 dump ----");
            if (Manager != null) Dump.Player(Manager);
            else Plugin.L.LogInfo("[probe] No run started yet (CreatePlayer not seen).");
            Dump.Controllers();
            Dump.Steam();
        }
    }

    internal static class Dump
    {
        public static void Player(Game.GameManager gm)
        {
            try
            {
                var ctrl = gm.GetPlayerCtrl();
                if (ctrl == null) { Plugin.L.LogInfo("[probe] GetPlayerCtrl() is null"); return; }
                var chara = ctrl.Character;
                if (chara == null) { Plugin.L.LogInfo("[probe] PlayerController.Character is null"); return; }

                var go = chara.gameObject;
                Plugin.L.LogInfo($"[probe] Player object '{go.name}' at {go.transform.position}, dead={ctrl.IsDeath()}");
                var sb = new StringBuilder();
                Hierarchy(go.transform, 0, 3, sb);
                Plugin.L.LogInfo("[probe] Player hierarchy:\n" + sb);
            }
            catch (Exception e) { Plugin.L.LogError("[probe] Player dump failed: " + e); }
        }

        static void Hierarchy(Transform t, int depth, int maxDepth, StringBuilder sb)
        {
            sb.Append(' ', depth * 2).Append(t.name).Append("  [");
            var comps = t.gameObject.GetComponents<Component>();
            for (int i = 0; i < comps.Length; i++)
            {
                if (i > 0) sb.Append(", ");
                sb.Append(comps[i] == null ? "null" : comps[i].GetIl2CppType().Name);
            }
            sb.AppendLine("]");
            if (depth >= maxDepth) return;
            for (int i = 0; i < t.childCount; i++) Hierarchy(t.GetChild(i), depth + 1, maxDepth, sb);
        }

        public static void Controllers()
        {
            try
            {
                Plugin.L.LogInfo($"[probe] Gamepads connected: {Gamepad.all.Count}");
                for (int i = 0; i < Gamepad.all.Count; i++)
                    Plugin.L.LogInfo($"[probe]   pad {i}: {Gamepad.all[i].displayName}");
            }
            catch (Exception e) { Plugin.L.LogError("[probe] Controller dump failed: " + e); }
        }

        public static void Steam()
        {
            try
            {
                // The game's managed Steamworks wrapper was stripped down (no SteamUser, no
                // networking, no lobbies), so we call the native steam_api64.dll directly.
                bool managerInit = SteamManager.Initialized;
                IntPtr user = SteamNative.SteamAPI_SteamUser_v020();
                IntPtr net = SteamNative.SteamAPI_SteamNetworking_v006();
                IntPtr mm = SteamNative.SteamAPI_SteamMatchmaking_v009();
                bool hasId = user != IntPtr.Zero && SteamNative.SteamAPI_ISteamUser_GetSteamID(user) != 0;
                Plugin.L.LogInfo($"[probe] Steam: game SteamManager.Initialized={managerInit}, " +
                                 $"user iface={user != IntPtr.Zero}, logged-in id={hasId}, " +
                                 $"P2P networking iface={net != IntPtr.Zero}, lobby iface={mm != IntPtr.Zero}");
            }
            catch (Exception e) { Plugin.L.LogError("[probe] Steam check failed: " + e.Message); }
        }
    }

    // Minimal direct bindings into the game's steam_api64.dll (Steamworks flat API).
    // Interface versions come from the exports of the DLL the game ships.
    internal static class SteamNative
    {
        const string Dll = "steam_api64";

        [System.Runtime.InteropServices.DllImport(Dll)] public static extern IntPtr SteamAPI_SteamUser_v020();
        [System.Runtime.InteropServices.DllImport(Dll)] public static extern IntPtr SteamAPI_SteamNetworking_v006();
        [System.Runtime.InteropServices.DllImport(Dll)] public static extern IntPtr SteamAPI_SteamMatchmaking_v009();
        [System.Runtime.InteropServices.DllImport(Dll)] public static extern ulong SteamAPI_ISteamUser_GetSteamID(IntPtr self);
    }
}







