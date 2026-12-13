using System;
using Game;
using UnityEngine;

namespace NoahCoop
{
    // Things one game shows that the other game must show too.
    //  - The summon gate (the stone that hands out the run's starting Lilliputs): when a player takes
    //    it, its own game plays the stone's animation and blue effects. The partner's game replays
    //    them, so each player sees the other's stone light up, not just the pose.
    //  - Banner messages that concern both players ("Gather together to move on!").
    internal static class GameShow
    {
        internal const byte Gate = 1, Notice = 2, GateDone = 3;
        internal static readonly string[] Notices = { "", "Gather together to move on!", "Wait for your partner to arrive!", "Everyone must take the summon stone first!" };

        // The stone rule: in a room with the summon stone, nobody moves on until every player has
        // finished taking their Lilliputs from it. Each game marks its own player done once the
        // Lilliput pick (state Get) is over and the player is back in normal play, and tells the
        // other game every second (GateDone). The host's room change waits for both (WorldSync).
        // Rooms (by RoomAddress key, which includes the run's seed) where each player is done.
        static readonly System.Collections.Generic.HashSet<GR.IntKey128> localDone = new(), partnerDone = new();
        static GR.IntKey128 stoneRoom;
        static bool sawPick;
        static float nextDone;

        static bool gateWasPlaying;
        static float effectsOffAt;
        static SmnGateEventObject replayed;

        internal static void Tick()
        {
            if (!SteamLobby.PlayingOnline || TestPeer.Active) { gateWasPlaying = false; return; }
            try
            {
                var gate = SmnGateEventObject.Instatnce;
                bool playing = gate != null && !gate.WasCollected && gate.IsPlaying();
                if (playing && !gateWasPlaying && OnlinePlayers.SameEffectRoom(OnlinePlayers.EffectRoom))
                {
                    SessionSync.SendShow(Gate);
                    Plugin.L.LogInfo("[show] Took the summon gate; showing it in the partner's game.");
                }
                gateWasPlaying = playing;
                TrackStone();
                RoomRules.Tick();
                if (effectsOffAt != 0 && Time.realtimeSinceStartup >= effectsOffAt)
                {
                    effectsOffAt = 0;
                    if (replayed != null && !replayed.WasCollected && !replayed.IsPlaying()) EffectsOn(replayed, false);
                    replayed = null;
                }
            }
            catch (Exception e) { Plugin.L.LogWarning("[show] " + e.Message); }
        }

        internal static void Receive(byte code, byte arg)
        {
            try
            {
                if (code == Notice && arg > 0 && arg < Notices.Length) { GameNotice.Show(Notices[arg]); return; }
                if (code == GateDone)
                {
                    if (OnlinePlayers.SameEffectRoom(OnlinePlayers.EffectRoom) && partnerDone.Add(stoneRoom)) Plugin.L.LogInfo("[show] Partner finished at the summon stone.");
                    return;
                }
                if (code != Gate || !OnlinePlayers.SameEffectRoom(OnlinePlayers.EffectRoom)) return;
                var gate = SmnGateEventObject.Instatnce;
                if (gate == null || gate.WasCollected || gate.IsPlaying()) return;
                if (gate.Anim != null) gate.Anim.Play(gate.AnimStateID, 0, 0f);
                EffectsOn(gate, true);
                replayed = gate;
                effectsOffAt = Time.realtimeSinceStartup + 5f;
                Plugin.L.LogInfo("[show] Partner took the summon gate; playing its effect here.");
            }
            catch (Exception e) { Plugin.L.LogWarning("[show] " + e.Message); }
        }

        static void TrackStone()
        {
            var gm = SecondPlayer.Gm; var stage = gm?.GetStageMng();
            if (stage == null) return;
            var key = RoomAddress.Get(stage).Key;
            if (!stoneRoom.Equals(key)) { stoneRoom = key; sawPick = false; }
            if (SmnGateEventObject.Instatnce == null) return;
            var state = gm.mState.state;
            if (state == GameStateType.Get) sawPick = true;
            if (sawPick && state == GameStateType.Main && gm.IsFreePlay() && localDone.Add(key))
                Plugin.L.LogInfo("[show] Finished at the summon stone.");
            float now = Time.realtimeSinceStartup;
            if (localDone.Contains(key) && now >= nextDone && OnlinePlayers.SameEffectRoom(OnlinePlayers.EffectRoom))
            {
                nextDone = now + 1f;
                SessionSync.SendShow(GateDone);
            }
        }

        // Host: true while this room has the summon stone and a player still has to take it.
        internal static bool StoneUnfinished()
        {
            try { return SmnGateEventObject.Instatnce != null && !SmnGateEventObject.Instatnce.WasCollected && !(localDone.Contains(stoneRoom) && partnerDone.Contains(stoneRoom)); }
            catch { return false; }
        }

        static void EffectsOn(SmnGateEventObject gate, bool on)
        {
            foreach (var fx in new[] { gate.Effect1, gate.Effect2 })
            {
                if (fx == null || fx.WasCollected) continue;
                var go = fx.gameObject;
                if (on) { go.SetActive(false); go.SetActive(true); }
                else fx.OnEffectEnd(false);
            }
        }
    }
}
