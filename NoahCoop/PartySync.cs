using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using Game;
using Game.Database;
using GR;
using UnityEngine;

namespace NoahCoop
{
    internal static class PartySync
    {
        // Lobby, room, sequence, "NP", version, count, then ordered 128-bit summon IDs.
        const int Header = 20, Capacity = 16, Size = Header + Capacity * 16;
        const byte Version = 1;
        const float Lifetime = 2f;
        static readonly byte[] outgoing = new byte[Size], incoming = new byte[Size];
        static readonly List<IntKey128> roster = new(Capacity);
        static readonly IntKey128[] candidate = new IntKey128[Capacity];
        static ulong lobby, peer;
        static uint currentRoom, sent, received;
        static float nextSend, expires, retry;

        internal static IReadOnlyList<IntKey128> Remote
        {
            get
            {
                if (!SteamLobby.PlayingOnline || lobby != SteamLobby.LobbyId ||
                    (!TestPeer.Active && !SteamLobby.IsPeer(peer)) || Time.realtimeSinceStartup >= expires)
                    return Array.Empty<IntKey128>();
                return roster;
            }
        }

        internal static void Reset()
        {
            roster.Clear();
            lobby = peer = 0;
            currentRoom = sent = received = 0;
            nextSend = expires = retry = 0;
        }

        static void Send()
        {
            var groups = GameMain.GetCurrent()?.GetGameStatus()?.BtlDataStatus?.Slot;
            if (groups == null) return;
            var data = outgoing.AsSpan();
            data.Clear();
            int count = 0;
            // The game stores normal attacks and the two skills in A, B, C order.
            // Preserve repeated summons, but never include locked slots or reserve stock.
            for (int i = 0; i < groups.Length && i <= (int)AllySlotType.C; i++)
            {
                var group = groups[i];
                var slots = group?.Slot;
                if (slots == null) continue;
                int enabled = Math.Min(group.EnableSlotNum, slots.Length);
                for (int j = 0; j < enabled; j++)
                {
                    var id = slots[j].SmnId;
                    if (!id.IsValid()) continue;
                    if (count == Capacity) return; // Never publish a truncated loadout.
                    int offset = Header + 16 * count++;
                    BinaryPrimitives.WriteUInt64LittleEndian(data[offset..], id.Value0);
                    BinaryPrimitives.WriteUInt64LittleEndian(data[(offset + 8)..], id.Value1);
                }
            }
            BinaryPrimitives.WriteUInt64LittleEndian(data, lobby);
            BinaryPrimitives.WriteUInt32LittleEndian(data[8..], currentRoom);
            BinaryPrimitives.WriteUInt32LittleEndian(data[12..], ++sent);
            data[16] = (byte)'N';
            data[17] = (byte)'P';
            data[18] = Version;
            data[19] = (byte)count;
            SteamLobby.SendParty(outgoing);
        }

        static bool Decode(BattleAllyDataTable table, ReadOnlySpan<byte> data, int count)
        {
            for (int i = 0; i < count; i++)
            {
                int offset = Header + 16 * i;
                var id = new IntKey128 {
                    Value0 = BinaryPrimitives.ReadUInt64LittleEndian(data[offset..]),
                    Value1 = BinaryPrimitives.ReadUInt64LittleEndian(data[(offset + 8)..])
                };
                if (!id.IsValid()) return false;
                var row = table.Find(id);
                if (row == null || row.ID != id) return false;
                candidate[i] = id;
            }
            return true;
        }

        internal static void Tick(uint room, float now)
        {
            if (TestPeer.Active || !SteamLobby.PlayingOnline || SteamLobby.LobbyId == 0)
            {
                Reset();
                return;
            }
            if (lobby != SteamLobby.LobbyId || (peer != 0 && !SteamLobby.IsPeer(peer)))
            {
                Reset();
                lobby = SteamLobby.LobbyId;
            }
            if (currentRoom != room)
            {
                currentRoom = room;
                roster.Clear();
                nextSend = expires = 0;
            }
            if (now >= expires) roster.Clear();
            if (room == 0 || now < retry) return;
            try
            {
                if (now >= nextSend)
                {
                    nextSend = now + .4f;
                    Send();
                }

                for (int i = 0; i < 8 && SteamLobby.ReadParty(incoming, out uint size, out ulong sender); i++)
                {
                    var data = incoming.AsSpan();
                    if (size != Size || !SteamLobby.IsPeer(sender) || sender == 0 ||
                        data[16] != 'N' || data[17] != 'P' || data[18] != Version || data[19] > Capacity ||
                        BinaryPrimitives.ReadUInt64LittleEndian(data) != lobby ||
                        BinaryPrimitives.ReadUInt32LittleEndian(data[8..]) != currentRoom) continue;
                    uint sequence = BinaryPrimitives.ReadUInt32LittleEndian(data[12..]);
                    if (peer == sender && unchecked((int)(sequence - received)) <= 0) continue;
                    var table = GameDataManager.GetCurrent()?.BtlAllyData;
                    if (table == null || !Decode(table, data, data[19])) continue;
                    roster.Clear();
                    for (int j = 0; j < data[19]; j++) roster.Add(candidate[j]);
                    peer = sender;
                    received = sequence;
                    expires = now + Lifetime;
                }
            }
            catch (Exception ex)
            {
                roster.Clear();
                retry = now + 3f;
                Plugin.L.LogWarning("[online] Party sync: " + ex.Message);
            }
        }
    }
}


