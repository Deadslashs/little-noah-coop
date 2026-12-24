using System;
using System.Buffers.Binary;
using BepInEx.Configuration;
using Game;
using GR;
using UnityEngine;

namespace NoahCoop
{
    // Destination keys are transmitted as their two native 64-bit values; no host save is imported.
    internal struct RoomAddress
    {
        internal IntKey128 Dungeon, Stage, List, Map, Key;
        internal int Seed, Index, Select;
        internal const int Size = 92;

        internal static RoomAddress Get(StageManager s) => new RoomAddress {
            Dungeon = s.GetDungeonId(), Stage = s.GetStageId(), List = s.GetStageListId(),
            Map = s.GetCurrentMapId(), Key = s.GetCurrentMapKey(), Seed = s.GetDungeonSeed(),
            Index = s.mStageIdx, Select = s.mStageSelectIdx
        };

        static void Put(Span<byte> b, IntKey128 k)
        {
            BinaryPrimitives.WriteUInt64LittleEndian(b, k.Value0);
            BinaryPrimitives.WriteUInt64LittleEndian(b[8..], k.Value1);
        }
        static IntKey128 ReadKey(ReadOnlySpan<byte> b) => new IntKey128 {
            Value0 = BinaryPrimitives.ReadUInt64LittleEndian(b), Value1 = BinaryPrimitives.ReadUInt64LittleEndian(b[8..])
        };
        internal void Write(Span<byte> b)
        {
            Put(b, Dungeon); Put(b[16..], Stage); Put(b[32..], List); Put(b[48..], Map); Put(b[64..], Key);
            BinaryPrimitives.WriteInt32LittleEndian(b[80..], Seed);
            BinaryPrimitives.WriteInt32LittleEndian(b[84..], Index);
            BinaryPrimitives.WriteInt32LittleEndian(b[88..], Select);
        }
        internal static RoomAddress Read(ReadOnlySpan<byte> b) => new RoomAddress {
            Dungeon = ReadKey(b), Stage = ReadKey(b[16..]), List = ReadKey(b[32..]), Map = ReadKey(b[48..]), Key = ReadKey(b[64..]),
            Seed = BinaryPrimitives.ReadInt32LittleEndian(b[80..]), Index = BinaryPrimitives.ReadInt32LittleEndian(b[84..]),
            Select = BinaryPrimitives.ReadInt32LittleEndian(b[88..])
        };
        internal bool SameRoom(RoomAddress b) => Stage == b.Stage && Map == b.Map && Key == b.Key &&
            Dungeon == b.Dungeon && (!Dungeon.IsValid() || Seed == b.Seed);
    }

    internal static class GuestEntry
    {
        static ConfigEntry<ulong> guestSave;
        static bool startedTitle, choseSlot, choseDifficulty, newSlot;
        static float nextCheck, deadline;
        static RoomAddress pending;
        static readonly System.Collections.Generic.HashSet<string> transfers = new();
        static float stableAfter, hostRoomSince;
        // True while the mod itself starts the guest's run to follow the host (see WorldSync.RoomAuthority).
        internal static bool OwnTransfer;
        internal static bool InTransition(GameManager gm) =>
            gm == null || gm.IsLoading() || gm.IsFadeMoving() || gm.IsEventState() ||
            MovieManager.GetCurrent()?.IsPlaying() == true ||
            gm.GetPlayerCtrl()?.Character?.Character?.ForceCutsceneMode == true;
        internal static void Init(ConfigFile cfg) =>
            guestSave = cfg.Bind("Guest", "GuestSaveID", 0UL, "Save ID created by the launcher for guest play.");
        internal static void Reset()
        {
            startedTitle = choseSlot = choseDifficulty = newSlot = false;
            nextCheck = deadline = 0;
            transfers.Clear();
            stableAfter = 0;
        }
        static T OpenMenu<T>() where T : BaseMenu
        {
            var menu = UnityEngine.Object.FindObjectOfType<T>();
            return menu != null && menu.state == BaseMenu.State.Opened ? menu : null;
        }
        static string StartGuest()
        {
            var title = OpenMenu<TitleMenu>();
            if (title != null && !startedTitle)
            {
                startedTitle = true; title.OnClickStart();
                return "Opening guest profile...";
            }
            var load = OpenMenu<LoadMenu>();
            if (load != null && !choseSlot && load.mState == LoadMenu.LoadState.None)
            {
                var system = GameMain.GetCurrent()?.GetGameStatus()?.SystemDataStatus;
                if (system == null || system.Header == null) return "Waiting for save headers...";
                LoadMenuSlot empty = null, match = null;
                foreach (var slot in load.Slot)
                {
                    if (slot == null || slot.SlotIdx < 0 || slot.SlotIdx >= system.Header.Length) continue;
                    var header = system.Header[slot.SlotIdx];
                    if (!header.bLoaded) return "Waiting for save headers...";
                    if (system.IsNoFileHeader(slot.SlotIdx) && !slot.IsExistData() && !slot.IsErrorData()) empty ??= slot;
                    if (guestSave.Value != 0 && system.IsLoadSuccessHeader(slot.SlotIdx) && header.Header.SaveID == guestSave.Value)
                        match = slot;
                }
                var pick = match ?? empty;
                if (pick == null) return "All slots occupied. Select a profile to join.";
                choseSlot = true; newSlot = match == null;
                load.OnClick(pick);
                return "Starting guest profile...";
            }
            if (choseSlot && !choseDifficulty)
            {
                var difficulty = OpenMenu<DifficultyMenu>();
                if (difficulty != null)
                    foreach (var choice in difficulty.DifficultyMenuElements)
                        if (choice != null && choice.GetDifficulty() == Difficulty.Normal)
                        {
                            choseDifficulty = true; difficulty.OnClick(choice); break;
                        }
            }
            return "Loading guest session...";
        }

