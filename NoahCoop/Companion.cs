using System;
using System.Collections.Generic;
using Game;
using Game.Database;
using UnityEngine;

namespace NoahCoop
{
    internal static class Companion
    {
        static float nextScan, nextAttack, nextJump, jumpUntil, stuck, previousX;
        static float firstJump, takeoffHeight, stepBackUntil, secondHeight;
        static bool airJumpPending, checkRise, retryAirJump;
        static Vector2 lastGround, descent;
        static bool haveGround, descending;
        static BattleCharaData enemy;
        static PlacementObjectBehavior loot;
        static readonly HashSet<int> attempted = new();
        static readonly Dictionary<GR.IntKey128, PlacementObjectManager.PlacementObjData> drops = new();
        static readonly HashSet<GR.IntKey128> reserved = new();
        static IntPtr map;
        static GR.IntKey128 lootKey;
        static int lastPlayerClaims = -1, lastReserved = -1;
        static float lootReady;

        internal static void AttackFailed(Exception error)
        {
            nextAttack = float.PositiveInfinity;
            Plugin.L.LogWarning("[companion] Attacks disabled for this encounter: " + error);
        }

        internal static void Reset()
        {
            enemy = null;
            loot = null;
            lootReady = Time.time + .5f;
            nextScan = nextAttack = nextJump = jumpUntil = stuck = 0;
            stepBackUntil = 0;
            airJumpPending = checkRise = retryAirJump = false;
            haveGround = descending = false;
        }

        internal static void EndSession()
        {
            Reset();
            CompanionBag.Reset();
            map = IntPtr.Zero;
            drops.Clear();
            reserved.Clear();
            attempted.Clear();
        }

        // A confirmed non-companion pickup earns one attempt. Reserve it before
        // invoking game code, since the action can immediately trigger a scene event.
        static bool HasPickupTurn()
        {
            int playerClaims = 0;
            foreach (var entry in drops)
                if (!reserved.Contains(entry.Key) && !entry.Value.WasCollected && entry.Value.bGet)
                    playerClaims++;
            if (playerClaims != lastPlayerClaims || reserved.Count != lastReserved)
            {
                Plugin.L.LogInfo($"[companion] Room pickup count: P1 claimed {playerClaims}, P2 reserved {reserved.Count}");
                lastPlayerClaims = playerClaims;
                lastReserved = reserved.Count;
            }
            return playerClaims > reserved.Count;
        }

        static bool Hostile(BattleCharaData c) =>
            c != null && !c.WasCollected && c.gameObject.activeInHierarchy &&
            c.BuildCharaType is BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss &&
            !c.IsDeath() && !c.IsNoTarget();

        static bool Collectible(PlacementObjectBehavior item) =>
            item != null && !item.WasCollected && item.gameObject.activeInHierarchy &&
            item.Category is PlecementCategory.Ally or PlecementCategory.Accessory or PlecementCategory.Item &&
            !item.bDelete && !item.bDeleteAnim && !item.bPopAnimation && !item.bDisableIntractAction &&
            !item.bTargeted && !attempted.Contains(item.GetInstanceID()) && item.IsEnable() &&
            item.IsEnableTarget() && (item.GetTargetType() == TargetType.Inner || item.IsEnableAction());

        static void Scan(GameManager game, Vector2 host, Vector2 position)
        {
            enemy = null;
            loot = null;
            float best = 64;
            foreach (var entry in game.GetActiveList())
            {
                var c = entry.Value;
                if (!Hostile(c)) continue;
                Vector2 point = c.transform.position;
                float distance = (position - point).sqrMagnitude;
                if (distance >= best || (host - point).sqrMagnitude > 49 || Mathf.Abs(point.y - position.y) > 3) continue;
                best = distance;
                enemy = c;
            }
            var manager = game.GetPlacementObjMng();
            var records = manager?.mCurrentMapData?.ObjList;
            if (records == null || manager.BehaviorList == null) return;
            if (map != manager.mCurrentMapData.Pointer)
            {
                map = manager.mCurrentMapData.Pointer;
                drops.Clear();
                reserved.Clear();
                attempted.Clear();
            }
            best = 25;
            foreach (var entry in manager.BehaviorList)
            {
                var item = entry.Value?.Obj;
                if (item == null || item.WasCollected ||
                    item.Category is not (PlecementCategory.Ally or PlecementCategory.Accessory or PlecementCategory.Item) ||
                    !records.TryGetValue(entry.Key, out var data) ||
                    data == null || data.bGet || data.bMission || data.bUseShopOffset) continue;
                drops[entry.Key] = data;
                if (enemy != null || !CompanionBag.CanTake(item) || !Collectible(item) || reserved.Contains(entry.Key)) continue;
                Vector2 point = item.GetTransform().position;
                float distance = (point - position).sqrMagnitude;
                float hostDistance = (host - point).sqrMagnitude;
                if (distance >= best || hostDistance > 36 || Mathf.Abs(point.y-position.y)>2) continue;
                loot = item;
                lootKey = entry.Key;
                best = distance;
            }
            if (drops.Count > 0 && !HasPickupTurn()) loot = null;
        }

        static void Take(PlacementObjectBehavior item)
        {
            attempted.Add(item.GetInstanceID());
            reserved.Add(lootKey);
            if (!CompanionBag.Take(item, drops[lootKey])) reserved.Remove(lootKey);
        }

