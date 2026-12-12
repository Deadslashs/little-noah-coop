using System;
using System.IO;
using System.Text;
using Game;
using GR;
using HarmonyLib;
using UnityEngine;
using UnityEngine.InputSystem;

namespace NoahCoop
{
    // v0.5.0 phase probe (docs/PERSISTENT-SESSION.md, milestone v0.5.0, questions Q1-Q4).
    // Logging only: it never blocks, reserves or changes anything in the game.
    //
    // Every frame it takes a cheap snapshot of the game's phase (GameState), any reserved
    // transition, the room address, scene, player identity/life and the remote actor, and
    // writes a line only when something changed. Every requested transition is also logged
    // where it enters the game (GameStateTarget.Reserve).
    //
    // Output: "[phase]" lines in BepInEx/LogOutput.log, plus a compact copy in
    // BepInEx/NoahCoop-phase.log (one file per game install, so host and guest copies in
    // a one-PC dual test don't mix). F3 writes a numbered marker line, so a tester can tag
    // moments like "host died" or "back in hub" for later comparison.
    internal static class PhaseProbe
    {
        struct Snap
        {
            public GameStateType State, Pre, Next;
            public bool Reserved, Loading, Fade, Event, Movie, Started, FreePlay, Dead;
            public string ReserveType, Scene, Dungeon, Stage, Map, Key;
            public int Seed;
            public IntPtr Gm, Player, Remote;
            public bool PlayerCollected, RemoteCollected, RemoteHidden;
            public string Role;
            public string Supply;
            public int Gold;
        }

        static Snap last;
        static bool haveLast;
        static StreamWriter file;
        static float t0 = -1f;
        static int marker;

        static float Now => t0 < 0 ? 0 : Time.realtimeSinceStartup - t0;

        internal static void Init()
        {
            try
            {
                string path = Path.Combine(BepInEx.Paths.BepInExRootPath, "NoahCoop-phase.log");
                file = new StreamWriter(path, append: false, Encoding.UTF8) { AutoFlush = true };
                file.WriteLine($"# NoahCoop {Plugin.Version} phase probe, started {DateTime.Now:yyyy-MM-dd HH:mm:ss}");
                file.WriteLine("# time | role | event | details");
            }
            catch (Exception e) { Plugin.L.LogWarning("[phase] Could not open NoahCoop-phase.log: " + e.Message); }
        }

        internal static void Write(string evt, string details)
        {
            if (t0 < 0) t0 = Time.realtimeSinceStartup;
            string role = Role();
            string line = $"{Now,8:F2} | {role,-5} | {evt,-10} | {details}";
            Plugin.L.LogInfo("[phase] " + line);
            try { file?.WriteLine(line); } catch { }
        }

        static string Role() =>
            !SteamLobby.PlayingOnline ? "solo" : SteamLobby.Hosting ? "host" : "guest";

        static string K(IntKey128 k) { try { return k.IsValid() ? k.ToString() : "-"; } catch { return "?"; } }

        // ---------- transition requests (safe signature: one object reference) ----------

        [HarmonyPrefix, HarmonyPatch(typeof(GameStateTarget), nameof(GameStateTarget.Reserve))]
        static void OnReserve(BaseStateTarget __0)
        {
            try
            {
                string type = __0 == null ? "null" : __0.Type.ToString();
                bool together = WorldSync.Together;
                bool wouldBlock = __0 != null && !SteamLobby.Hosting && together &&
                    __0.Type is StateTargetType.MapJump or StateTargetType.NextStage or StateTargetType.EnterStage
                        or StateTargetType.EnterDungeon or StateTargetType.EndDungeon;
                Write("request", $"Reserve({type}) together={together}{(wouldBlock ? " BLOCKED-by-RoomAuthority" : "")}");
            }
            catch (Exception e) { Plugin.L.LogWarning("[phase] Reserve log failed: " + e.Message); }
        }

        // ---------- gold (safe signatures: ints and a bool) ----------

        [HarmonyPrefix, HarmonyPatch(typeof(BattleUtil), nameof(BattleUtil.AddGold))]
        static void OnAddGold(int __0, bool __1)
        {
            try { Write("gold", $"AddGold({__0}, pop={__1}) gold={GameMain.GetCurrent()?.GetGameStatus()?.BtlDataStatus.Gold}"); } catch { }
        }

        [HarmonyPrefix, HarmonyPatch(typeof(BattleUtil), nameof(BattleUtil.UseGold))]
        static void OnUseGold(int __0)
        {
            try { Write("gold", $"UseGold({__0}) gold={GameMain.GetCurrent()?.GetGameStatus()?.BtlDataStatus.Gold}"); } catch { }
        }

        // ---------- per-frame snapshot ----------

