using System;
using BepInEx.Configuration;
using Game;
using Game.Core;
using Game.Database;
using GR;
using HarmonyLib;
using UnityEngine;
using UnityEngine.InputSystem;

namespace NoahCoop
{
    internal static class SecondPlayer
    {
        internal static ConfigEntry<string> NoahIdCfg;

        internal static BattleCharaData P2Chara;
        internal static PlayerController P2Ctrl;
        internal static bool UpdatingP2;

        static bool attackHeld;
        static bool moveLogged, jumpLogged;

        internal static Game.GameManager Gm => ProbeBehaviour.Manager;
        internal static bool Active => P2Chara != null && P2Ctrl != null;

        // v0.5.2: during room changes and loads the remote Noah is hidden instead of despawned.
        // While hidden it is parked here, so every other system sees "no P2" exactly as before.
        static BattleCharaData hiddenChara;
        static PlayerController hiddenCtrl;
        internal static bool Hidden => hiddenChara != null;
        static IntKey128? lastGoodId;
        internal static BattleCharaData HiddenChara => hiddenChara;

        internal static void Hide(string why)
        {
            if (!Active) return;
            CompanionBag.ReleaseActors();
            ReleaseRing();
            PlayerLook.HideGauge(P2Chara);
            try { if (!P2Chara.WasCollected) P2Chara.gameObject.SetActive(false); }
            catch (Exception e) { Plugin.L.LogWarning("[p2] Hide failed, despawning: " + e.Message); Despawn("hide failed"); return; }
            hiddenChara = P2Chara; hiddenCtrl = P2Ctrl;
            P2Chara = null; P2Ctrl = null; UpdatingP2 = false;
            Plugin.L.LogInfo($"[p2] Hidden ({why}).");
        }

        static void ReleaseRing()   // Zipper's halo is an object of its own, which would stay behind
        {
            try { if (P2Chara != null && !P2Chara.WasCollected && P2Chara.GetRing() != null) P2Chara.ReleaseRing(); }
            catch (Exception e) { Plugin.L.LogWarning("[p2] ReleaseRing failed: " + e.Message); }
        }

        static bool StillListed(BattleCharaData chara)
        {
            try
            {
                if (chara == null || chara.WasCollected || Gm == null) return false;
                foreach (var kv in Gm.GetActiveList())
                    if (kv.Value != null && kv.Value.Pointer == chara.Pointer) return true;
            }
            catch { }
            return false;
        }

        // Shows the parked Noah again if the game still has it active. Returns false when the
        // game released it during the load; the caller then spawns normally.
        static bool Show()
        {
            var chara = hiddenChara; var ctrl = hiddenCtrl;
            hiddenChara = null; hiddenCtrl = null;
            try
            {
                if (chara == null || chara.WasCollected || Gm == null) { Plugin.L.LogInfo("[p2] Hidden Noah is gone; spawning again."); return false; }
                if (!StillListed(chara)) { Plugin.L.LogInfo("[p2] The game released the hidden Noah during the load; spawning again."); return false; }
                chara.gameObject.SetActive(true);
                P2Chara = chara; P2Ctrl = ctrl;
                Plugin.L.LogInfo("[p2] Shown again (same instance, no respawn).");
                TeleportToP1();
                return true;
            }
            catch (Exception e) { Plugin.L.LogWarning("[p2] Show failed; spawning again: " + e.Message); return false; }
        }

        internal static void Init(ConfigFile cfg)
        {
            NoahIdCfg = cfg.Bind("SecondPlayer", "CharacterId", "ChrNoa0",
                "Character id used for player 2 (seen in the log as ActivateChara id=...).");
        }

        // ---------- P2 input state ----------