        internal static void Tick(BattleCharaData local, Vector2 follow)
        {
            var game = SecondPlayer.Gm;
            var other = SecondPlayer.P2Chara;
            if (other == null || other.WasCollected || other.Pointer == local.Pointer ||
                SecondPlayer.P2Ctrl.Pointer == game.GetPlayerCtrl().Pointer || local.IsDeath() || other.IsDeath()) return;
            CompanionBag.Ensure();
            if (CompanionBag.Picking())
            {
                CompanionBag.Control(null);
                return;
            }
            float now = Time.time;
            Vector2 host = local.transform.position;
            Vector2 position = other.transform.position;
            if (haveGround && !descending && host.y < lastGround.y - .35f && position.y > lastGround.y - .4f)
            {
                descent = lastGround;
                descending = true;
            }
            if (local.Character.IsGround())
            {
                lastGround = host;
                haveGround = true;
            }
            if (descending && (position.y < descent.y - .5f || host.y >= descent.y - .15f))
                descending = false;
            if (now >= nextScan)
            {
                nextScan = now + .18f;
                Scan(game, host, position);
            }
            bool fighting = Hostile(enemy);
            if (game.mState.state != GameStateType.Main || !game.IsFreePlay()) lootReady = now + .5f;
            bool picking = !fighting && now >= lootReady && Collectible(loot);
            Vector2 goal = follow;
            if ((goal-host).sqrMagnitude > 9) goal = host;
            if (Mathf.Abs(host.y-position.y) > .65f) goal = host;
            if (descending) goal.x = descent.x;
            if (fighting) goal = enemy.transform.position;
            if (picking) goal = loot.GetTransform().position;
            Vector2 delta = goal - position;
            if (picking && delta.sqrMagnitude < .64f)
            {
                var item = loot;
                loot = null;
                string action = local.Character.AnimState?.mCurrentAnimData?.AnimData?.AnimName;
                if (action?.Contains("GetSmnBeast") != true) Take(item);
                return;
            }
            float stop = fighting ? 1.2f : picking ? .28f : .65f;
            float x = Mathf.Abs(delta.x) > stop ? Mathf.Sign(delta.x) : 0;
            bool inRange = fighting && Mathf.Abs(delta.x) < 1.65f && Mathf.Abs(delta.y) < 1.1f;
            if (inRange && Mathf.Abs(delta.x) > .05f)
                other.Character.SetWay(delta.x > 0 ? ActionWay.Right : ActionWay.Left);
            bool attack = inRange && now >= nextAttack;
            if (attack) nextAttack = now + .53f;
            stuck = x != 0 && Mathf.Abs(position.x-previousX) < .001f ? stuck + Time.deltaTime : 0;
            previousX = position.x;
            bool drop = delta.y < -.8f && Mathf.Abs(delta.x) < .7f;
            var body = other.Character;
            bool grounded = body.IsGround();
            if (grounded && now >= nextJump && (drop || delta.y > .65f || (stuck > .25f && delta.y >= -.8f)))
            {
                if (drop) body.RequestThroughFloor();
                if (body.mAirJumpCntMax < local.Character.mAirJumpCntMax)
                    body.SetJumpCnt(local.Character.mAirJumpCntMax);
                firstJump = now;
                takeoffHeight = position.y;
                airJumpPending = !drop;
                jumpUntil = now + .18f;
                nextJump = now + .68f;
            }
            if (airJumpPending && now-firstJump >= .34f)
            {
                airJumpPending = false;
                if (!grounded && !drop && (goal.y > takeoffHeight + 1.4f || stuck > .2f))
                {
                    jumpUntil = now + .17f;
                    checkRise = retryAirJump = true;
                    secondHeight = position.y;
                    SecondPlayer.P2Ctrl.EnableAirAction();
                    Plugin.L.LogInfo($"[companion] Second jump at y={position.y:F2}, goal={goal.y:F2}, allowance={body.mAirJumpCntMax}");
                }
            }
            if (retryAirJump && now-firstJump >= .43f)
            {
                retryAirJump = false;
                if (!grounded && position.y <= secondHeight && body.mAirJumpCnt == 0 && !drop)
                    body.Jump();
            }
            if (checkRise && now-firstJump >= .54f)
            {
                checkRise = false;
                Plugin.L.LogInfo($"[companion] Height after second press: {position.y-takeoffHeight:F2}, air jumps={body.mAirJumpCnt}");
            }
            if (grounded && stuck > 1.35f && !inRange)
            {
                stepBackUntil = now + .22f;
                nextJump = stepBackUntil;
                airJumpPending = false;
                jumpUntil = 0;
                stuck = 0;
            }
            if (now < stepBackUntil) x = -x;
            var key = drop ? PlayerController.InputCtrl.CrossKey.Down :
                x > 0 ? PlayerController.InputCtrl.CrossKey.Right :
                x < 0 ? PlayerController.InputCtrl.CrossKey.Left : PlayerController.InputCtrl.CrossKey.None;
            CompanionBag.Control(new PlayerController.InputCtrl {
                key = key, horizontal = x, vertical = drop ? -1 : 0,
                jump = now < jumpUntil, atk = attack, atk_on = attack
            });
        }
    }
}