        internal static void Tick()
        {
            try
            {
                var kb = Keyboard.current;
                if (kb != null && kb.f3Key.wasPressedThisFrame)
                    Write("MARK", $"#{++marker} (F3)");

                var s = Take();
                if (!haveLast) { Write("start", Describe(s)); last = s; haveLast = true; return; }

                var sb = new StringBuilder();
                Diff(sb, "state", last.State, s.State);
                if (s.State != last.State) sb.Append($" (pre={s.Pre} next={s.Next})");
                Diff(sb, "reserve", last.Reserved ? last.ReserveType : "-", s.Reserved ? s.ReserveType : "-");
                Diff(sb, "loading", last.Loading, s.Loading);
                Diff(sb, "fade", last.Fade, s.Fade);
                Diff(sb, "event", last.Event, s.Event);
                Diff(sb, "movie", last.Movie, s.Movie);
                Diff(sb, "started", last.Started, s.Started);
                Diff(sb, "freeplay", last.FreePlay, s.FreePlay);
                Diff(sb, "scene", last.Scene, s.Scene);
                Diff(sb, "dungeon", last.Dungeon, s.Dungeon);
                Diff(sb, "seed", last.Seed, s.Seed);
                Diff(sb, "stage", last.Stage, s.Stage);
                Diff(sb, "map", last.Map, s.Map);
                Diff(sb, "mapkey", last.Key, s.Key);
                Diff(sb, "dead", last.Dead, s.Dead);
                Diff(sb, "role", last.Role, s.Role);
                Diff(sb, "remoteHidden", last.RemoteHidden, s.RemoteHidden);
                Diff(sb, "supply", last.Supply, s.Supply);
                if (last.Gold != s.Gold) sb.Append($" gold:{last.Gold}->{s.Gold}");
                if (s.Gm != last.Gm) sb.Append($" GameManager={(s.Gm == IntPtr.Zero ? "none" : "NEW")}");
                if (s.Player != last.Player || s.PlayerCollected != last.PlayerCollected)
                    sb.Append($" player={Obj(s.Player, s.PlayerCollected)}(was {Obj(last.Player, last.PlayerCollected)})");
                if (s.Remote != last.Remote || s.RemoteCollected != last.RemoteCollected)
                    sb.Append($" remote={Obj(s.Remote, s.RemoteCollected)}(was {Obj(last.Remote, last.RemoteCollected)})");

                if (sb.Length > 0) Write(Kind(s), sb.ToString().TrimStart());
                last = s;
            }
            catch (Exception e)
            {
                // Never let the probe disturb the game; report once per distinct message.
                if (e.Message != lastError) { lastError = e.Message; Plugin.L.LogWarning("[phase] snapshot failed: " + e.Message); }
            }
        }
        static string lastError;

        static string Kind(Snap s) =>
            s.State != last.State ? "phase" :
            s.Dungeon != last.Dungeon || s.Stage != last.Stage || s.Map != last.Map || s.Key != last.Key || s.Seed != last.Seed ? "room" :
            s.Player != last.Player || s.Remote != last.Remote || s.PlayerCollected != last.PlayerCollected || s.RemoteCollected != last.RemoteCollected ? "actors" :
            "flags";

        static string Obj(IntPtr p, bool collected) => p == IntPtr.Zero ? "none" : collected ? $"{p.ToInt64():X}(destroyed)" : $"{p.ToInt64():X}";

        static void Diff<T>(StringBuilder sb, string name, T a, T b)
        {
            if (!Equals(a, b)) sb.Append($" {name}:{a}->{b}");
        }

        static string Describe(Snap s) =>
            $"state={s.State} reserve={(s.Reserved ? s.ReserveType : "-")} scene={s.Scene} dungeon={s.Dungeon} seed={s.Seed} " +
            $"stage={s.Stage} map={s.Map} player={Obj(s.Player, s.PlayerCollected)} remote={Obj(s.Remote, s.RemoteCollected)}";

        static Snap Take()
        {
            var s = new Snap { Role = Role(), Scene = UnityEngine.SceneManagement.SceneManager.GetActiveScene().name };
            try
            {
                // Run-start supply (starting Lilliputs and D bonus): enabled / paid out / stage list.
                var status = GameMain.GetCurrent()?.GetGameStatus();
                if (status != null) { s.Gold = status.BtlDataStatus.Gold; var d = status.SupplyStatus.SupplyData; s.Supply = $"{(d.bEnableSupply ? "on" : "off")}/{(d.bGet ? "paid" : "unpaid")}/{K(d.StageListId)}"; }
            }
            catch { s.Supply = "?"; }
            var gm = ProbeBehaviour.Manager;
            if (gm == null || gm.WasCollected) { s.Dungeon = s.Stage = s.Map = s.Key = "-"; s.ReserveType = "-"; return s; }

            s.Gm = gm.Pointer;
            var st = gm.mState;
            if (st != null) { s.State = st.state; s.Pre = st.preState; s.Next = st.nextState; }

            var target = gm.GetStateTarget();
            s.Reserved = target != null && target.IsReserve();
            s.ReserveType = s.Reserved ? (target.GetTarget()?.Type.ToString() ?? "?") : "-";

            s.Loading = gm.IsLoading();
            s.Fade = gm.IsFadeMoving();
            s.Event = gm.IsEventState();
            s.Movie = MovieManager.GetCurrent()?.IsPlaying() == true;
            s.Started = gm.IsGameStarted();
            s.FreePlay = gm.IsFreePlay();

            var stage = gm.GetStageMng();
            if (stage != null)
            {
                s.Dungeon = K(stage.GetDungeonId()); s.Stage = K(stage.GetStageId());
                s.Map = K(stage.GetCurrentMapId()); s.Key = K(stage.GetCurrentMapKey());
                s.Seed = stage.GetDungeonSeed();
            }
            else s.Dungeon = s.Stage = s.Map = s.Key = "-";

            var ctrl = gm.GetPlayerCtrl();
            var chara = ctrl?.Character;
            if (chara != null)
            {
                s.Player = chara.Pointer; s.PlayerCollected = chara.WasCollected;
                if (!chara.WasCollected) s.Dead = ctrl.IsDeath();
            }

            var remote = SecondPlayer.P2Chara ?? SecondPlayer.HiddenChara;
            if (remote != null) { s.Remote = remote.Pointer; s.RemoteCollected = remote.WasCollected; }
            s.RemoteHidden = SecondPlayer.Hidden;
            return s;
        }
    }
}
