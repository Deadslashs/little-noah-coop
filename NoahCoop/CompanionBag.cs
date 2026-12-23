using System;
using Game;
using Game.Database;
using GR;
using UnityEngine;

namespace NoahCoop
{
    // Keep P2's inventory and summon state in memory for the current run.
    internal static class CompanionBag
    {
        internal static BattleDataStatus Data;
        internal static bool Controlling { get; private set; }
        static AllyCharaManager allies;
        static AllyParameterManager parameters;
        static IntPtr run;
        static bool dirty, loading;
        static float report;
        static readonly System.Collections.Generic.List<IntKey128> mirrored = new();
        static float pickupUntil;
        static int pickupPhase;
        static bool showEffect;
        static int queuedAttack;
        static float attackExpires, playbackUntil, retryPlayback;

        static void BeginPickup(EnchantmentType kind, IntKey128 id)
        {
            pickupUntil = Time.time + 1.10f;
            pickupPhase = 0;
            var actor = SecondPlayer.P2Chara;
            bool summon = kind == EnchantmentType.Ally;
            showEffect = summon;
            Picking();
            var key = summon ? GameDefinition.Voice_GetSmn : GameDefinition.Voice_GetItem;
            var voice = actor.CharaVoice?.Find(key) ?? actor.Character.mCharaVoice?.Find(key);
            bool played = voice != null && voice.Play(true).IsValid();
            if (played) Plugin.L.LogDebug("[party] P2 pickup voice started");
            else actor.PlayStreamVoice(summon ? StreamVoicePlayTrigger.GetAllay : StreamVoicePlayTrigger.GetAccessory, false, id, default, true);
            var db = GameDataManager.GetCurrent();
            int rarity = summon ? db.BtlAllyData.Find(id).Rarity : db.ItemData.Find(id)?.Rarity ?? 1;
            var sound = GameMain.GetCurrent().GetMenuMng().Setting.GetItemJingle.Find(rarity);
            SoundUtil.PlayMenuSE(sound, 1, false, 0);
            Plugin.L.LogInfo($"[party] P2 pickup {id}: voice={voice?.name ?? "stream"}, played={played}, jingle={sound.GetHash()}, rarity={rarity}");
        }

        internal static bool Owns(BattleCharaData actor)
        {
            if (actor == null) return false;
            if (SecondPlayer.P2Chara?.Pointer == actor.Pointer) return true;
            if (allies?.charaList == null) return false;
            foreach (var entry in allies.charaList)
                if (entry?.Chara?.Pointer == actor.Pointer) return true;
            return false;
        }

        internal static bool Owns(CharacterBehaviour body)
        {
            if (SecondPlayer.P2Chara?.Character?.Pointer == body.Pointer) return true;
            if (allies?.charaList != null) foreach (var entry in allies.charaList) if (entry?.Chara?.Character?.Pointer == body.Pointer) return true;
            return false;
        }
        // Pfb_Ef_ChrBlc0_Atk01_... is an effect of the actors Pfb_ChrBlc0 and Pfb_ChrBlc1.
        internal static bool Makes(string effect, BattleCharaData actor) =>
            actor != null && !actor.WasCollected && actor.gameObject.name.Replace("(Clone)", "").Replace("Pfb_", "").Trim().TrimEnd('0', '1', '2', '3', '4', '5', '6', '7', '8', '9') is { Length: > 3 } model && effect.Contains("_" + model);
        internal static bool Makes(string effect)
        {
            if (allies?.charaList != null) foreach (var entry in allies.charaList) if (entry != null && Makes(effect, entry.Chara)) return true;
            return false;
        }
        // The squared distance to the nearest actor of the other player.
        internal static float Nearest(Vector3 at, BattleCharaData other)
        {
            float d = (at - other.transform.position).sqrMagnitude;
            if (allies?.charaList != null) foreach (var entry in allies.charaList) if (entry?.Chara != null && !entry.Chara.WasCollected && entry.Chara.gameObject.activeInHierarchy) d = Mathf.Min(d, (at - entry.Chara.transform.position).sqrMagnitude);
            return d;
        }

        internal static bool Picking()
        {
            if (pickupUntil <= 0) return false;
            float remaining = pickupUntil - Time.time;
            if (showEffect && remaining <= .87f)
            {
                showEffect = false;
                RemoteEffects.Pickup(SecondPlayer.P2Chara);
            }
            int phase = remaining > .74f ? 1 : remaining > .36f ? 2 : remaining > 0 ? 3 : 4;
            if (phase != pickupPhase)
            {
                pickupPhase = phase;
                string key = phase == 4 ? "stand" : "ChrNoa0_GetSmnBeast0_" +
                    (phase == 1 ? "Str" : phase == 2 ? "Lop" : "End");
                var state = SecondPlayer.P2Chara.Character.AnimState;
                if (state != null && state.mAnimData.ContainsKey(key))
                    state.PlayAnim(key, .04f, default);
                if (phase == 4) pickupUntil = 0;
            }
            return phase != 4;
        }

