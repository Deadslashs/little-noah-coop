using System;
using BepInEx.Configuration;
using Game;
using HarmonyLib;

namespace NoahCoop
{
    // Shared-world gold, step 1: the town chicken.
    //
    // Both PCs run their own copy of the game, so each copy of the town has its own chicken
    // (TownGoldGetData, 500 gold as a burst of coins). In the shared world there is one
    // chicken: whoever reaches it first claims it, and the gold is split
    // (ShareToPartnerPercent, default 50: 500 -> 250 each). The other copy's chicken then
    // pays nothing.
    //
    // The host referees so the chicken pays out once even if both players reach it at the
    // same moment: the guest's town pickups are held and sent to the host as a claim; the
    // host accepts the first claim (its own or the guest's) and sends the guest its share.
    //
    // Every coin pickup goes through BattleUtil.AddGold(int, bool) (measured), a safe
    // signature for a Harmony prefix. In-run gold is unchanged for now.
    internal static class GoldShare
    {
        enum Claimer { None, Host, Guest }

        static ConfigEntry<int> sharePercent;
        static bool applyingGift;
        static Claimer townClaim;    // host: who claimed this town visit's chicken
        static long seen, given;     // host: chicken gold the host picked up, and the part given
        static int pendingGift;      // host: guest share not sent yet (coin bursts are batched)
        static int pendingClaim;     // guest: town gold held for the host to referee
        static uint sendSeq, lastSeq, lastClaimSeq;
        static float nextFlush;
        static bool wasInTown;

        internal static void Init(ConfigFile cfg) =>
            sharePercent = cfg.Bind("Gold", "ShareToPartnerPercent", 50,
                "Shared-world gold: percent of the town chicken's gold that goes to the player who did not pick it up.");

        static int Pct => Math.Clamp(sharePercent.Value, 0, 100);
        static bool Active => SteamLobby.PlayingOnline && !TestPeer.Active;
        static bool InTown => SessionSync.LocalPhase == SessionSync.Phase.Hub;
        static bool InRun => SessionSync.LocalPhase == SessionSync.Phase.InRun;

        // ---------- in-run coins (step 2) ----------
        // Enemy kills drop coins in both copies. The host's copy is the only coin counter:
        // every coin picked up there is split with the guest; coins the guest picks up in its
        // own copy are visual only. So the guest's Noah can collect coins in the host's copy,
        // the coin collector's position alternates between both Noahs when they are apart.
        static long runSeen, runGiven, claimSeen, claimHost;
        static int ignoredOnGuest; static float nextIgnoredLog;

        static bool RunPickup(ref int amount)
        {
            if (!SteamLobby.Hosting)
            {
                ignoredOnGuest += amount;
                float now = UnityEngine.Time.realtimeSinceStartup;
                if (now >= nextIgnoredLog) { PhaseProbe.Write("gold", $"coins picked up on the guest are visual only ({ignoredOnGuest} so far; the host counts)"); nextIgnoredLog = now + 10; }
                return false;
            }
            runSeen += amount;
            long target = runSeen * Pct / 100;
            int give = (int)(target - runGiven);
            runGiven = target;
            if (give > 0) { pendingGift += give; amount -= give; }
            return amount > 0;
        }

        [HarmonyPostfix, HarmonyPatch(typeof(PlayerCharaData), nameof(PlayerCharaData.Game_Gameplay_ItemParticleManager_Game_Gameplay_CoinParticleManager__IGatherer_GetPosition))]
        static void AfterGatherPosition(ref UnityEngine.Vector3 __0, float __1)
        {
            try
            {
                if (!Active || !SteamLobby.Hosting || !InRun || (UnityEngine.Time.frameCount & 1) == 0) return;
                var p2 = SecondPlayer.P2Chara;
                var me = SecondPlayer.Gm?.GetPlayerCtrl()?.Character;
                if (p2 == null || me == null || p2.WasCollected || !p2.gameObject.activeInHierarchy) return;
                var offset = __0 - me.transform.position;
                var there = p2.transform.position + offset;
                float reach = UnityEngine.Mathf.Max(__1, 1f) * 2f;
                if ((there - __0).sqrMagnitude < reach * reach) return;   // together: one collector is enough
                __0 = there;
            }
            catch { }
        }

