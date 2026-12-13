using System;
using System.Collections.Generic;
using Game;
using GR;
using UnityEngine;

namespace NoahCoop
{
    // Enemy waves: each room's enemies come in wave groups (EnemyGenerator.WaveGroupData). Some
    // start with the room, some after an earlier wave dies, and some when a player walks into a
    // trigger spot (WaveRunCondition.InFuncPoint). The partner's Noah is only a puppet in this
    // game, so it never touches those spots: a wave one player set off appeared only in that
    // player's game. Now whenever a wave starts in either game, the other game starts it too
    // (EnemyGenerator.GenerateWaveGroup). WorldSync then matches each enemy by its generator id.
    internal static class EnemySpawns
    {
        static readonly HashSet<IntKey128> running = new(), started = new(), followed = new();
        static readonly Dictionary<IntKey128, bool> living = new();
        static ulong room;
        static float resend;

        internal static void Reset() { room = 0; running.Clear(); started.Clear(); followed.Clear(); living.Clear(); }

        static EnemyGenerator.ConfigData Config(GameManager gm) => gm?.GetEnemyGenerator()?.mCurrentMapData?.ConfigData;

        // Called from WorldSync.Tick while both players share this room; scope is its room key.
        internal static void Tick(GameManager gm, float now, ulong scope)
        {
            if (!SteamLobby.PlayingOnline || TestPeer.Active) return;
            if (scope != room) { Reset(); room = scope; }
            var config = Config(gm);
            if (config?.WaveList == null || config.GenerateList == null) return;
            // A wave whose enemies are all dead is not worth starting in the partner's game: they
            // would appear and die at once.
            living.Clear();
            foreach (var row in config.GenerateList)
            {
                var d = row.Value;
                if (d == null) continue;
                var wave = d.Data.WaveGroupId;
                living.TryGetValue(wave, out bool any);
                living[wave] = any || !d.bDead;
            }
            bool all = now >= resend;
            if (all) resend = now + 1f;
            foreach (var row in config.WaveList)
            {
                var w = row.Value;
                if (w == null || !w.bRun) continue;
                if (running.Add(row.Key))
                    Plugin.L.LogInfo($"[spawn] Wave {row.Key} started here ({w.Data.RunCondition}){(followed.Contains(row.Key) ? " for the partner" : "")}");
                else if (!all) continue;
                if (living.TryGetValue(row.Key, out bool alive) && !alive) continue;
                SessionSync.SendWave(row.Key, room);
            }
        }

        internal static void Receive(IntKey128 wave, ulong scope)
        {
            if (scope != room || room == 0 || started.Contains(wave)) return;
            try
            {
                var gm = SecondPlayer.Gm;
                var gen = gm?.GetEnemyGenerator();
                var config = Config(gm);
                if (gen == null || config?.WaveList == null || !config.WaveList.TryGetValue(wave, out var w) || w == null) return;
                started.Add(wave);
                if (w.bRun) return;
                Plugin.L.LogInfo($"[spawn] Partner started wave {wave} ({w.Data.RunCondition}); starting it here.");
                followed.Add(wave);
                gen.GenerateWaveGroup(wave);
            }
            catch (Exception e) { Plugin.L.LogWarning("[spawn] " + e.Message); }
        }
    }
}
