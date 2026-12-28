using System;
using Game;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.1-b step 12 (S51), a player's game: while the co-op server cannot be reached, or the player is connected again
    // but may not come in yet, this game's copy of the run stands still. The game's own system menu is its pause. It is
    // opened as the game does it for the player, through its menu state (MenuTarget): that state stops time. The menu alone,
    // opened with MenuManager.Open, stands on the screen while the game runs on behind it. It opens as soon as play is free and again if it is closed, so nobody plays on in
    // a run that goes on elsewhere. Its Give Up still leaves that copy, the game's own way.
    // In the player's own town only the ten seconds of retrying are held.
    // The shared pause (step 16, PauseVote), a failed save and an unknown menu on the server (steps 18 and 20, HostDecision) hold it the same way, in town too, once it
    // is where the server's world is.
    internal static class LinkHold
    {
        static bool on, opened;
        static float nextLook, nextSay, askedAt;
        static string text;
        internal static bool Holding => on;
        internal static bool Paused => on || opened;

        internal static void Begin(string say) { if (!on) Plugin.L.LogInfo("[link] this game stands still"); on = true; Say(say); }
        internal static void Say(string say) { if (text == say) return; text = say; nextSay = Time.realtimeSinceStartup + 10; SteamLobby.Report(say); }
        internal static void End(string why)
        {
            if (!on) return;
            on = false; text = null;
            Plugin.L.LogInfo("[link] this game goes on: " + why);
        }

        static SystemMenu Menu()
        {
            SystemMenu any = null;
            foreach (var m in Resources.FindObjectsOfTypeAll<SystemMenu>())
                if (m != null && m.gameObject.scene.IsValid()) { any = m; if (m.state == BaseMenu.State.Opened) break; }
            return any;
        }

        internal static void Tick()
        {
            bool shared = PauseVote.Stands || HostDecision.Holds, hold = on || shared;
            if (!hold && !opened) return;
            float now = Time.realtimeSinceStartup;
            var gm = ProbeBehaviour.Manager;
            if (gm == null || gm.WasCollected || !gm.IsGameStarted() || gm.GetStageMng() is not { } stage) { opened = false; return; }
            try
            {
                if (on && !RouteLink.Cut && !PlayerLink.InRunCopy(stage)) { End("it is in its own town"); hold = shared; }
                if (!hold)
                {
                    // Released while the menu is only on its way: it is closed once it stands open, not left to the player.
                    if (Menu() is { } m && m.state == BaseMenu.State.Opened) { opened = false; nextLook = 0; GameMain.GetCurrent().GetMenuMng().Close(m.MenuId, false); }
                    else if (now - askedAt > 2 && gm.mState.state == GameStateType.Main && !gm.GetStateTarget().IsReserve()) { opened = false; nextLook = 0; }   // it never came, or is closed already
                    return;
                }
                if (on && now >= nextSay && !HostDecision.Speaks) { nextSay = now + 10; SteamLobby.Remind(text); }
                if (now < nextLook || gm.IsLoading() || gm.mState.state != GameStateType.Main || !gm.IsFreePlay() || gm.IsEventState() || gm.GetStateTarget().IsReserve()) return;
                if (!on && (RouteLink.InRun ? !PlayerLink.InServerRoom : stage.GetDungeonId().IsValid())) return;   // on its way to the others first
                if (Menu() is not { } menu) { nextLook = now + .1f; return; }
                gm.GetStateTarget().Reserve(new MenuTarget(menu.MenuId));
                opened = true; askedAt = now; nextLook = now + 1;
            }
            catch (Exception e) { nextLook = now + 2; Plugin.L.LogWarning("[link] pausing: " + e.Message); }
        }
    }
}