        // Starting Lilliputs: each run's first room has a summon gate; walking into it grants the
        // save's starting set. If the host leaves that room first, the guest would be carried past
        // the gate and start empty, so the guest goes through its own gate before following.
        static bool gateDone;
        static int gateSeed, gateTries;
        static float gateNext, gateCalmSince;
        static int gateSettledSeed;
        static void WatchGate(RoomAddress local)
        {
            if (local.Seed != gateSeed) { gateSeed = local.Seed; gateDone = false; gateTries = 0; }
            var gate = SmnGateEventObject.Instatnce;
            if (!gateDone && gate != null && gate.IsPlaying())
            {
                gateDone = true;
                Plugin.L.LogInfo("[online] Guest took the starting Lilliputs at the summon gate.");
            }
        }
        static string TakeStartingSet(GameManager gm, float now)
        {
            var gate = SmnGateEventObject.Instatnce;
            if (gateDone) return gate != null && gate.IsPlaying() ? "Taking your starting Lilliputs..." : null;
            if (gate == null || !gate.isActiveAndEnabled || gate.ColObject == null) return null;
            if (gateTries >= 4)
            {
                if (gateTries++ == 4) Plugin.L.LogWarning("[online] Summon gate did not trigger for the guest; following without the starting set.");
                return null;
            }
            // Warping into the stone while the guest's game was still arriving (its intro event
            // starts on the first frames in the room) froze the guest's game for good. Warp only
            // once the guest has been in normal play, free to move, for a while.
            bool settled = gm.mState.state == GameStateType.Main && gm.IsFreePlay() && !gm.IsLoading() &&
                           !gm.GetStateTarget().IsReserve();
            if (!settled || gateSeed != gateSettledSeed) { gateSettledSeed = gateSeed; gateCalmSince = now; }
            if (!settled || now - gateCalmSince < 2.5f) return "Taking your starting Lilliputs...";
            if (now >= gateNext)
            {
                var ctrl = gm.GetPlayerCtrl(); var me = ctrl?.Character;
                if (ctrl == null || me == null) return null;
                gateTries++; gateNext = now + 3f;
                var at = gate.ColObject.transform.position;
                Plugin.L.LogInfo($"[online] Guest walking into the summon gate before following (try {gateTries}).");
                ctrl.Warp(new Vector3(at.x, at.y, me.transform.position.z), true);
            }
            return "Taking your starting Lilliputs...";
        }

        // The host just left the room it shares with us: take the same exit now, so both games
        // fade out and load the next room (or stage) together. Follow() remains the fallback.
        internal static void LeaveWithHost(byte[] packet)
        {
            try
            {
                var gm = SecondPlayer.Gm;
                if (gm == null || gm.WasCollected || !gm.IsGameStarted() || gm.IsLoading()) return;
                var b = (ReadOnlySpan<byte>)packet;
                var here = RoomAddress.Get(gm.GetStageMng());
                var fromKey = ChestSync.ReadKey(b[28..]); var fromMap = ChestSync.ReadKey(b[96..]);
                if (here.Map != fromMap || here.Key != fromKey)
                {
                    Plugin.L.LogInfo("[online] Host left another room; following the usual way.");
                    return;
                }
                var type = (StateTargetType)b[44];
                byte flags = b[45];
                var id = ChestSync.ReadKey(b[48..]);
                float now = Time.realtimeSinceStartup;
                OwnTransfer = true;
                try
                {
                    if (type == StateTargetType.NextStage)
                        GameUtility.ReserveNextStage(BinaryPrimitives.ReadInt32LittleEndian(b[92..]), (flags & 4) != 0);
                    else if (type == StateTargetType.MapJump)
                    {
                        var warp = ChestSync.ReadKey(b[64..]);
                        var pos = new Vector3(BinaryPrimitives.ReadSingleLittleEndian(b[80..]), BinaryPrimitives.ReadSingleLittleEndian(b[84..]), BinaryPrimitives.ReadSingleLittleEndian(b[88..]));
                        var way = (ActionWay)b[46];
                        bool byKey = (flags & 1) != 0, byPos = (flags & 2) != 0;
                        if (byKey && byPos) GameUtility.ReserveStageMapJump(id, pos, way, default);
                        else if (byKey) GameUtility.ReserveStageMapJump(id, warp, default);
                        else if (byPos) GameUtility.ReserveMapJump(id, pos, way);
                        else GameUtility.ReserveMapJump(id, warp);
                    }
                    else return;
                }
                finally { OwnTransfer = false; }
                // Arriving with the host: no follow transfer for this move.
                stableAfter = now + 2f;
                Plugin.L.LogInfo($"[online] Leaving with the host: {type} {id}");
            }
            catch (Exception e) { Plugin.L.LogWarning("[online] Could not leave with the host: " + e.Message); }
        }

