using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using Game;
using GR;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    // Stable generator IDs identify enemies across two native Unity scenes.
    internal static class WorldSync
    {
        const int Size=72;
        static readonly byte[] output=new byte[Size], input=new byte[Size];
        static readonly Dictionary<IntKey128,uint> revisions=new();
        static readonly Dictionary<IntKey128,int> health=new();
        static readonly Dictionary<IntKey128,IntKey128> actions=new();
        // Keyed by the enemy's chara handle (index and version), not its object: the game reuses a dead
        // enemy's object for a later one, which then has a new handle version.
        static readonly Dictionary<long,IntKey128> ids=new();
        static readonly Dictionary<long,BattleCharaData> byHandle=new();
        static long HandleKey(Game.Core.Handle<CharaTag> h)=>h is null?0:((long)h.index<<32)|(uint)h.version;
        static readonly Dictionary<IntKey128,BattleCharaData> actors=new();
        static readonly Dictionary<int,int> ordinal=new();
        static readonly HashSet<IntKey128> dead=new(), seenAlive=new();
        static float repeat;
        static ulong scope;
        static uint sent;
        static float next, warn, lastState;
        static bool applying;

        internal static void Reset()
        {
            scope=0; next=lastState=0;
            actors.Clear();ordinal.Clear();dead.Clear();seenAlive.Clear();repeat=0;
            revisions.Clear(); health.Clear(); ids.Clear(); actions.Clear();
        }
        internal static bool Together =>!TestPeer.Active && SteamLobby.PlayingOnline && scope!=0 &&
            OnlinePlayers.SameEffectRoom(OnlinePlayers.EffectRoom);
        static void Put(Span<byte> b,IntKey128 k)
        {
            BinaryPrimitives.WriteUInt64LittleEndian(b,k.Value0);
            BinaryPrimitives.WriteUInt64LittleEndian(b[8..],k.Value1);
        }
        static IntKey128 Key(ReadOnlySpan<byte> b)=>new IntKey128 {
            Value0=BinaryPrimitives.ReadUInt64LittleEndian(b),Value1=BinaryPrimitives.ReadUInt64LittleEndian(b[8..])};
        static void Send(IntKey128 id,BattleCharaData c,int value)
        {
            var b=output.AsSpan();
            b.Clear();
            BinaryPrimitives.WriteUInt64LittleEndian(b,SteamLobby.LobbyId);
            BinaryPrimitives.WriteUInt64LittleEndian(b[8..],scope);
            Put(b[16..],id);
            BinaryPrimitives.WriteUInt32LittleEndian(b[32..],++sent);
            BinaryPrimitives.WriteInt32LittleEndian(b[36..],value);
            if(c!=null)
            {
                var p=c.transform.position;
                BinaryPrimitives.WriteSingleLittleEndian(b[40..],p.x);
                BinaryPrimitives.WriteSingleLittleEndian(b[44..],p.y);
                BinaryPrimitives.WriteInt32LittleEndian(b[48..],(int)c.Character.GetCharaWay());
                var act=c.Character.ActionState?.mCurrentData?.Data;
                if(act!=null) {Put(b[52..],act.ActionName);b[68]=(byte)act.ActionType;}
            }
            SteamLobby.SendWorld(output);
        }

        internal static void Hit(BattleCharaData actor,int damage)
        {
            if(applying || SteamLobby.Hosting || !Together || damage<=0 || !ids.TryGetValue(HandleKey(actor.Hdl),out var id))return;
            Send(id,actor,damage);
            Plugin.L.LogInfo($"[world] Guest hit {id} for {damage}");
        }

        static void Apply(BattleCharaData actor,IntKey128 id,int hp)
        {
            if(actor.IsDeath() || actor.Parameter==null) return;
            hp=Math.Clamp(hp,0,actor.Parameter.GetMaxHp());
            if(!health.TryGetValue(id,out int old) || old!=hp)
                Plugin.L.LogInfo($"[world] {id} HP {actor.Parameter.GetHp()} -> {hp}");
            health[id]=hp;
            applying=true;
            try
            {
                if(actor.Parameter.GetHp()!=hp)actor.Parameter.SetHp(hp);
                if(hp==0)
                {
                    actor.OnDead(SteamLobby.Hosting ? SecondPlayer.P2Chara : SecondPlayer.Gm.GetPlayerCtrl().Character);
                    if(!actor.IsDeath()) actor.bDeath=true;
                    // HP 0 and the dead flag alone leave the enemy walking and attacking (it can no
                    // longer be hit). The game's death burst removes it. Apply only runs for a kill
                    // made in the other player's game: the host's kills on the guest's copy, and the
                    // guest's kills on the host's copy.
                    actor.DeadEffect();
                    dead.Add(id);
                }
            }
            finally { applying=false; }
        }

        // Host side of the room rule: during a run the host may change rooms only while every
        // player stands close by, so the guest is never dragged along. If the guest has not been
        // in the host's room for MissingGrace seconds (loading, desync, leaving), the host may go.
        // Close means standing on top of each other: within GatherX sideways and GatherY up or down.
        const float GatherX = 1.5f, GatherY = 1.5f, MissingGrace = 10f;
        static float guestSeenAt;
        internal static bool HostMustWait(out string why)
        {
            why = null;
            if (!SteamLobby.Hosting || !SteamLobby.PlayingOnline || TestPeer.Active ||
                SessionSync.LocalPhase != SessionSync.Phase.InRun) return false;
            var gm = SecondPlayer.Gm; var me = gm?.GetPlayerCtrl()?.Character; var partner = SecondPlayer.P2Chara;
            float now = Time.realtimeSinceStartup;
            bool here = partner != null && OnlinePlayers.SameEffectRoom(OnlinePlayers.EffectRoom);
            if (here) guestSeenAt = now;
            if (me == null) return false;
            if (!here)
            {
                if (now - guestSeenAt > MissingGrace) return false;
                why = "Wait for your partner to arrive!";
                return true;
            }
            if (GameShow.StoneUnfinished())
            {
                why = "Everyone must take the summon stone first!";
                return true;
            }
            var gap = partner.transform.position - me.transform.position;
            if (Mathf.Abs(gap.x) <= GatherX && Mathf.Abs(gap.y) <= GatherY) return false;
            why = "Gather together to move on!";
            return true;
        }

        [HarmonyPrefix,HarmonyPatch(typeof(GameStateTarget),nameof(GameStateTarget.Reserve))]
        static bool RoomAuthority(BaseStateTarget __0)
        {
            if (__0==null) return true;
            if (SteamLobby.Hosting)
            {
                if (__0.Type is not (StateTargetType.MapJump or StateTargetType.NextStage)) return true;
                if (!HostMustWait(out var why))
                {
                    // Both leave in the same moment: tell the guest where the host is going.
                    if (SteamLobby.PlayingOnline && !TestPeer.Active && OnlinePlayers.SameEffectRoom(OnlinePlayers.EffectRoom))
                        try { SessionSync.SendLeave(__0, RoomAddress.Get(SecondPlayer.Gm.GetStageMng())); }
                        catch (Exception e) { Plugin.L.LogWarning("[online] Could not send the room change: " + e.Message); }
                    return true;
                }
                SteamLobby.Notice(why);
                // The guest sees the same banner, so both know why the host cannot leave.
                SessionSync.SendShow(GameShow.Notice, (byte)Array.IndexOf(GameShow.Notices, why));
                Plugin.L.LogInfo("[online] Host room change refused: " + why);
                // Exits sit past the camera's edge, so a host left standing in one is off-screen.
                // Step it back into the room; walking out again once P2 is close goes through.
                var ctrl=SecondPlayer.Gm?.GetPlayerCtrl(); var me=ctrl?.Character;
                if (me?.Character != null)
                {
                    float back = me.Character.GetCharaWay()==ActionWay.Right ? -2.5f : 2.5f;
                    ctrl.Warp(me.transform.position + new Vector3(back,0,0), true);
                }
                return false;
            }
            // Only the host chooses where the run goes. Jumping off the airship's edge in town asks
            // for EnterDungeon; a guest's own jump is refused whenever online (not only when the
            // pair counts as together), and the game returns the guest to the town start. The
            // guest's run starts when the mod follows the host (GuestEntry.OwnTransfer).
            if (__0.Type==StateTargetType.EnterDungeon && SteamLobby.PlayingOnline && !TestPeer.Active && !GuestEntry.OwnTransfer)
            {
                SteamLobby.Notice("Only the host can choose the destination.");
                return false;
            }
            if (!Together || GuestEntry.OwnTransfer) return true;
            return __0.Type is not (StateTargetType.MapJump or StateTargetType.NextStage or StateTargetType.EnterStage or StateTargetType.EnterDungeon or StateTargetType.EndDungeon);
        }

        // Suppress local steering only while authoritative snapshots are arriving.
        [HarmonyPrefix,HarmonyPatch(typeof(EnemyController),nameof(EnemyController.UpdateEnemyThink))]
        static bool Think()=>SteamLobby.Hosting || !Together || lastState==0 || Time.realtimeSinceStartup-lastState>.45f;

        internal static void Tick(GameManager gm,float now)
        {
            if(!OnlinePlayers.SameEffectRoom(OnlinePlayers.EffectRoom) || gm==null) { if(scope!=0)Reset(); return; }
            if(now<next)return;
            next=now+.033f;
            try
            {
                var gen=gm.GetEnemyGenerator()?.mCurrentMapData?.ConfigData?.GenerateList;
                if(gen==null)return;
                Span<byte> room=stackalloc byte[RoomAddress.Size];
                var address=RoomAddress.Get(gm.GetStageMng());
                address.List=default; address.Select=address.Index=0;
                if(!address.Dungeon.IsValid())address.Seed=0;
                address.Write(room);
                ulong key=14695981039346656037UL;
                foreach(byte b in room)key=unchecked((key^b)*1099511628211UL);
                if(key!=scope){Reset();scope=key;Plugin.L.LogInfo($"[world] Room {scope:X}, generator records={gen.Count}");}
                EnemySpawns.Tick(gm,now,scope);
                var active=gm.GetActiveList();
                actors.Clear();
                // The game's own dictionary lookup by handle never matches through the interop
                // layer (every enemy ended up bound by prefab and order), so match index and version.
                byHandle.Clear();
                foreach(var entry in active) if(entry.Value!=null) byHandle[HandleKey(entry.Key)]=entry.Value;
                foreach(var row in gen)
                {
                    var d=row.Value;
                    if(d==null)continue;
                    if(d.bDead)
                    {
                        dead.Add(row.Key);
                        continue;
                    }
                    if(!byHandle.TryGetValue(HandleKey(d.CharaHdl),out var c) || c==null || c.Parameter==null ||
                       c.BuildCharaType is not (BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss))
                    {
                        // Host: an enemy that left the room without dying (one that fell out of the
                        // world is removed, not killed) is gone here, so end it in the guest's game too.
                        if(SteamLobby.Hosting && (seenAlive.Contains(row.Key) || d.State==EnemyGenerator.PopState.End) && dead.Add(row.Key))
                            Plugin.L.LogInfo($"[world] {row.Key} is gone from the host's room without dying (state {d.State}); ending it in the guest's game too.");
                        continue;
                    }
                    seenAlive.Add(row.Key);
                    if(!ids.TryGetValue(HandleKey(c.Hdl),out var was) || was!=row.Key){ ids[HandleKey(c.Hdl)]=row.Key; Plugin.L.LogInfo($"[world] Generator enemy {c.gameObject.name} bound to {row.Key}"); }
                }
                // Event-spawned enemies may have no generator handle. Bind by prefab and spawn order.
                foreach(var entry in active)
                {
                    var actor=entry.Value;
                    if(actor==null || actor.BuildCharaType is not (BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss)
                       || actor.Parameter==null)continue;
                    if(!ids.TryGetValue(HandleKey(actor.Hdl),out var actorId))
                    {
                        int prefab=Animator.StringToHash(actor.gameObject.name);
                        ordinal.TryGetValue(prefab,out int index);
                        ordinal[prefab]=++index;
                        actorId=new IntKey128{Value0=(uint)prefab,Value1=0x7FFF000000000000UL+(uint)index};
                        ids[HandleKey(actor.Hdl)]=actorId;
                        Plugin.L.LogInfo($"[world] Dynamic enemy {actor.gameObject.name} #{index} HP={actor.Parameter.GetHp()}");
                    }
                    actors[actorId]=actor;
                    if(actor.IsDeath()){dead.Add(actorId);continue;}
                    if(SteamLobby.Hosting)Send(actorId,actor,actor.Parameter.GetHp());
                }
                if(SteamLobby.Hosting && now>=repeat)
                {
                    repeat=now+.5f;
                    foreach(var tombstone in dead)Send(tombstone,null,0);
                }
                for(int n=0;n<128 && SteamLobby.ReadWorld(input,out var size,out var peer);n++)
                {
                    var b=input.AsSpan();
                    if(size!=Size || !SteamLobby.IsPeer(peer) || BitConverter.ToUInt64(input)!=SteamLobby.LobbyId ||
                        BitConverter.ToUInt64(input,8)!=scope)continue;
                    var id=Key(b[16..]);
                    uint sequence=BitConverter.ToUInt32(input,32);
                    if(revisions.TryGetValue(id,out uint prev) && unchecked((int)(sequence-prev))<=0)continue;
                    revisions[id]=sequence;
                    if(!actors.TryGetValue(id,out var c) || c==null || c.IsDeath())continue;
                    int value=BitConverter.ToInt32(input,36);
                    Vector2 pos=new(BitConverter.ToSingle(input,40),BitConverter.ToSingle(input,44));
                    if(value<0 || !float.IsFinite(pos.x) || !float.IsFinite(pos.y))continue;
                    if(SteamLobby.Hosting)
                    {
                        // The guest's copy can lag behind the host's by several units, so only check
                        // that the hit enemy is near the guest's Noah. A refused hit left the enemy
                        // alive here while it had already died in the guest's game.
                        if(value==0 || value>100000)continue;
                        if(SecondPlayer.P2Chara==null || (pos-(Vector2)SecondPlayer.P2Chara.transform.position).sqrMagnitude>400)
                        { Plugin.L.LogInfo($"[world] Refused guest hit on {id}: too far from the guest's Noah"); continue; }
                        int hp=Math.Max(0,c.Parameter.GetHp()-value);
                        Apply(c,id,hp);
                        Send(id,hp==0?null:c,hp);
                        continue;
                    }
                    if(!gm.IsFreePlay() || gm.mState.state!=GameStateType.Main)continue;
                    Apply(c,id,value);
                    if(value==0 || c.IsDeath() || (pos-(Vector2)c.transform.position).sqrMagnitude>10000)continue;
                    lastState=now;
                    var body=c.Character;
                    var way=(ActionWay)BitConverter.ToInt32(input,48);
                    if(way is ActionWay.Left or ActionWay.Right)body.SetWay(way);
                    body.SetPosition(pos);
                    var name=Key(b[52..]);
                    var type=(ActionType)b[68];
                    if(!actions.TryGetValue(id,out var previous) || previous!=name)
                    {
                        actions[id]=name;
                        if(name.IsValid() && type is ActionType.Basic or ActionType.Skill &&
                            body.ActionState?.mCurrentData?.Data?.ActionName!=name)
                        {
                            var asset=body.FindActionAsset(name);
                            if(asset!=null)body.RunAction(type,asset,default);
                        }
                    }
                }
            }
            catch(Exception e){if(now>=warn){warn=now+3;Plugin.L.LogWarning("[world] "+e);}}
        }
    }
}