        internal static void ReleaseActors()
        {
            var old = allies;
            allies = null;
            parameters = null;
            loading = false;
            pickupUntil = 0;
            queuedAttack = 0;
            attackExpires = playbackUntil = retryPlayback = 0;
            try { if (old != null && !old.WasCollected) old.DeleteAlly(); }
            catch (Exception e) { Plugin.L.LogWarning("[party] Release: " + e.Message); }
        }

        internal static void Reset()
        {
            ReleaseActors();
            Data = null;
            run = IntPtr.Zero;
            mirrored.Clear();
        }

        internal static bool CanTake(PlacementObjectBehavior item)
        {
            if (item.mItemList?.Count > 1) return false;
            if (item.mItemList?.Count == 1)
                return item.mItemList[0].ItemType is EnchantmentType.Ally or EnchantmentType.Accessory or EnchantmentType.Crystal;
            return item.Category is PlecementCategory.Ally or PlecementCategory.Accessory;
        }

        internal static bool Take(PlacementObjectBehavior item, PlacementObjectManager.PlacementObjData record)
        {
            if (record == null || record.bGet || !CanTake(item)) return false;
            bool listed = item.mItemList?.Count == 1;
            var kind = listed ? item.mItemList[0].ItemType : item.Category == PlecementCategory.Ally ? EnchantmentType.Ally : EnchantmentType.Accessory;
            var id = listed ? item.mItemList[0].ItemId : item.GetItem();
            if (!id.IsValid()) return false;
            var status = GameMain.GetCurrent().GetGameStatus();
            var host = status.BtlDataStatus;
            if (kind == EnchantmentType.Ally)
            {
                if (GameDataManager.GetCurrent().BtlAllyData.Find(id) == null) return false;
                int before = Data.GetAllyNum(id);
                Data.AddAlly(id);
                if (Data.GetAllyNum(id) <= before) return false;
                bool equipped = Data.SetAllySlot(id);
                dirty = true;
                Plugin.L.LogInfo($"[party] {id}: P1 stock={host.GetAllyNum(id)}, P2 stock={Data.GetAllyNum(id)}, equipped={equipped}");
            }
            else
            {
                var list = kind == EnchantmentType.Accessory ? Data.AccessoryList : Data.CrystalList;
                if (list == null || list.Contains(id)) return false;
                list.Add(id);
                Plugin.L.LogInfo($"[party] P2 stored {kind} {id}");
            }
            record.bGet = true;
            item.SetDisableIntractAction(true);
            item.PlayDeleteAnim();
            try { BeginPickup(kind, id); }
            catch (Exception e) { Plugin.L.LogWarning("[party] Pickup presentation: " + e); }
            return true;
        }

        internal static void Ensure()
        {
            var status = GameMain.GetCurrent().GetGameStatus();
            var host = status.BtlDataStatus;
            var owner = status.Pointer;
            if (Data != null && run == owner) return;
            Reset();
            var data = new BattleDataStatus();
            data.Initialize();
            for (int i=0; i<host.Slot.Length; i++)
                data.SetAllySlotMax((AllySlotType)i, TestPeer.Active ? host.Slot[i].EnableSlotNum : data.Slot[i].Slot.Length);
            Data = data;
            run = owner;
            Plugin.L.LogInfo($"[party] Separate P2 inventory initialized: {Data.Slot.Length} groups");
        }

        internal static void QueueAttack(int mask)
        {
            if ((mask &= 7) == 0 || TestPeer.Active || !SteamLobby.PlayingOnline) return;
            queuedAttack |= mask;
            attackExpires = Time.realtimeSinceStartup + .55f;
        }

        // A mirrored controller only plays attack edges and their native summon animations.
        internal static void Mirror(System.Collections.Generic.IReadOnlyList<IntKey128> ids)
        {
            bool changed = mirrored.Count != ids.Count;
            for (int i=0; !changed && i<ids.Count; i++) changed = ids[i] != mirrored[i];
            if (changed)
            {
                int pending = queuedAttack;
                float expiry = attackExpires;
                Reset();
                if (ids.Count == 0) return;
                Ensure();
                queuedAttack = pending;
                attackExpires = expiry;
                foreach (var id in ids)
                {
                    Data.AddAlly(id);
                    Data.SetAllySlot(id);
                    mirrored.Add(id);
                }
                dirty = true;
            }
            if (ids.Count > 0) Control(null, mirrorPlayback: true);
        }