        [HarmonyPrefix, HarmonyPatch(typeof(BattleUtil), nameof(BattleUtil.AddGold))]
        static bool BeforeAddGold(ref int __0, bool __1)
        {
            try
            {
                if (applyingGift || !Active || __0 <= 0) return true;
                if (InRun && __1) return RunPickup(ref __0);
                if (!InTown) return true;
                if (!SteamLobby.Hosting)
                {
                    // Held until the host referees it.
                    pendingClaim += __0;
                    return false;
                }
                if (townClaim == Claimer.Guest)
                {
                    PhaseProbe.Write("gold", $"ignored {__0} chicken gold on the host (the guest claimed the chicken)");
                    return false;
                }
                if (townClaim == Claimer.None) { townClaim = Claimer.Host; PhaseProbe.Write("gold", "host claimed the chicken"); }
                seen += __0;
                long target = seen * Pct / 100;
                int give = (int)(target - given);
                given = target;
                if (give <= 0) return true;
                pendingGift += give;
                __0 -= give;
                return __0 > 0;
            }
            catch (Exception e) { Plugin.L.LogWarning("[gold] " + e.Message); return true; }
        }

        internal static void Tick()
        {
            if (!Active) return;
            bool inTown = InTown;
            // A new town visit means a fresh chicken.
            if (inTown && !wasInTown) { townClaim = Claimer.None; seen = given = claimSeen = claimHost = 0; }
            wasInTown = inTown;

            int pending = SteamLobby.Hosting ? pendingGift : pendingClaim;
            if (pending <= 0) return;
            float now = UnityEngine.Time.realtimeSinceStartup;
            if (nextFlush == 0) { nextFlush = now + .5f; return; }
            if (now < nextFlush) return;
            nextFlush = 0;
            if (SteamLobby.Hosting)
            {
                pendingGift = 0;
                SessionSync.SendGold(pending, ++sendSeq);
                PhaseProbe.Write("gold", $"gave {pending} gold to the guest (share {Pct}%, seq {sendSeq})");
            }
            else
            {
                pendingClaim = 0;
                SessionSync.SendGoldClaim(pending, ++sendSeq);
                PhaseProbe.Write("gold", $"picked up {pending} chicken gold; asked the host to referee (seq {sendSeq})");
            }
        }

        // Host: the guest picked up chicken gold in its copy of the town.
        internal static void OnGuestClaim(int amount, uint seq)
        {
            if (seq <= lastClaimSeq || amount <= 0 || amount > 1_000_000) return;
            lastClaimSeq = seq;
            if (townClaim == Claimer.Host)
            {
                PhaseProbe.Write("gold", $"rejected the guest's {amount} chicken gold (the host claimed the chicken first)");
                return;
            }
            townClaim = Claimer.Guest;
            claimSeen += amount;
            long hostTarget = claimSeen * Pct / 100;
            int hostShare = (int)(hostTarget - claimHost);
            claimHost = hostTarget;
            int guestShare = amount - hostShare;
            PhaseProbe.Write("gold", $"guest claimed the chicken: {amount} -> guest {guestShare}, host {hostShare}");
            if (hostShare > 0) Credit(hostShare);
            if (guestShare > 0) SessionSync.SendGold(guestShare, ++sendSeq);
        }

        // Guest: gold the host assigned to us.
        internal static void Receive(int amount, uint seq)
        {
            if (seq <= lastSeq || amount <= 0 || amount > 1_000_000) return;
            lastSeq = seq;
            Credit(amount);
            PhaseProbe.Write("gold", $"received {amount} gold from the host (seq {seq})");
        }

        static void Credit(int amount)
        {
            applyingGift = true;
            try { BattleUtil.AddGold(amount, true); }
            finally { applyingGift = false; }
        }

        internal static void Reset()
        {
            townClaim = Claimer.None; seen = given = 0; runSeen = runGiven = claimSeen = claimHost = 0; ignoredOnGuest = 0; pendingGift = pendingClaim = 0;
            sendSeq = lastSeq = lastClaimSeq = 0; nextFlush = 0; wasInTown = false;
        }
    }
}
