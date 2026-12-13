using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using Game;
using Game.Database;
using GR;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    // Only the host publishes chest contents and decides which player gets each drop.
    internal static class ChestSync
    {
        const int Bytes = 48, MaxContents = 24;
        const byte OpenRequest = 1, Open = 2, Item = 3, ItemValue = 4, Claim = 5, HostAward = 6, GuestAward = 7, Pop = 8, PopAt = 9, PlaceAt = 10;
        const ulong ScopeMask = (1UL << 48) - 1;
        static readonly byte[] outgoing = new byte[Bytes], incoming = new byte[Bytes];
        static readonly Dictionary<IntKey128, Contents> opened = new();
        static readonly Dictionary<IntKey128, Award> awards = new();
        static readonly Dictionary<IntKey128, Request> requests = new();
        static readonly Dictionary<IntKey128, Pickup> pickups = new();
        static readonly Dictionary<IntKey128, PickupAction> pickupActions = new();
        static readonly HashSet<IntKey128> opening = new(), ownerPending = new(), applied = new();
        static ulong lobby, scope;
        static float next, announce;
        static bool replaying;

        sealed class Contents
        {
            internal readonly PlacementItemData[] Items = new PlacementItemData[MaxContents];
            internal int Count = -1;
            internal uint HaveIds, HaveValues;
            internal bool Complete => Count >= 0 && (HaveIds & HaveValues & ((1u << Count) - 1)) == ((1u << Count) - 1);
        }

        readonly record struct Award(IntKey128 ItemId, bool ToGuest);
        readonly record struct Request(IntKey128 ItemId, float Until);
        readonly record struct Pickup(IntKey128 ItemId, PlacementObjectManager.PlacementObjData Record);
        readonly record struct PickupAction(BattleCharaData Actor, TargetActionParam Parameter);

        internal static void Reset()
        {
            opened.Clear(); awards.Clear(); requests.Clear(); pickups.Clear(); pickupActions.Clear();
            opening.Clear(); ownerPending.Clear(); applied.Clear();
            popped.Clear(); mirrored.Clear(); placed.Clear(); placeWant.Clear(); placeHeard.Clear(); chestFixed.Clear(); missingSince.Clear(); roomSince = 0;
            lobby = scope = 0;
            next = announce = 0;
            replaying = false;
        }

        // ---------- dropped items (enemy and chest drops: placement ids "popItem_N") ----------
        // Each game rolls its own drops, so the host's drops are the real ones: the host sends each
        // drop's item and position, the guest removes its own drops and pops the host's under the
        // host's placement id. Picking one up then uses the claim/award flow above, by that id.
        sealed class Popped { public IntKey128 Item; public int Val; public Vector2 Pos; public bool HaveItem, HavePos; }
        static readonly Dictionary<IntKey128, Popped> popped = new();
        static readonly HashSet<IntKey128> mirrored = new();
        static readonly List<IntKey128> scratch = new();
        // Every other object in the room (chests, doors, ...): where it stands in the host's game.
        // Each game picks some positions itself (a chest on the left or the right of the room).
        static readonly Dictionary<IntKey128, Vector2> placed = new(), placeWant = new();
        // Guest: when the host last named each object, and the chests this game already removed
        // to match the host's set. Each game decides some chests itself (a challenge's
        // reward chest when that game passed it), which left two chests side by side.
        static readonly Dictionary<IntKey128, float> placeHeard = new();
        static readonly HashSet<IntKey128> chestFixed = new();
        static readonly Dictionary<IntKey128, float> missingSince = new();
        static readonly List<IntKey128> chestDrop = new();
        static float roomSince;

        static bool IsPop(IntKey128 id)
        {
            try { return id.ToString().StartsWith("popItem", StringComparison.Ordinal); } catch { return false; }
        }

        static void SendPopAt(IntKey128 id, Vector2 pos, int val)
        {
            var packet = outgoing.AsSpan();
            BinaryPrimitives.WriteUInt64LittleEndian(packet, lobby);
            BinaryPrimitives.WriteUInt64LittleEndian(packet[8..], scope);
            packet[14] = PopAt; packet[15] = 0;
            WriteKey(packet[16..], id);
            BinaryPrimitives.WriteSingleLittleEndian(packet[32..], pos.x);
            BinaryPrimitives.WriteSingleLittleEndian(packet[36..], pos.y);
            BinaryPrimitives.WriteInt32LittleEndian(packet[40..], val);
            BinaryPrimitives.WriteInt32LittleEndian(packet[44..], 0);
            SteamLobby.SendChest(outgoing);
        }

        static void HostPlaces(PlacementObjectManager manager, Il2CppSystem.Collections.Generic.Dictionary<IntKey128, PlacementObjectManager.PlacementObjData> records, bool announceAll)
        {
            foreach (var entry in records)
            {
                if (IsPop(entry.Key) || entry.Value == null) continue;
                var obj = manager.GetObjectBehavior(entry.Key);
                var tr = obj == null || obj.WasCollected ? null : obj.GetTransform();
                if (tr == null) continue;
                Vector2 pos = tr.position;
                if (placed.TryGetValue(entry.Key, out var was) && (was - pos).sqrMagnitude < .04f && !announceAll) continue;
                placed[entry.Key] = pos;
                var packet = outgoing.AsSpan();
                BinaryPrimitives.WriteUInt64LittleEndian(packet, lobby);
                BinaryPrimitives.WriteUInt64LittleEndian(packet[8..], scope);
                packet[14] = PlaceAt; packet[15] = 0;
                WriteKey(packet[16..], entry.Key);
                BinaryPrimitives.WriteSingleLittleEndian(packet[32..], pos.x);
                BinaryPrimitives.WriteSingleLittleEndian(packet[36..], pos.y);
                BinaryPrimitives.WriteInt64LittleEndian(packet[40..], 0);
                SteamLobby.SendChest(outgoing);
            }
        }

        static void GuestPlaces(PlacementObjectManager manager, Il2CppSystem.Collections.Generic.Dictionary<IntKey128, PlacementObjectManager.PlacementObjData> records)
        {
            foreach (var entry in placeWant)
            {
                if (!records.ContainsKey(entry.Key)) continue;
                var obj = manager.GetObjectBehavior(entry.Key);
                var tr = obj == null || obj.WasCollected ? null : obj.GetTransform();
                if (tr == null) continue;
                var at = tr.position;
                if (((Vector2)at - entry.Value).sqrMagnitude <= .25f) continue;
                manager.UpdatePos(entry.Key, new Vector3(entry.Value.x, entry.Value.y, at.z));
                Plugin.L.LogInfo($"[loot] Moved {entry.Key} to where it is in the host's game: {(Vector2)at} -> {entry.Value}");
            }
            // Same chests as the host: the host names every object it has every 1.5 s.
            float now = Time.realtimeSinceStartup;
            if (roomSince == 0) roomSince = now;
            if (now - roomSince < 4f || placeHeard.Count == 0) return;
            // A chest counts as missing in the host's game only after several of the host's 1.5 s
            // rounds without it: a chest that appears in both games at a room clear can show up here
            // a moment before the host's game names it.
            chestDrop.Clear();
            foreach (var entry in records)
            {
                var record = entry.Value;
                if (record == null || IsPop(entry.Key) || !FreeChest(record.Category) || record.bGet || chestFixed.Contains(entry.Key)) continue;
                var obj = manager.GetObjectBehavior(entry.Key);
                bool here = obj != null && !obj.WasCollected && obj.gameObject.activeInHierarchy;
                bool hostHas = placeHeard.TryGetValue(entry.Key, out var heard) && now - heard < 4f;
                if (!here || hostHas) { missingSince.Remove(entry.Key); continue; }
                if (!missingSince.TryGetValue(entry.Key, out var since)) { missingSince[entry.Key] = now; continue; }
                if (now - since >= 6f) chestDrop.Add(entry.Key);
            }
            foreach (var id in chestDrop)
            {
                chestFixed.Add(id);
                manager.DeleteObject(id);
                Plugin.L.LogInfo($"[loot] Removed chest {id}: the host's game has no such chest.");
            }
        }

        static void HostPops(PlacementObjectManager manager, Il2CppSystem.Collections.Generic.Dictionary<IntKey128, PlacementObjectManager.PlacementObjData> records, bool announceAll)
        {
            foreach (var entry in records)
            {
                var record = entry.Value;
                if (!IsPop(entry.Key) || !Eligible(record) || record.bGet || (record.Item?.Count ?? 0) != 1) continue;
                var obj = manager.GetObjectBehavior(entry.Key);
                var tr = obj == null || obj.WasCollected ? null : obj.GetTransform();
                if (tr == null) continue;
                Vector2 pos = tr.position;
                if (!popped.TryGetValue(entry.Key, out var p))
                {
                    p = new Popped { Item = record.Item[0].Id, Val = record.Item[0].Val, Pos = pos };
                    popped.Add(entry.Key, p);
                    Plugin.L.LogInfo($"[loot] Host drop {entry.Key}: {p.Item} at {pos}");
                }
                else if ((p.Pos - pos).sqrMagnitude < .04f && !announceAll) continue;
                p.Pos = pos;
                Send(Pop, entry.Key, p.Item);
                SendPopAt(entry.Key, pos, p.Val);
            }
        }

        static void ReceivePop(IntKey128 id, byte kind, ReadOnlySpan<byte> packet)
        {
            if (!popped.TryGetValue(id, out var p)) popped.Add(id, p = new Popped());
            if (kind == Pop) { p.Item = ReadKey(packet[32..]); p.HaveItem = p.Item.IsValid(); }
            else
            {
                p.Pos = new Vector2(BinaryPrimitives.ReadSingleLittleEndian(packet[32..]), BinaryPrimitives.ReadSingleLittleEndian(packet[36..]));
                p.Val = BinaryPrimitives.ReadInt32LittleEndian(packet[40..]);
                p.HavePos = true;
            }
        }

        static void GuestPops(PlacementObjectManager manager, Il2CppSystem.Collections.Generic.Dictionary<IntKey128, PlacementObjectManager.PlacementObjData> records)
        {
            // 1. The guest's own drops (and any drop whose contents no longer match the host's) go.
            scratch.Clear();
            foreach (var entry in records)
            {
                if (!IsPop(entry.Key) || entry.Value == null || entry.Value.bGet) continue;
                bool ours = mirrored.Contains(entry.Key);
                if (ours && popped.TryGetValue(entry.Key, out var want) && (entry.Value.Item?.Count ?? 0) == 1 && entry.Value.Item[0].Id == want.Item) continue;
                if (ours) mirrored.Remove(entry.Key);
                scratch.Add(entry.Key);
            }
            foreach (var id in scratch)
            {
                manager.DeleteObject(id);
                records.Remove(id);
                Plugin.L.LogInfo("[loot] Removed a drop that exists only in the guest's game: " + id);
            }
            // 2. The host's drops appear here under the host's ids, and follow the host's position.
            foreach (var entry in popped)
            {
                var p = entry.Value;
                if (!p.HaveItem || !p.HavePos || awards.ContainsKey(entry.Key)) continue;
                if (mirrored.Contains(entry.Key))
                {
                    var obj = manager.GetObjectBehavior(entry.Key);
                    var tr = obj == null || obj.WasCollected ? null : obj.GetTransform();
                    if (tr != null && ((Vector2)tr.position - p.Pos).sqrMagnitude > .25f) manager.UpdatePos(entry.Key, new Vector3(p.Pos.x, p.Pos.y, 0));
                    continue;
                }
                if (records.ContainsKey(entry.Key)) continue;
                var param = new PlacementObjectManager.PopParam { PlacementId = entry.Key, Pos = new Vector3(p.Pos.x, p.Pos.y, 0), ItemId = p.Item, val = p.Val };
                manager.PopObject(ref param, false);
                mirrored.Add(entry.Key);
                Plugin.L.LogInfo($"[loot] Placed the host's drop {entry.Key}: {p.Item} at {p.Pos}");
            }
        }

        static bool FreeChest(PlecementCategory type) => type is PlecementCategory.Tresure_Nornal
            or PlecementCategory.Tresure_Rare or PlecementCategory.Tresure_SRare or PlecementCategory.Tresure_Big;

        static bool InRoom => !TestPeer.Active && SteamLobby.PlayingOnline &&
            OnlinePlayers.SameEffectRoom(OnlinePlayers.EffectRoom);

        static bool Eligible(PlacementObjectManager.PlacementObjData data) =>
            data != null && !data.bMission && !data.bUseShopOffset;

        static bool ItemId(PlacementObjectBehavior obj, out IntKey128 item)
        {
            item = default;
            if (obj == null || obj.Category is not (PlecementCategory.Ally or PlecementCategory.Accessory or PlecementCategory.Item)
                || !CompanionBag.CanTake(obj)) return false;
            item = obj.mItemList?.Count == 1 ? obj.mItemList[0].ItemId : obj.GetItem();
            return item.IsValid();
        }

        static bool Ready(PlacementObjectBehavior obj) =>
            obj != null && !obj.WasCollected && obj.gameObject.activeInHierarchy &&
            !obj.bDisableIntractAction && !obj.bDelete && !obj.bDeleteAnim && !obj.bAppearAnim &&
            !obj.bPopAnimation && obj.IsEnable() && obj.IsEnableTarget();

        static bool NearGuest(PlacementObjectBehavior obj)
        {
            var guest = SecondPlayer.P2Chara;
            if (guest == null || guest.WasCollected || !guest.gameObject.activeInHierarchy) return false;
            Vector2 d = (Vector2)obj.GetTransform().position - (Vector2)guest.transform.position;
            return Mathf.Abs(d.y) <= 2f && d.sqrMagnitude <= 9f;
        }

        static bool CanAct(GameManager gm) => gm != null && gm.IsFreePlay() && !gm.IsLoading() &&
            gm.mState.state == GameStateType.Main && !gm.GetStateTarget().IsReserve();

        static ulong RoomKey(StageManager stage)
        {
            Span<byte> bytes = stackalloc byte[RoomAddress.Size];
            var address = RoomAddress.Get(stage);
            address.List = default;
            address.Index = address.Select = 0;
            if (!address.Dungeon.IsValid()) address.Seed = 0;
            address.Write(bytes);
            ulong hash = 14695981039346656037UL;
            foreach (byte b in bytes) hash = unchecked((hash ^ b) * 1099511628211UL);
            return hash & ScopeMask;
        }

        internal static void WriteKey(Span<byte> to, IntKey128 id)
        {
            BinaryPrimitives.WriteUInt64LittleEndian(to, id.Value0);
            BinaryPrimitives.WriteUInt64LittleEndian(to[8..], id.Value1);
        }

        internal static IntKey128 ReadKey(ReadOnlySpan<byte> from) => new()
        {
            Value0 = BinaryPrimitives.ReadUInt64LittleEndian(from),
            Value1 = BinaryPrimitives.ReadUInt64LittleEndian(from[8..])
        };

        static void Send(byte kind, IntKey128 id, IntKey128 item = default, byte index = 0)
        {
            var packet = outgoing.AsSpan();
            BinaryPrimitives.WriteUInt64LittleEndian(packet, lobby);
            BinaryPrimitives.WriteUInt64LittleEndian(packet[8..], scope);
            packet[14] = kind;
            packet[15] = index;
            WriteKey(packet[16..], id);
            WriteKey(packet[32..], item);
            SteamLobby.SendChest(outgoing);
        }

        [HarmonyPrefix, HarmonyPatch(typeof(PlacementObjectBehavior), nameof(PlacementObjectBehavior.OnAction))]
        static bool BeforeAction(PlacementObjectBehavior __instance, BattleCharaData __0, ref TargetActionParam __1, out byte __state)
        {
            __state = 0;
            if (replaying || TestPeer.Active || !SteamLobby.PlayingOnline) return true;
            var placement = __instance.PlacementId;
            bool chest = FreeChest(__instance.Category);
            IntKey128 item = default;
            if (!chest && !ItemId(__instance, out item)) return true;
            var records = SecondPlayer.Gm?.GetPlacementObjMng()?.mCurrentMapData?.ObjList;
            if (records == null || !records.TryGetValue(placement, out var record) || !Eligible(record)) return true;
            if (!InRoom || lobby != SteamLobby.LobbyId) return SteamLobby.Hosting;
            if (record.bGet || opening.Contains(placement) || awards.ContainsKey(placement) || ownerPending.Contains(placement)) return false;
            if (SteamLobby.Hosting)
            {
                if (!chest) pickups[placement] = new Pickup(item, record);
                __state = chest ? Open : HostAward;
                return true;
            }
            if (!chest && __0 != null) pickupActions[placement] = new PickupAction(__0, __1);
            requests[placement] = new Request(item, Time.realtimeSinceStartup + 2);
            Send(chest ? OpenRequest : Claim, placement, item);
            return false;
        }

        [HarmonyPostfix, HarmonyPatch(typeof(PlacementObjectBehavior), nameof(PlacementObjectBehavior.OnAction))]
        static void AfterAction(PlacementObjectBehavior __instance, bool __result, byte __state)
        {
            if (!__result) return;
            if (__state == Open) opening.Add(__instance.PlacementId);
            else if (__state == HostAward) ownerPending.Add(__instance.PlacementId);
        }

        static void Publish(IntKey128 id, Contents contents)
        {
            Send(Open, id, index: (byte)contents.Count);
            for (byte i = 0; i < contents.Count; i++)
            {
                var item = contents.Items[i];
                Send(Item, id, item.Id, i);
                Send(ItemValue, id, new IntKey128 { Value0 = (uint)item.LotType, Value1 = (uint)item.Val }, i);
            }
        }

        static void ObserveChest(IntKey128 id, PlacementObjectManager.PlacementObjData record)
        {
            if (opened.ContainsKey(id)) return;
            int count = record.Item?.Count ?? 0;
            if (count > MaxContents)
            {
                Plugin.L.LogWarning("[chest] Chest contents exceed protocol capacity: " + id);
                return;
            }
            var contents = new Contents { Count = count };
            for (int i = 0; i < count; i++) contents.Items[i] = record.Item[i];
            opened.Add(id, contents);
            opening.Remove(id);
            Publish(id, contents);
            Plugin.L.LogInfo("[chest] Host opened " + id);
        }

        static void PublishAward(IntKey128 id, Award award) => Send(award.ToGuest ? GuestAward : HostAward, id, award.ItemId);

        static void HidePickup(PlacementObjectBehavior obj, PlacementObjectManager.PlacementObjData record)
        {
            record.bGet = true;
            if (obj == null || obj.bDelete || obj.bDeleteAnim) return;
            obj.SetDisableIntractAction(true);
            obj.PlayDeleteAnim();
        }

        static void ReceiveHost(PlacementObjectManager manager, GameManager gm, IntKey128 id,
            PlacementObjectManager.PlacementObjData record, byte kind, IntKey128 item)
        {
            if (kind is not (OpenRequest or Claim) || record.bGet || !CanAct(gm)) return;
            var obj = manager.GetObjectBehavior(id);
            if (!Ready(obj) || !NearGuest(obj)) return;
            if (kind == OpenRequest)
            {
                var hostAnim = gm.GetPlayerCtrl()?.Character?.Character?.AnimState?.mCurrentAnimData?.AnimData?.AnimName;
                if (!FreeChest(record.Category) || hostAnim?.Contains("OpTre") == true || opening.Contains(id) || opened.ContainsKey(id)) return;
                bool animation = obj.OnAnimEvPlayAnimAction();
                bool drops = obj.OnAnimEvTargetAction();
                if (animation || drops) opening.Add(id);
                Plugin.L.LogInfo($"[chest] Approved guest open {id}, animation={animation}, drops={drops}");
                return;
            }
            if (ownerPending.Contains(id) || awards.ContainsKey(id) || !ItemId(obj, out var localId) || item != localId) return;
            var award = new Award(localId, true);
            awards.Add(id, award);
            HidePickup(obj, record);
            PublishAward(id, award);
            Plugin.L.LogInfo("[loot] Host awarded " + id + " to guest");
        }

        static void ReceiveGuest(IntKey128 id, PlacementObjectManager.PlacementObjData record, byte kind,
            IntKey128 item, byte index)
        {
            if (kind is HostAward or GuestAward)
            {
                if (!item.IsValid() || record.Category is not (PlecementCategory.Ally or PlecementCategory.Accessory or PlecementCategory.Item)) return;
                awards.TryAdd(id, new Award(item, kind == GuestAward));
                requests.Remove(id);
                return;
            }
            if (kind is not (Open or Item or ItemValue) || !FreeChest(record.Category) || record.bGet ||
                (kind == Open ? index > MaxContents : index >= MaxContents)) return;
            if (!opened.TryGetValue(id, out var contents)) opened.Add(id, contents = new Contents());
            if (kind == Open)
            {
                contents.Count = index;
                requests.Remove(id);
            }
            else if (kind == Item && item.IsValid())
            {
                contents.Items[index].Id = item;
                contents.HaveIds |= 1u << index;
            }
            else if (kind == ItemValue && item.Value0 <= uint.MaxValue && item.Value1 <= uint.MaxValue)
            {
                contents.Items[index].LotType = unchecked((int)item.Value0);
                contents.Items[index].Val = unchecked((int)item.Value1);
                contents.HaveValues |= 1u << index;
            }
        }

        static void ApplyGuest(GameManager gm, PlacementObjectManager manager,
            Il2CppSystem.Collections.Generic.Dictionary<IntKey128, PlacementObjectManager.PlacementObjData> records)
        {
            if (!CanAct(gm)) return;
            foreach (var entry in opened)
            {
                var id = entry.Key;
                var chest = entry.Value;
                if (!chest.Complete || applied.Contains(id) || !records.TryGetValue(id, out var record) || record.bGet) continue;
                var obj = manager.GetObjectBehavior(id);
                if (!Ready(obj)) continue;
                var items = new Il2CppSystem.Collections.Generic.List<PlacementItemData>();
                for (int i = 0; i < chest.Count; i++) items.Add(chest.Items[i]);
                record.Item = items;
                obj.SetItems(items);
                bool animated = obj.OnAnimEvPlayAnimAction();
                bool dropped = obj.OnAnimEvTargetAction();
                if (animated || dropped) applied.Add(id);
                Plugin.L.LogInfo($"[chest] Applied host open {id}, animation={animated}, drops={dropped}, items={chest.Count}");
            }
            foreach (var entry in awards)
            {
                var id = entry.Key;
                var award = entry.Value;
                if (applied.Contains(id) || !records.TryGetValue(id, out var record) || record.bGet) continue;
                var obj = manager.GetObjectBehavior(id);
                if (obj == null || !ItemId(obj, out var item) || item != award.ItemId) continue;
                if (!award.ToGuest) HidePickup(obj, record);
                else
                {
                    if (!Ready(obj) || !pickupActions.TryGetValue(id, out var action) ||
                        action.Actor == null || action.Actor.WasCollected) continue;
                    var param = action.Parameter;
                    replaying = true;
                    bool collected;
                    try { collected = obj.OnAction(action.Actor, ref param); }
                    finally { replaying = false; }
                    if (!collected) continue;
                    applied.Add(id);
                    pickupActions.Remove(id);
                    Plugin.L.LogInfo("[loot] Guest applied host award " + id);
                    break; // The native state machine only accepts one pickup at a time.
                }
                applied.Add(id);
            }
        }

        internal static void Tick(GameManager gm, float now)
        {
            if (!InRoom || now < next) return;
            next = now + .08f;
            try
            {
                var manager = gm?.GetPlacementObjMng();
                var records = manager?.mCurrentMapData?.ObjList;
                var stage = gm?.GetStageMng();
                if (records == null || stage == null) return;
                var key = RoomKey(stage);
                if (scope != key || lobby != SteamLobby.LobbyId)
                {
                    Reset();
                    scope = key;
                    lobby = SteamLobby.LobbyId;
                }
                for (int n = 0; n < 64 && SteamLobby.ReadChest(incoming, out var size, out var sender); n++)
                {
                    var packet = incoming.AsSpan();
                    if (size != Bytes || !SteamLobby.IsPeer(sender) || BinaryPrimitives.ReadUInt64LittleEndian(packet) != lobby ||
                        (BinaryPrimitives.ReadUInt64LittleEndian(packet[8..]) & ScopeMask) != scope) continue;
                    var id = ReadKey(packet[16..]);
                    if (packet[14] == PlaceAt)
                    {
                        if (!SteamLobby.Hosting && id.IsValid()) placeHeard[id] = Time.realtimeSinceStartup;
                        if (!SteamLobby.Hosting && id.IsValid())
                            placeWant[id] = new Vector2(BinaryPrimitives.ReadSingleLittleEndian(packet[32..]), BinaryPrimitives.ReadSingleLittleEndian(packet[36..]));
                        continue;
                    }
                    if (packet[14] is Pop or PopAt)
                    {
                        if (!SteamLobby.Hosting && id.IsValid()) ReceivePop(id, packet[14], packet);
                        continue;
                    }
                    if (!id.IsValid() || !records.TryGetValue(id, out var record) || !Eligible(record)) continue;
                    byte kind = packet[14];
                    var item = ReadKey(packet[32..]);
                    if (SteamLobby.Hosting) ReceiveHost(manager, gm, id, record, kind, item);
                    else ReceiveGuest(id, record, kind, item, packet[15]);
                }

                if (SteamLobby.Hosting)
                {
                    foreach (var entry in records)
                    {
                        var record = entry.Value;
                        if (!Eligible(record)) continue;
                        if (record.bGet && FreeChest(record.Category)) ObserveChest(entry.Key, record);
                        else if (!awards.ContainsKey(entry.Key) && !pickups.ContainsKey(entry.Key) && (record.Item?.Count ?? 0) == 1 &&
                            record.Category is (PlecementCategory.Ally or PlecementCategory.Accessory or PlecementCategory.Item))
                        {
                            var id = record.Item[0].Id;
                            if (id.IsValid()) pickups.Add(entry.Key, new Pickup(id, record));
                        }
                    }
                    // Native pickup marks the record and removes it from ObjList in the same update.
                    foreach (var entry in pickups)
                    {
                        var record = entry.Value.Record;
                        if (awards.ContainsKey(entry.Key) || record.WasCollected || !record.bGet) continue;
                        var award = new Award(entry.Value.ItemId, false);
                        awards.Add(entry.Key, award);
                        ownerPending.Remove(entry.Key);
                        PublishAward(entry.Key, award);
                        Plugin.L.LogInfo("[loot] Host collected " + entry.Key);
                    }
                    bool announceAll = now >= announce;
                    HostPops(manager, records, announceAll);
                    HostPlaces(manager, records, announceAll);
                    if (!announceAll) return;
                    announce = now + 1.5f;
                    foreach (var entry in opened) Publish(entry.Key, entry.Value);
                    foreach (var entry in awards) PublishAward(entry.Key, entry.Value);
                }
                else
                {
                    GuestPops(manager, records);
                    GuestPlaces(manager, records);
                    ApplyGuest(gm, manager, records);
                    foreach (var entry in requests)
                    {
                        if (now > entry.Value.Until) { requests.Remove(entry.Key); continue; }
                        var item = entry.Value.ItemId;
                        Send(item.IsValid() ? Claim : OpenRequest, entry.Key, item);
                    }
                }
            }
            catch (Exception e) { next = now + 1; Plugin.L.LogWarning("[chest] " + e); }
        }
    }
}