        // Test controls for P2 (keyboard, or a second gamepad if one is connected):
        //   move: I J K L   jump: U   attack: O   dash: H   skill 1/2: Y / P
        static PlayerController.InputCtrl ReadTestInput()
        {
            var kb = Keyboard.current;
            Vector2 axis = Vector2.zero;
            bool jump = false, atk = false, dash = false, sp1 = false, sp2 = false;
            if (kb != null)
            {
                if (kb.jKey.isPressed) axis.x -= 1f;
                if (kb.lKey.isPressed) axis.x += 1f;
                if (kb.iKey.isPressed) axis.y += 1f;
                if (kb.kKey.isPressed) axis.y -= 1f;
                jump = kb.uKey.isPressed; atk = kb.oKey.isPressed; dash = kb.hKey.isPressed;
                sp1 = kb.yKey.isPressed; sp2 = kb.pKey.isPressed;
            }
            if (Gamepad.all.Count > 1)
            {
                var pad = Gamepad.all[1];
                var s = pad.leftStick.ReadValue();
                if (s.sqrMagnitude > 0.04f) axis = s;
                jump |= pad.buttonSouth.isPressed; atk |= pad.buttonWest.isPressed;
                dash |= pad.rightShoulder.isPressed; sp1 |= pad.buttonNorth.isPressed; sp2 |= pad.buttonEast.isPressed;
            }
            var key = PlayerController.InputCtrl.CrossKey.None;
            if (Mathf.Abs(axis.x) > Mathf.Abs(axis.y))
                key = axis.x > 0 ? PlayerController.InputCtrl.CrossKey.Right : PlayerController.InputCtrl.CrossKey.Left;
            else if (axis.y != 0)
                key = axis.y > 0 ? PlayerController.InputCtrl.CrossKey.Up : PlayerController.InputCtrl.CrossKey.Down;

            var input = new PlayerController.InputCtrl
            {
                horizontal = axis.x, vertical = axis.y, key = key,
                jump = jump, dush = dash, atk = atk && !attackHeld, atk_on = atk,
                atk_unique1 = sp1, atk_unique2 = sp2
            };
            attackHeld = atk;
            return input;
        }

        // Only we update P2's controller (inside the flag). Skip any other caller.
        [HarmonyPrefix, HarmonyPatch(typeof(PlayerController), nameof(PlayerController.Update))]
        static bool PlayerControllerUpdatePrefix(PlayerController __instance)
        {
            if (P2Ctrl == null || UpdatingP2) return true;
            return __instance.Pointer != P2Ctrl.Pointer;
        }

        [HarmonyPrefix,HarmonyPatch(typeof(BattleMenu),nameof(BattleMenu.UseAllySlot))]
        static bool HostUse() => !CompanionBag.Controlling;
        [HarmonyPrefix,HarmonyPatch(typeof(BattleMenu),nameof(BattleMenu.RestartAllySlot))]
        static bool HostRestart() => !CompanionBag.Controlling;
        [HarmonyPrefix,HarmonyPatch(typeof(BattleMenu),nameof(BattleMenu.DisableAllySlot))]
        static bool HostDisable() => !CompanionBag.Controlling;

        // A new run invalidates the old P2.
        [HarmonyPrefix, HarmonyPatch(typeof(Game.GameManager), nameof(Game.GameManager.CreatePlayer))]
        static void CreatePlayerPrefix() => Despawn("new player created");

        // ---------- spawn / despawn ----------

        // Capture the manager after initialization. The native per-frame hook crashes during argument conversion.
        internal static CharacterManager Cm;

        [HarmonyPostfix, HarmonyPatch(typeof(CharacterManager), nameof(CharacterManager.Initialize))]
        static void CaptureCharacterManager(CharacterManager __instance)
        {
            if (Cm == null || Cm.Pointer != __instance.Pointer)
            {
                Cm = __instance;
                Plugin.L.LogInfo("[p2] Captured CharacterManager.");
            }
        }

        static bool IsUsable(BattleCharaData c, BattleCharaData p1) =>
            c != null && (p1 == null || c.Pointer != p1.Pointer);

        // Logs everything the game currently knows about, to see what each spawn route produced.
        static void DumpCharacterLists(BattleCharaData p1)
        {
            try
            {
                var active = Gm.GetActiveList();
                Plugin.L.LogInfo($"[p2]   GameManager active list: {active.Count} entries");
                foreach (var kv in active)
                {
                    var c = kv.Value;
                    if (c == null) continue;
                    Plugin.L.LogInfo($"[p2]     '{c.gameObject.name}' type={c.BuildCharaType} active={c.gameObject.activeSelf} isP1={(p1 != null && c.Pointer == p1.Pointer)}");
                }
                if (Cm != null)
                {
                    var list = Cm.mList;
                    Plugin.L.LogInfo($"[p2]   CharacterManager list: {(list == null ? -1 : list.Count)} entries, resources: {(Cm.mReslist == null ? -1 : Cm.mReslist.Count)}");
                }
            }
            catch (Exception e) { Plugin.L.LogWarning("[p2]   list dump failed: " + e.Message); }
        }

