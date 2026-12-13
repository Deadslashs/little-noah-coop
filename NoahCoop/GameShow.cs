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
        internal const byte Gate = 1, Notice = 2;
        internal static readonly string[] Notices = { "", "Gather together to move on!", "Wait for your partner to arrive!" };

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