        internal static string Follow(GameManager gm, RoomAddress local, RoomAddress host, Vector2 pos, bool playable)
        {
            float now = Time.realtimeSinceStartup;
            if (playable) WatchGate(local);
            if (now < nextCheck) return null;
            nextCheck = now + .5f;
            if (!playable) { stableAfter = now + 1.5f; return StartGuest(); }
            if (newSlot)
            {
                var saves = SaveDataManager.GetCurrent();
                if (saves != null && saves.mSaveID != 0) { guestSave.Value = saves.mSaveID; newSlot = false; }
            }
            if (InTransition(gm)) { stableAfter = now + 1.5f; return "Waiting for guest intro or room transition..."; }
            if (now < stableAfter) return "Waiting for guest room to settle...";
            // Shared world: the run's starting Lilliputs are handed out together, so the guest
            // takes its own gate as soon as it is in the first room with the host.
            if (local.SameRoom(host)) { transfers.Clear(); return TakeStartingSet(gm, now); }
            if (!gm.IsGameStarted() || gm.IsLoading() || gm.GetStateTarget().IsReserve()) return "Loading host room...";
            var db = GameDataManager.GetCurrent();
            if (db == null || !host.Map.IsValid() || db.MapData.Find(host.Map) == null ||
                host.Index < -1 || host.Index > 128 || host.Select < -1 || host.Select > 128)
                return "Host room is unavailable in this game build.";
            var stage = gm.GetStageMng();
            var list = host.List.IsValid() ? db.StageListData.Find(host.List) : null;
            string action;
            if (host.Dungeon.IsValid() && (host.Dungeon != local.Dungeon || host.Seed != local.Seed))
                action = "dungeon";
            else if (host.Stage != local.Stage || host.List != local.List) action = "stage";
            else action = "map";
            if (action == "map") { var gateWait = TakeStartingSet(gm, now); if (gateWait != null) return gateWait; }
            if (!pending.SameRoom(host)) { pending = host; transfers.Clear(); hostRoomSince = now; }
            // The host's room address can arrive a moment before its position does: right after
            // a room change the reported position is still the exit spot in the old room, which
            // dropped the guest on the wrong side of the new room (behind a locked door). Follow
            // only once the host has been reported in the new room for half a second.
            if (action == "map" && now - hostRoomSince < .5f) return "Loading host room...";
            if (transfers.Contains(action) && now < deadline) return "Loading host room...";
            if (action != "map" && (list == null || list.DungeonId != host.Dungeon)) return "Waiting for a valid host stage...";
            var position = new Vector3(pos.x + 1.5f, pos.y, 0);
            transfers.Add(action); deadline = now + 8; stableAfter = now + 1.5f;
            Plugin.L.LogInfo($"[online] Guest transfer {action}: {host.Stage}/{host.Map} ({host.Key})");
            if (action == "dungeon")
            {
                OwnTransfer = true;
                try { GameUtility.ReserveDungeon(host.Dungeon, host.Seed); }
                finally { OwnTransfer = false; }
            }
            else if (action == "stage")
            {
                OwnTransfer = true;
                try
                {
                    if (host.Index > local.Index && local.Index >= 0)
                        GameUtility.ReserveNextStage(Math.Max(0, host.Select), false);
                    else
                    {
                        var param = new ReserveEnterStageParam { LoadData = new LoadData { StageIdx = host.Index, StageSelectIdx = host.Select } };
                        GameUtility.ReserveStage(host.List, ref param);
                    }
                }
                finally { OwnTransfer = false; }
            }
            else if (host.Key.IsValid() && stage.GetMapData(host.Key)?.mapId == host.Map)
                GameUtility.ReserveStageMapJump(host.Key, position, ActionWay.Right, default);
            else GameUtility.ReserveMapJump(host.Map, position, ActionWay.Right);
            return "Loading host room...";
        }
    }
}