        // Look for a Noah-like character that isn't P1 (same prefab name prefix).
        static BattleCharaData FindOtherNoah(BattleCharaData p1)
        {
            string prefix = p1 != null ? p1.gameObject.name.Replace("(Clone)", "") : "Pfb_ChrNoa";
            var active = Gm.GetActiveList();
            foreach (var kv in active)
            {
                var c = kv.Value;
                if (IsUsable(c, p1) && c.gameObject.name.StartsWith(prefix)) return c;
            }
            if (Cm?.mList != null)
            {
                foreach (var kv in Cm.mList)
                {
                    var c = kv.Value?.BtlChara;
                    if (IsUsable(c, p1) && c.gameObject.name.StartsWith(prefix)) return c;
                }
            }
            return null;
        }

        // wanted: a character whose model is loaded (PlayerLook); without it, the local skin as in the prototype.
        internal static void Spawn(BattleCharaData.CharaType type, IntKey128? wanted = null)
        {
            if (SkinChangeBlocksSpawn()) return;
            if (Hidden && Show()) return;
            if (Active) { Plugin.L.LogInfo("[p2] Already spawned."); return; }
            if (Gm == null) { Plugin.L.LogWarning("[p2] Start a run first."); return; }

            try
            {
                var p1 = Gm.GetPlayerCtrl()?.Character;
                // Reuse the id that worked last time (e.g. the local skin) so a respawn after a load takes route 1 directly.
                var id = wanted ?? lastGoodId ?? new IntKey128(NoahIdCfg.Value);
                Plugin.L.LogInfo($"[p2] Spawning id={id.ToString()} as {type}. Before:");
                DumpCharacterLists(p1);

                BattleCharaData chara = null;

                // Route 1: register the id again, then activate.
                Plugin.L.LogInfo("[p2] Route 1: RegistChara + ActivateChara");
                bool reg = Gm.RegistChara(id);
                Plugin.L.LogInfo($"[p2]   RegistChara -> {reg}");
                var r1 = Gm.ActivateChara(type, id);
                Plugin.L.LogInfo($"[p2]   ActivateChara -> {(r1 == null ? "null" : r1.gameObject.name)}");
                if (IsUsable(r1, p1)) chara = r1;

                // Route 2: the handle-based activation.
                if (chara == null)
                {
                    Plugin.L.LogInfo("[p2] Route 2: ActivateBattleChara");
                    Gm.ActivateBattleChara(type, id);
                    chara = FindOtherNoah(p1);
                    Plugin.L.LogInfo($"[p2]   found -> {(chara == null ? "none" : chara.gameObject.name)}");
                }

                // Route 3: ask CharacterManager to build another instance directly.
                if (chara == null && Cm != null)
                {
                    Plugin.L.LogInfo("[p2] Route 3: CharacterManager.CreateChara");
                    var hdl = Cm.CreateChara(id, true);
                    var data = Cm.FindChara(hdl);
                    var r3 = data?.BtlChara;
                    Plugin.L.LogInfo($"[p2]   CreateChara -> {(r3 == null ? "null" : r3.gameObject.name)}");
                    if (IsUsable(r3, p1)) chara = r3;
                }
                else if (chara == null) Plugin.L.LogWarning("[p2] Route 3 skipped: CharacterManager not captured yet.");

                // The configured id (default ChrNoa0) is not loaded when the local Noah wears another skin.
                // Fall back to the local player's own character id, which is always loaded.
                if (chara == null && p1?.Parameter != null)
                {
                    var own = p1.Parameter.CharaId;
                    if (own.ToString() != id.ToString())
                    {
                        Plugin.L.LogInfo($"[p2] Route 4: local skin id={own.ToString()}");
                        var r4 = Gm.ActivateChara(type, own);
                        if (IsUsable(r4, p1)) chara = r4;
                        if (chara == null) { Gm.ActivateBattleChara(type, own); chara = FindOtherNoah(p1); }
                        if (chara == null && Cm != null) { var r5 = Cm.FindChara(Cm.CreateChara(own, true))?.BtlChara; if (IsUsable(r5, p1)) chara = r5; }
                        Plugin.L.LogInfo($"[p2]   local skin -> {(chara == null ? "none" : chara.gameObject.name)}");
                        if (chara != null) lastGoodId = own;
                    }
                }

                Plugin.L.LogInfo("[p2] After:");
                DumpCharacterLists(p1);

                if (chara == null) { Plugin.L.LogWarning("[p2] No route produced a second Noah."); return; }

                if (!chara.gameObject.activeSelf) chara.gameObject.SetActive(true);
                P2Chara = chara;
                Plugin.L.LogInfo($"[p2] Got '{chara.gameObject.name}', active={chara.gameObject.activeSelf}, pos={chara.transform.position}");

                P2Ctrl = new PlayerController();
                P2Ctrl.Character = chara;
                if (TestPeer.Active || SteamLobby.PlayingOnline || PlayerLink.Active)
                {
                    if (chara.Parameter == null)
                    {
                        var stats = new BattleCharaParameter();
                        if (stats.SetupData(wanted ?? p1.Parameter.CharaId, false, DifficultyEnemyType.None))
                        {
                            stats.RefreshHp();
                            chara.Parameter = stats;
                        }
                        
                    }
                    // ComboData is a value type. Write the initialized copy back to the controller.
                    var combo = P2Ctrl.ComboData;
                    combo.SetChara(chara);
                    P2Ctrl.ComboData = combo;
                    Plugin.L.LogInfo($"[companion] HP {chara.Parameter?.GetHp()}/{chara.Parameter?.GetMaxHp()}, combo bound={P2Ctrl.ComboData.Character?.Pointer == chara.Pointer}");
                }
                if (wanted == null) MatchPlayerSize(p1, chara);   // else MatchHeight: another skin has its own proportions
                Plugin.L.LogInfo("[p2] Second PlayerController created and bound.");
                attackHeld = false;
                moveLogged = jumpLogged = false;

                TeleportToP1();
            }
            catch (Exception e)
            {
                Plugin.L.LogError("[p2] Spawn failed: " + e);
                Despawn("initialization failed");
            }
        }

