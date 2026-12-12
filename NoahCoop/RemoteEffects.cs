using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using Game;
using GR;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    internal static class RemoteEffects
    {
        // Only identifiers for locally loaded visual prefabs travel over Steam.
        const int Size = 62;
        static readonly byte[] send = new byte[Size], receive = new byte[Size];
        static readonly Dictionary<int, EffectComponent> assets = new();
        static float nextIndex, nextWarning;
        static bool replaying;

        static void Warn(Exception ex)
        {
            if (Time.realtimeSinceStartup < nextWarning) return;
            nextWarning = Time.realtimeSinceStartup + 5;
            Plugin.L.LogWarning("[online] Remote visual effect: " + ex.Message);
        }

        static readonly List<EffectComponent> pending = new();
        [HarmonyPostfix, HarmonyPatch(typeof(EffectComponent), nameof(EffectComponent.OnEnable))]
        static void Enabled(EffectComponent __instance)
        {
            if (!replaying && !TestPeer.Active && SteamLobby.PlayingOnline && OnlinePlayers.EffectRoom != 0 && pending.Count < 64)
                pending.Add(__instance);
        }
        internal static void Capture()
        {
            try
            {
                var local = SecondPlayer.Gm?.GetPlayerCtrl()?.Character;
                if (local == null || OnlinePlayers.EffectRoom == 0) return;
                foreach (var fx in pending)
                {
                    if (fx == null || fx.WasCollected || !fx.gameObject.activeInHierarchy) continue;
                    var actor = local.transform;
                    string name = fx.gameObject.name.Replace("(Clone)", "").Trim();
                    var offset = fx.transform.position - actor.position;
                    bool owned = fx.transform.IsChildOf(actor) ||
                        (fx.AttachObject != null && fx.AttachObject == local.Character.GetEffectAttachObject());
                    var jump = local.Character.EffectJump;
                    var land = local.Character.EffectGround;
                    if (!owned && !(offset.sqrMagnitude < 4f &&
                        ((jump != null && jump.gameObject.name == name) || (land != null && land.gameObject.name == name)))) continue;
                    var b = send.AsSpan();
                    BinaryPrimitives.WriteUInt64LittleEndian(b,SteamLobby.LobbyId);
                    BinaryPrimitives.WriteUInt32LittleEndian(b[8..],OnlinePlayers.EffectRoom);
                    BinaryPrimitives.WriteInt32LittleEndian(b[12..],Animator.StringToHash(name));
                    Put(b,16,offset.x); Put(b,20,offset.y); Put(b,24,offset.z);
                    var q=fx.transform.rotation;
                    Put(b,28,q.x); Put(b,32,q.y); Put(b,36,q.z); Put(b,40,q.w);
                    b[44..60].Clear();
                    b[60]=0; b[61]=1;
                    SteamLobby.SendEffect(send);
                }
            }
            catch(Exception ex){Warn(ex);}
            finally{pending.Clear();}
        }
        static int lastCommand;
        internal static void Attack(int mask)
        {
            if(mask==0 || TestPeer.Active || !OnlinePlayers.SameEffectRoom(OnlinePlayers.EffectRoom))return;
            Array.Clear(send);
            BinaryPrimitives.WriteUInt64LittleEndian(send,SteamLobby.LobbyId);
            BinaryPrimitives.WriteUInt32LittleEndian(send.AsSpan(8),OnlinePlayers.EffectRoom);
            BinaryPrimitives.WriteInt32LittleEndian(send.AsSpan(12),++lastCommand);
            send[60]=(byte)mask;send[61]=2;
            SteamLobby.SendEffect(send);
        }
        static void Put(Span<byte> b, int index, float value) => BinaryPrimitives.WriteSingleLittleEndian(b[index..], value);
        static float Get(ReadOnlySpan<byte> b, int index) => BinaryPrimitives.ReadSingleLittleEndian(b[index..]);

        static EffectComponent Find(int id)
        {
            if (assets.TryGetValue(id, out var asset) && asset != null) return asset;
            if (Time.realtimeSinceStartup < nextIndex) return null;
            nextIndex = Time.realtimeSinceStartup + 2;
            assets.Clear();
            foreach (var fx in Resources.FindObjectsOfTypeAll<EffectComponent>())
                if (fx != null && !fx.gameObject.scene.IsValid())
                    assets[Animator.StringToHash(fx.gameObject.name)] = fx;
            assets.TryGetValue(id, out asset);
            return asset;
        }

        internal static void Pickup(BattleCharaData actor)
        {
            try
            {
                var fx = Find(Animator.StringToHash("Pfb_Ef_GetSmn00"));
                if (fx == null) return;
                var param = new EffectManager.CreateEffectParam {
                    Position = actor.transform.position, Rotation = Quaternion.identity
                };
                GameMain.GetCurrent()?.GetEffectMng()?.CreateEffect(fx, ref param);
            }
            catch(Exception e) { Warn(e); }
        }

        internal static void Receive()
        {
            for (int i = 0; i < 32 && SteamLobby.ReadEffect(receive, out uint size, out ulong sender); i++)
            {
                var b = receive.AsSpan();
                if (TestPeer.Active || size != Size || b[61] is not (1 or 2) || !SteamLobby.IsPeer(sender) ||
                    BinaryPrimitives.ReadUInt64LittleEndian(b) != SteamLobby.LobbyId ||
                    !OnlinePlayers.SameEffectRoom(BinaryPrimitives.ReadUInt32LittleEndian(b[8..])) || !SecondPlayer.Active) continue;
                try
                {
                    if (b[61]==2) { if(b[60] is 1 or 2 or 4) CompanionBag.QueueAttack(b[60]); continue; }
                    var offset = new Vector3(Get(b,16),Get(b,20),Get(b,24));
                    var q = new Quaternion(Get(b,28),Get(b,32),Get(b,36),Get(b,40));
                    if (!(offset.sqrMagnitude < 4096f)) continue;
                    float length = Quaternion.Dot(q,q);
                    if (length == 0f) q = Quaternion.identity;
                    else if (!(length > .98f && length < 1.02f)) continue;
                    var asset = Find(BinaryPrimitives.ReadInt32LittleEndian(b[12..]));
                    if (asset == null) continue;
                    var actor = SecondPlayer.P2Chara;
                    bool attach = b[60] == 1;
                    var param = new EffectManager.CreateEffectParam {
                        Position = attach ? offset : actor.transform.position + offset, Rotation = q, bAttach = attach,
                        Transform = attach ? actor.transform : null, AttachObject = attach ? actor.Character.GetEffectAttachObject() : null,
                        AttachName = new IntKey128 { Value0 = BinaryPrimitives.ReadUInt64LittleEndian(b[44..]),
                            Value1 = BinaryPrimitives.ReadUInt64LittleEndian(b[52..]) }
                    };
                    replaying = true;
                    GameMain.GetCurrent()?.GetEffectMng()?.CreateEffect(asset, ref param);
                }
                catch (Exception ex) { Warn(ex); }
                finally { replaying = false; }
            }
        }
    }
}