        // On a server's world the other player's Lilliputs are the game's own, loaded and made by its manager, but only posed
        // (PlayerLook): no decisions, no attacks of their own, no colliders.
        static float nextPose;
        internal static void Pose(System.Collections.Generic.IReadOnlyList<IntKey128> ids)
        {
            bool changed = mirrored.Count != ids.Count;
            for (int i=0; !changed && i<ids.Count; i++) changed = ids[i] != mirrored[i];
            if (changed)
            {
                Reset();
                if (ids.Count == 0) return;
                Ensure();
                foreach (var id in ids) { Data.AddAlly(id); Data.SetAllySlot(id); mirrored.Add(id); }
                dirty = true;
            }
            if (ids.Count == 0) return;
            if (dirty || loading || allies == null) Control(null, pose: true);
            if (loading || Time.realtimeSinceStartup < nextPose) return;
            nextPose = Time.realtimeSinceStartup + .5f;
            for (int i=0; i<ids.Count; i++) if (Actor(i, ids[i]) is { } c) PlayerLink.NoBody(c);
        }

        // The actor of the nth Lilliput in the list. The slots may be others than in that player's game, the order is the same.
        internal static BattleCharaData Actor(int nth, IntKey128 id)
        {
            if (loading || allies?.charaList == null) return null;
            foreach (var entry in allies.charaList)
                if (entry != null && entry.GetSmnId().IsValid() && nth-- == 0)
                    return entry.GetSmnId() == id && entry.Chara != null && !entry.Chara.WasCollected ? entry.Chara : null;
            return null;
        }

        static void PlayMirroredAttack(GameManager gm)
        {
            float now = Time.realtimeSinceStartup;
            if (now > attackExpires) queuedAttack = 0;
            if (loading || now < retryPlayback || gm.mState.state != GameStateType.Main || !gm.IsFreePlay() ||
                (queuedAttack == 0 && (playbackUntil == 0 || now > playbackUntil))) return;
            int attack = queuedAttack;
            queuedAttack = 0;
            if (attack != 0) playbackUntil = now + 1.4f;
            try
            {
                SecondPlayer.Tick(new PlayerController.InputCtrl
                {
                    atk = (attack & 1) != 0, atk_on = (attack & 1) != 0,
                    atk_unique1 = (attack & 2) != 0, atk_unique2 = (attack & 4) != 0
                }, remotePlayback: true);
                if (attack != 0) Plugin.L.LogDebug($"[party] Played remote summon input {attack}");
            }
            catch (Exception e)
            {
                playbackUntil = 0;
                retryPlayback = now + 1;
                Plugin.L.LogWarning("[party] Remote summon playback: " + e.Message);
            }
        }

        internal static void Control(PlayerController.InputCtrl? command, bool mirrorPlayback = false, bool pose = false)
        {
            var gm = SecondPlayer.Gm;
            var status = GameMain.GetCurrent().GetGameStatus();
            var host = status.BtlDataStatus;
            var original = gm.mAllyCharaMng;
            var stats = gm.mAllyParameterManager;
            try
            {
                Controlling = true;
                status.BtlDataStatus = Data;
                bool init = allies == null;
                gm.mAllyCharaMng = allies ??= new AllyCharaManager();
                gm.mAllyParameterManager = parameters ??= new AllyParameterManager();
                if (init)
                {
                    allies.Initialize();
                    allies.SetupPlayer(SecondPlayer.P2Ctrl);
                    dirty = Data.AllyStockList.Count > 0;
                }
                if (dirty)
                {
                    parameters.UpdateParamData();
                    allies.LoadAlly(out _);
                    loading = true;
                    dirty = false;
                    report = Time.time + 1;
                }
                if (loading)
                {
                    allies.LoadUpdate();
                    if (!allies.IsLoading())
                    {
                        allies.UpdateAlly();
                        loading = false;
                    }
                }
                if (report > 0 && Time.time > report)
                {
                    report = 0;
                    foreach (var entry in allies.charaList)
                        if (entry?.Chara != null) Plugin.L.LogInfo($"[party] Native P2 {entry.mSmnId} at {entry.Chara.transform.position}, active={entry.Chara.gameObject.activeInHierarchy}");
                }
                if (command is { } input)
                {
                    if (loading || Data.AllyStockList.Count == 0)
                    {
                        input.atk = input.atk_on = false;
                        
                    }
                    SecondPlayer.Tick(input);
                }
                else if (mirrorPlayback) PlayMirroredAttack(gm);
                if (!pose) allies?.Update(Time.deltaTime);
            }
            finally
            {
                Controlling = false;
                var updated = status.BtlDataStatus;
                status.BtlDataStatus = host;
                Data = updated;
                gm.mAllyCharaMng = original;
                gm.mAllyParameterManager = stats;
            }
        }
    }
}