        static void MatchPlayerSize(BattleCharaData p1, BattleCharaData p2)
        {
            if (p1 == null || p1.Character == null || p2.Character == null) return;
            var source = p1.Character;
            var target = p2.Character;
            float before = Mathf.Abs(p2.transform.lossyScale.y);
            target.SetDataScale(source.DataScale);
            target.SetLocalScale(source.LocalScale);
            target.UpdateScale();

            float expected = Mathf.Abs(p1.transform.lossyScale.y);
            float actual = Mathf.Abs(p2.transform.lossyScale.y);
            if (actual > 0 && expected > 0 && !Mathf.Approximately(actual, expected))
            {
                target.SetLocalScale(target.LocalScale * expected / actual);
                target.UpdateScale();
            }
            p2.UpdateCollisionSize();
            Plugin.L.LogInfo($"[p2] Spawn scale: P1={expected}, P2 before={before}, P2 after={Mathf.Abs(p2.transform.lossyScale.y)}");
        }

        internal static void MatchHeight(BattleCharaData chara, float height)
        {
            float actual = Mathf.Abs(chara.transform.lossyScale.y);
            if (chara.Character == null || actual <= 0 || Mathf.Abs(actual - height) < .005f * height) return;
            chara.Character.SetLocalScale(chara.Character.LocalScale * height / actual);
            chara.Character.UpdateScale();
            Plugin.L.LogInfo($"[p2] Height {actual:F3} -> {Mathf.Abs(chara.transform.lossyScale.y):F3}, wanted {height:F3}");
        }

        internal static void TeleportToP1()
        {
            if (!Active || Gm == null) return;
            try
            {
                var p1 = Gm.GetPlayerCtrl()?.Character;
                if (p1 == null) return;
                var pos = p1.transform.position + new Vector3(1.5f, 0.5f, 0f);
                P2Ctrl.Warp(pos, true);
                Plugin.L.LogInfo($"[p2] Warped P2 next to P1 at {pos}");
            }
            catch (Exception e) { Plugin.L.LogError("[p2] Warp failed: " + e.Message); }
        }

