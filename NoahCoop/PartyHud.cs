using System;
using System.Buffers.Binary;
using Game;
using UnityEngine;

namespace NoahCoop
{
    internal static class PartyHud
    {
        static readonly byte[] outgoing = new byte[24], incoming = new byte[24];
        static BattleCharaData local, other;
        static int hp, max, remoteHp, remoteMax;
        static uint sequence, lastSequence;
        static float nextNames, nextSend, lastReceived, retry;
        static string otherName;

        internal static void Hide()
        {
            local = other = null;
            remoteMax = 0;
        }

        internal static void Reset()
        {
            Hide();
            sequence = lastSequence = 0;
            nextNames = nextSend = retry = lastReceived = 0;
            otherName = null;
        }

        static void Warn(Exception ex)
        {
            Hide();
            retry = Time.realtimeSinceStartup + 5;
            Plugin.L.LogWarning("[online] Player labels: " + ex);
        }

        internal static void Update(BattleCharaData player, BattleCharaData teammate, uint room, float now)
        {
            if (now < retry) return;
            try
            {
                local = player;
                other = teammate;
                if (now >= nextNames)
                {
                    nextNames = now + 5;

                    otherName = SteamLobby.Persona(true);
                }
                hp = player.Parameter?.GetHp() ?? 0;
                max = player.Parameter?.GetMaxHp() ?? 0;
                if (TestPeer.Active)
                {
                    remoteHp = teammate.Parameter?.GetHp() ?? 0;
                    remoteMax = teammate.Parameter?.GetMaxHp() ?? 0;
                    return;
                }
                if (now >= nextSend)
                {
                    nextSend = now + .15f;
                    var data = outgoing.AsSpan();
                    BinaryPrimitives.WriteUInt64LittleEndian(data, SteamLobby.LobbyId);
                    BinaryPrimitives.WriteUInt32LittleEndian(data[8..], room);
                    BinaryPrimitives.WriteUInt32LittleEndian(data[12..], ++sequence);
                    BinaryPrimitives.WriteInt32LittleEndian(data[16..], hp);
                    BinaryPrimitives.WriteInt32LittleEndian(data[20..], max);
                    SteamLobby.SendHealth(outgoing);
                }
                if (now - lastReceived > 2f) remoteMax = 0;
                for (int i=0; i<16 && SteamLobby.ReadHealth(incoming, out var size, out var sender); i++)
                {
                    var data = incoming.AsSpan();
                    if (size != data.Length || !SteamLobby.IsPeer(sender) ||
                        BinaryPrimitives.ReadUInt64LittleEndian(data) != SteamLobby.LobbyId ||
                        BinaryPrimitives.ReadUInt32LittleEndian(data[8..]) != room) continue;
                    uint seq = BinaryPrimitives.ReadUInt32LittleEndian(data[12..]);
                    int value = BinaryPrimitives.ReadInt32LittleEndian(data[16..]);
                    int limit = BinaryPrimitives.ReadInt32LittleEndian(data[20..]);
                    if (unchecked((int)(seq-lastSequence)) <= 0 || limit <= 0 || value < 0 || value > limit) continue;
                    remoteHp = value;
                    remoteMax = limit;
                    lastReceived = now;
                    lastSequence = seq;
                }
            }
            catch (Exception ex) { Warn(ex); }
        }

        // In a server's world: the name above the other Noah. Its HP is in the game's own gauge below it (PlayerLook).
        static void DrawLinked(BattleCharaData shown)
        {
            if (SteamLobby.PanelOpen || Event.current.type != EventType.Repaint || Time.realtimeSinceStartup < retry) return;
            try
            {
                if (SecondPlayer.Gm?.mState?.state != GameStateType.Main || !SecondPlayer.Gm.IsFreePlay()) return;
                if (Time.realtimeSinceStartup >= nextNames) { nextNames = Time.realtimeSinceStartup + 5; otherName = SteamLobby.OtherName(); }
                PlayerLabels.DrawName(shown, otherName, PlayerLink.Other);
            }
            catch (Exception ex) { Warn(ex); }
        }

        internal static void Draw()
        {
            if (PlayerLink.Shown is { } shown) { DrawLinked(shown); return; }
            if (local == null || other == null || !SteamLobby.PlayingOnline || SteamLobby.PanelOpen) return;
            try
            {
                if (SecondPlayer.Gm?.mState?.state != GameStateType.Main || !SecondPlayer.Gm.IsFreePlay()) return;
                PlayerLabels.Draw(other, otherName, remoteHp, remoteMax);
            }
            catch (Exception ex) { Warn(ex); }
        }
    }
}




