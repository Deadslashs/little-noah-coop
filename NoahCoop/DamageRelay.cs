using System;
using System.Buffers.Binary;
using Game;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    // Only replay the other client's damage text. No hit, HP, or combo is applied.
    internal static class DamageRelay
    {
        static readonly byte[] outgoing = new byte[28], incoming = new byte[28];
        static uint sent, received;
        internal static bool Showing;
        internal static void Reset() { sent = received = 0; Showing = false; }

        [HarmonyPrefix, HarmonyPatch(typeof(BattleMenu), nameof(BattleMenu.PlayDamagePopup))]
        static void Send(int __0, DamageView.DamageViewType __1, Vector2 __2)
        {
            if (Showing || TestPeer.Active || !SteamLobby.PlayingOnline || OnlinePlayers.EffectRoom == 0 ||
                !HitOwnership.LocalHit || __0 <= 0 ||
                __1 is DamageView.DamageViewType.Heal or DamageView.DamageViewType.DamagePlayer or DamageView.DamageViewType.DamagePlayerCritical) return;
            var b = outgoing.AsSpan();
            BinaryPrimitives.WriteUInt64LittleEndian(b, SteamLobby.LobbyId);
            BinaryPrimitives.WriteUInt32LittleEndian(b[8..], OnlinePlayers.EffectRoom);
            BinaryPrimitives.WriteUInt32LittleEndian(b[12..], ++sent);
            BinaryPrimitives.WriteInt32LittleEndian(b[16..], __0);
            BinaryPrimitives.WriteSingleLittleEndian(b[20..], __2.x);
            BinaryPrimitives.WriteSingleLittleEndian(b[24..], __2.y);
            SteamLobby.SendDamage(outgoing);
        }

        internal static void Receive()
        {
            if (TestPeer.Active || !SecondPlayer.Active) return;
            for (int i=0; i<16 && SteamLobby.ReadDamage(incoming, out var size, out var sender); i++)
            {
                var b = incoming.AsSpan();
                if (size != b.Length || !SteamLobby.IsPeer(sender) ||
                    BinaryPrimitives.ReadUInt64LittleEndian(b) != SteamLobby.LobbyId ||
                    !OnlinePlayers.SameEffectRoom(BinaryPrimitives.ReadUInt32LittleEndian(b[8..]))) continue;
                uint seq = BinaryPrimitives.ReadUInt32LittleEndian(b[12..]);
                int amount = BinaryPrimitives.ReadInt32LittleEndian(b[16..]);
                var point = new Vector2(BinaryPrimitives.ReadSingleLittleEndian(b[20..]), BinaryPrimitives.ReadSingleLittleEndian(b[24..]));
                if (unchecked((int)(seq-received)) <= 0 || amount <= 0 ||
                    !((point - (Vector2)SecondPlayer.P2Chara.transform.position).sqrMagnitude < 4096f)) continue;
                received = seq;
                try
                {
                    Showing = true;
                    SecondPlayer.Gm.GetUI()?.PlayDamagePopup(amount, DamageView.DamageViewType.DamageEnemy, point, default, 1f);
                }
                finally { Showing = false; }
            }
        }
    }
}