        // The game's skin change unregisters the old skin's characters and binds the new one to the
        // player controller. A remote Noah of the same skin confuses that step (the local player
        // ended up with no character), so remove the remote first; normal sync respawns it after.
        static bool skinChanging;
        // No remote Noah may exist until the game is back in Main with the new player character bound.
        static bool SkinChangeBlocksSpawn()
        {
            if (!skinChanging) return false;
            var gm = Gm;
            if (gm != null && gm.mState?.state == GameStateType.Main && gm.GetPlayerCtrl()?.Character != null)
            {
                skinChanging = false;
                Plugin.L.LogInfo("[p2] Skin change finished; remote Noah may spawn again.");
                return false;
            }
            return true;
        }

        [HarmonyPrefix, HarmonyPatch(typeof(GameStateTarget), nameof(GameStateTarget.Reserve))]
        static void BeforeSkinChange(BaseStateTarget __0)
        {
            try
            {
                if (__0 == null || __0.Type != StateTargetType.ChangeSkin) return;
                if (Active || Hidden) Despawn("local skin change");
                lastGoodId = null;
                skinChanging = true;
            }
            catch (Exception e) { Plugin.L.LogWarning("[p2] Skin-change cleanup failed: " + e.Message); }
        }

        internal static void Despawn(string why)
        {
            if (P2Chara == null && P2Ctrl == null && hiddenChara != null)
            {
                // Fully remove a parked Noah: if the game still lists it, re-enable it so the game
                // deactivates it normally; if the game already released it, just forget it.
                if (StillListed(hiddenChara))
                {
                    P2Chara = hiddenChara; P2Ctrl = hiddenCtrl;
                    try { P2Chara.gameObject.SetActive(true); } catch { }
                }
                else Plugin.L.LogInfo($"[p2] Forgot hidden Noah already released by the game ({why}).");
            }
            hiddenChara = null; hiddenCtrl = null;
            if (P2Chara == null && P2Ctrl == null) return;
            CompanionBag.ReleaseActors();
            ReleaseRing();
            PlayerLook.HideGauge(P2Chara);
            try { if (P2Chara != null && !P2Chara.WasCollected && Gm != null) Gm.DeactiveChara(P2Chara.Hdl, false); }
            catch (Exception e) { Plugin.L.LogWarning("[p2] DeactiveChara failed: " + e.Message); }
            P2Chara = null; P2Ctrl = null; UpdatingP2 = false;
            Plugin.L.LogInfo($"[p2] Despawned ({why}).");
        }

        // ---------- per-frame ----------

        internal static void Tick(PlayerController.InputCtrl? companionInput = null, bool remotePlayback = false)
        {
            if (!Active) return;
            try
            {
                if (P2Chara.WasCollected) { Despawn("character destroyed"); return; }
                var clock = TimeManager.GetCurrent();
                if (clock == null) return;
                var time = clock.UpdateTimeData;
                if (time == null) return;
                float dt = time.GetDeltaTime(TimeCategory.Player);
                if (dt <= 0) return;

                var input = companionInput ?? ReadTestInput();
                if (!moveLogged && input.horizontal != 0)
                {
                    moveLogged = true;
                    Plugin.L.LogInfo($"[p2] First horizontal input {input.horizontal} at {P2Chara.transform.position}");
                }
                if (!jumpLogged && input.jump)
                {
                    jumpLogged = true;
                    Plugin.L.LogInfo($"[p2] First jump input at {P2Chara.transform.position}");
                }
                UpdatingP2 = true;
                try
                {
                    try { P2Ctrl.PlayerCtrl(input, ref time); }
                    catch (Exception ex) when (TestPeer.Active && companionInput.HasValue && input.atk)
                    {
                        Companion.AttackFailed(ex);
                    }
                    P2Ctrl.Update(dt);
                }
                finally { UpdatingP2 = false; }
            }
            catch (Exception e)
            {
                UpdatingP2 = false;
                if (remotePlayback) throw;
                Plugin.L.LogError("[p2] Tick failed, despawning to keep the game safe: " + e);
                Despawn("error");
            }
        }
    }
}



