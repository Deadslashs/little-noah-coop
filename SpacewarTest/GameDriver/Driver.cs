using System;
using System.IO;
using System.Reflection;
using BepInEx;
using BepInEx.Unity.IL2CPP;
using HarmonyLib;
using Game;
using Game.Core;
using UnityEngine;


[BepInPlugin("local.noah.testdriver","Local Noah Test Driver","0.1.0")]
[BepInDependency("noahcoop")]
public class DriverPlugin : BasePlugin
{
    internal static bool IsIsolatedTestCopy()
    {
        var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(BepInEx.Paths.GameRootPath));
        var parent = Directory.GetParent(root);
        return parent != null
            && string.Equals(parent.Name, "Dual", StringComparison.OrdinalIgnoreCase)
            && string.Equals(parent.Parent?.Name, "SpacewarTest", StringComparison.OrdinalIgnoreCase);
    }

    public override void Load(){
        if (!IsIsolatedTestCopy())
        {
            Log.LogWarning("NoahTestDriver disabled outside isolated SpacewarTest\\Dual copies.");
            return;
        }
        var h=new Harmony("local.noah.testdriver");
        if (StoryAudit.Enabled) h.PatchAll(typeof(StoryAudit));
        StoryAudit.EnableBossAudit();
        StageAudit.Enable();
        if (SaveAudit.Enable()) { h.PatchAll(typeof(SaveAudit)); SaveAudit.PatchServer(h); }
        if (FailureAudit.Enable()) h.PatchAll(typeof(FailureAudit));
        if (TutorialAudit.NativeIntro) h.PatchAll(typeof(TutorialAudit));
        if(DualSession.Active) DualSession.Initialize(h);
        RouteAudit.InstallServer();

        h.PatchAll(typeof(EffectTrace));
        if(Environment.GetEnvironmentVariable("NOAH_QA_INPUT")=="1")h.PatchAll(typeof(QaInput));

        AddComponent<DriverLoop>();
    }
}
public partial class DriverLoop : MonoBehaviour
{
    public DriverLoop(IntPtr p):base(p){}
    internal static readonly string Dir=Path.Combine(BepInEx.Paths.GameRootPath,"SpacewarTest","GameDriver");
    internal static readonly string Trace=Path.Combine(Dir,"trace.log");
    internal static void Log(string s)=>File.AppendAllText(Trace,DateTime.UtcNow.ToString("O")+" "+s+Environment.NewLine);
    // QA only: the game's own text for a text key, found by reflection (the static GetText(StringKey) in Game.Core).
    static MethodInfo gameText;
    static string GameText(object key){
        try{
            if(gameText==null) foreach(var asm in AppDomain.CurrentDomain.GetAssemblies()){ if(gameText!=null)break; Type[] tys; try{tys=asm.GetTypes();}catch{continue;} foreach(var ty in tys){
                var m=ty.GetMethod("GetText",BindingFlags.Static|BindingFlags.Public,null,new[]{key.GetType()},null);
                if(m!=null && m.ReturnType==typeof(string)){gameText=m;break;} } }
            return ((gameText?.Invoke(null,new[]{key}) as string)??"?").Replace("\n"," ");
        }catch(Exception e){return "?("+e.GetBaseException().Message+")";}
    }    static Type Mod(string name)=>Type.GetType("NoahCoop."+name+", NoahCoop",true);
    const BindingFlags S=BindingFlags.Static|BindingFlags.Public|BindingFlags.NonPublic;
    static readonly FieldInfo Manager=Mod("ProbeBehaviour").GetField("Manager",S);
    static readonly FieldInfo P2=Mod("SecondPlayer").GetField("P2Chara",S);
    static readonly Type Peer=Mod("TestPeer");
    internal static readonly FieldInfo Replaying=Mod("RemoteEffects").GetField("replaying",S);
    internal static GameManager Gm=>(GameManager)Manager.GetValue(null);
    internal static float Begin=-1;
    string lastAnim, otherAnim; int pickupCount; bool dumped; float poll, nextSample;int lastCapture=-1;
    internal static bool intro;
    float deadline,stable,nextLayout;
    // Hands-on checks: the user plays this game. Its bot, menu and walking help stop and real input reaches it again;
    // only the recording stays. "window <w> <h>" sizes a test window.
    internal static bool handed; static int layoutWidth, layoutHeight;
    void SetLayout(float now){
        if(!DualSession.Active || now<nextLayout)return;
        nextLayout=now+1.5f;
        int width=layoutWidth>0?layoutWidth:int.Parse(Environment.GetEnvironmentVariable("NOAH_WIDTH"));
        int height=layoutHeight>0?layoutHeight:int.Parse(Environment.GetEnvironmentVariable("NOAH_HEIGHT"));
        if(Screen.fullScreen || Screen.width!=width || Screen.height!=height){
            Log("QA resolution "+Screen.width+"x"+Screen.height+" "+Screen.fullScreenMode+" -> "+width+"x"+height);
            Screen.SetResolution(width,height,FullScreenMode.Windowed,0);
        }
    }
    bool entered;
    string lastState;
    void FastStart(float now){
        if(!intro || Gm==null)return;
        if(now>deadline){intro=false;Log("Direct entry timed out");return;}
        var gm=Gm;var pc=gm.GetPlayerCtrl();
        var state=gm.mState?.state.ToString();
        if(lastState!=state){Log("QA state "+state);lastState=state;}
        if(state=="MapJump")entered=true;
        if(!entered || state!="Main" || gm.IsLoading() || pc?.Character?.Character==null){stable=0;return;}
        if(stable==0){
            stable=now;
            pc.Character.Character.SetPosition(new Vector2(10.9f,.05f));
            var target=gm.mTargetMng;
            target.ResetInnerTarget();
            target.ResetMemPos();
            target.mPrePos=pc.Character.transform.position;
            target.SetMemPos();
            target.SetEnableTarget(true);
            pc.Character.Character.ForceCutsceneMode=false;
            pc.Character.gameObject.SetActive(true);
            var play=gm.mState.GetState(GameStateType.Main).TryCast<MainState>();play.bFree=true;
            gm.GetUI()?.SetActiveHUD(true);
            GameMain.GetCurrent().GetFade()?.FadeIn(.1f);
            gm.GetUI()?.CloseTutorial();
            gm.FadeIn(.1f);
            Log("Direct chest entry "+Describe(pc.Character));
            return;
        }
        if(now-stable<1)return;
        intro=false;
        TimeManager.GetCurrent().ResetSlow();
        foreach(var fade in GameMain.GetCurrent().GetFadeMng().mFadeList){
            if(fade==null)continue;
            Log("Chest fade "+fade.GetColor()+" "+fade.mState);
            fade.mState=FadeObject.State.Off;
            fade.mCurrent=fade.mTarget=fade.mInit=Color.clear;
            fade.SetColor(Color.clear);
        }
        var stage=gm.GetStageMng();
        Log("Chest entry "+Describe(pc.Character)+" "+stage.GetDungeonId()+"/"+stage.GetDungeonSeed()+"/"+stage.GetStageId()+"/"+stage.GetCurrentMapId()+"/"+stage.GetCurrentMapKey());
        if(DualSession.Active){ DualSession.Ready=true; Begin=now; }
        else Act("replay");
    }
    void Awake(){Directory.CreateDirectory(Dir);Log("Driver ready");if(DualSession.Active)Application.runInBackground=true;}
    string lastLoot,lastParty; float lootTime;
    void ObserveLoot(float now){
        if(now<lootTime || !DualSession.Ready)return;
        lootTime=now+.1f;
        var slots=GameMain.GetCurrent()?.GetGameStatus()?.BtlDataStatus?.Slot;
        if(slots!=null){
            var owned=new System.Text.StringBuilder();
            foreach(var group in slots)if(group?.Slot!=null)
                foreach(var item in group.Slot)if(item.SmnId.IsValid())owned.Append(" "+item.SmnId);
            if(lastParty!=owned.ToString()){lastParty=owned.ToString();Log("Native local equipment ["+lastParty+"]");}
        }
        var manager=Gm?.GetPlacementObjMng();
        if(manager?.mCurrentMapData?.ObjList==null)return;
        var report=new System.Text.StringBuilder();
        foreach(var entry in manager.mCurrentMapData.ObjList){
            var d=entry.Value;
            if(d==null || (!d.Category.ToString().StartsWith("Tresure") && d.Category.ToString() is not ("Ally" or "Accessory" or "Item")))continue;
            var b=manager.GetObjectBehavior(entry.Key);
            report.Append($" {entry.Key} {d.Category} get={d.bGet} act={d.bActivated}/{d.bActivatedEnd}/{d.ActionNum} behavior={b?.bActivate}/{b?.bDeleteAnim}/{b?.bDisableIntractAction} contents={d.Item?.Count}");
            if(d.Item!=null)foreach(var it in d.Item)report.Append($" {it.Id}");
        }
        var result=report.ToString();
        if(lastLoot!=result){lastLoot=result;Log("Loot"+result);}
    }
    static LoadSkin skinLoad; static GR.IntKey128 skinTarget; static float skinDeadline;
    // QA bot: "follow <seconds>" steers this Noah toward the other player's Noah, jumping when it is
    // higher up or when stuck against a wall, and attacking on the way. "follow 0" stops.
    // "clear <seconds>": goes for the nearest living enemy and attacks it; when none are left it
    // explores sideways toward an exit, jumping when stuck and turning around at dead ends.
    static bool clearing, clearStay, clearAssist; static float exploreDir=1, nextScan, turnAfter; static BattleCharaData target;
    static float followUntil, nextSwing, stuckSince, reachSince; static float lastX;
    static readonly System.Collections.Generic.Dictionary<int,float> skipUntil=new();
    // Jumping: press A for a full jump, let go, press again near the top for the double jump,
    // then wait to land. The QA pad only sends a new press after A has been up for a few frames.
    static float airSince, airTop; static Vector3 airFrom, lastGround; static int jumpNotes;
    static int jumpPhase, climbTries; static float jumpPhaseUntil, detourUntil, detourDir=1, dropDir=1, belowSince, nextBelowNote;
    static long JumpButtons(float now,bool want,bool onGround){
        long a=1L<<(int)ButtonTypes.A;
        switch(jumpPhase){
            case 0: if(want && onGround){ jumpPhase=1; jumpPhaseUntil=now+0.30f; return a; } return 0;
            case 1: if(now<jumpPhaseUntil) return a; jumpPhase=2; jumpPhaseUntil=now+0.08f; return 0;
            case 2: if(now<jumpPhaseUntil) return 0; jumpPhase=3; jumpPhaseUntil=now+0.30f; return a;
            case 3: if(now<jumpPhaseUntil) return a; jumpPhase=4; jumpPhaseUntil=now+0.35f; return 0;
            default: if(now>=jumpPhaseUntil && onGround) jumpPhase=0; return 0;
        }
    }
    static BattleCharaData NearestEnemy(Vector3 from){
        BattleCharaData best=null; float bestD=float.MaxValue;
        foreach(var ch in UnityEngine.Object.FindObjectsOfType<BattleCharaData>()){
            if(ch==null || !ch.gameObject.activeInHierarchy || ch.Parameter==null || ch.BuildCharaType is not (BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss)) continue;
            if(ch.Parameter.IsDead() || ch.Parameter.GetHp()<=0) continue;
            if(skipUntil.TryGetValue(ch.GetInstanceID(),out var skip) && Time.realtimeSinceStartup<skip) continue;
            float dist=Vector2.Distance(from,ch.transform.position); if(dist<bestD){bestD=dist;best=ch;}
        }
        return best;
    }
    static void FollowTick(float now){
        if(now>=followUntil)return;
        var me=Gm?.GetPlayerCtrl()?.Character;
        BattleCharaData other;
        if(clearing){
            if(me!=null && now>=nextScan){ nextScan=now+0.5f;
                // assist: only fight enemies near the partner, otherwise stay with the partner
                var partner=clearAssist?(BattleCharaData)P2.GetValue(null):null;
                target=NearestEnemy(partner!=null?partner.transform.position:me.transform.position);
                if(clearAssist && (partner==null || target==null || Vector2.Distance(target.transform.position,partner.transform.position)>7f)) target=null; }
            if(target!=null && (target.Parameter==null || target.Parameter.IsDead())) target=null;
            other=target;
            if(me!=null && other==null && clearStay){ QaInput.Hold(Vector2.zero,0); return; }
            if(other==null && clearAssist) other=(BattleCharaData)P2.GetValue(null);
            if(me!=null && other==null && !clearAssist){
                // explore: walk, hop when blocked, turn around if still blocked
                bool blocked=Mathf.Abs(me.transform.position.x-lastX)<0.02f;
                if(blocked){ if(stuckSince==0){stuckSince=now; turnAfter=now+3f;} } else stuckSince=0;
                if(stuckSince!=0 && now>=turnAfter){ exploreDir=-exploreDir; stuckSince=0; DriverLoop.Log("clear: dead end, turning "+(exploreDir>0?"right":"left")); }
                lastX=me.transform.position.x;
                long hop=JumpButtons(now,stuckSince!=0 && now-stuckSince>0.3f,me.Character!=null && me.Character.IsGround());
                QaInput.Hold(new Vector2(exploreDir,0),hop);
                return;
            }
        }
        else other=(BattleCharaData)P2.GetValue(null);
        if(me==null || other==null){QaInput.Hold(Vector2.zero,0);return;}
        var d=other.transform.position-me.transform.position;
        bool onGround=me.Character!=null && me.Character.IsGround();
        bool fighting=clearing && target!=null && other==target;
        // clear: an enemy still out of reach after 10 s of climbing is skipped for 20 s.
        if(fighting){
            if(d.magnitude>2f){ if(reachSince==0)reachSince=now; else if(now-reachSince>10f){ reachSince=0; skipUntil[other.GetInstanceID()]=now+20f; target=null;
                DriverLoop.Log("clear: cannot reach "+other.name+", trying another"); return; } }
            else reachSince=0;
        }
        bool above=d.y>1.2f;
        // follow: stop beside the partner; clear: keep pressing toward the enemy so Noah faces it
        float dir=Mathf.Abs(d.x)>(fighting?0.3f:1.2f)?Mathf.Sign(d.x):0;
        // up a ledge: jump toward it; after two failed climbs back off for a run-up, then try again
        if(above && dir==0) dir=Mathf.Sign(d.x==0?1:d.x);
        // partner below: walk off this ledge (turn around if a wall stops the walk for 1.5 s)
        if(!fighting && d.y<-1.5f && dir==0){ dir=dropDir; if(stuckSince!=0 && now-stuckSince>1.5f){ dropDir=-dropDir; stuckSince=0; } }
        // Stage audit: an enemy on the floor under Noah's ledge is out of a level swing. First try dropping
        // through the platform (down + jump, as a player would), then walk off the ledge (turning at a wall).
        if(stageOn && fighting && d.y<-1.0f && Mathf.Abs(d.x)<3f){
            if(belowSince==0){ belowSince=now; if(now>=nextBelowNote){ nextBelowNote=now+10; DriverLoop.Log($"bot: enemy below the ledge ({me.transform.position.y:F1} over {other.transform.position.y:F1}), dropping down"); } }
            // The game reads "stick down" from its own direction bits, not only the stick value: send both.
            long down=(1L<<(int)ButtonTypes.Axis1Down)|(1L<<(int)ButtonTypes.DPadDown);
            if(onGround && now-belowSince<1.5f){ QaInput.Hold(new Vector2(0,-1),down|(((now-belowSince)%0.5f)<0.15f?1L<<(int)ButtonTypes.A:0)); lastX=me.transform.position.x; return; }
            dir=dropDir;
            if(onGround && Mathf.Abs(me.transform.position.x-lastX)<0.02f){ if(stuckSince==0)stuckSince=now; else if(now-stuckSince>1.5f){ dropDir=-dropDir; stuckSince=0; } } else stuckSince=0;
            lastX=me.transform.position.x;
            QaInput.Hold(new Vector2(dir,0),0); return;
        }
        else belowSince=0;
        if(now<detourUntil) dir=detourDir;
        bool stuck=false;
        if(dir!=0 && onGround && Mathf.Abs(me.transform.position.x-lastX)<0.02f){ if(stuckSince==0)stuckSince=now; stuck=now-stuckSince>0.3f; } else stuckSince=0;
        lastX=me.transform.position.x;
        int phaseBefore=jumpPhase;
        // Each jump as it went: where it left the ground, how high it got and how long it was in the air.
        float y=me.transform.position.y;
        if(!onGround){ if(airSince==0){ airSince=now; airFrom=lastGround; airTop=y; } airTop=Mathf.Max(airTop,y); }
        else { if(airSince!=0){ if(clearing && jumpNotes++<200) DriverLoop.Log(FormattableString.Invariant($"bot: jump from {airFrom.x:F2},{airFrom.y:F2} top {airTop:F2} air {now-airSince:F2} s landed {me.transform.position.x:F2},{y:F2}; target y {other.transform.position.y:F2}"));
            airSince=0; } lastGround=me.transform.position; }
        long buttons=JumpButtons(now,(above||stuck) && now>=detourUntil,onGround);
        if(phaseBefore==4 && jumpPhase==0){
            if(above || stuck){ if(++climbTries>=2){ climbTries=0; detourDir=-Mathf.Sign(d.x==0?1:d.x); detourUntil=now+0.9f; DriverLoop.Log("bot: climb failed, taking a run-up"); } }
            else climbTries=0;
        }
        // Stage audit: an enemy flying above is hit with a swing in the air (the jump's rising phases).
        bool airSwing=stageOn && fighting && above && (jumpPhase==1 || jumpPhase==3);
        if(now>=nextSwing && (jumpPhase==0 || airSwing)){ buttons|=1L<<(int)ButtonTypes.X; nextSwing=now+0.35f; }
        // Step 06: the two skill buttons in turn, when asked for (HitAudit).
        if(HitAudit.Press && fighting && now%1f<0.1f) buttons|=1L<<(int)(((int)now&1)==0?ButtonTypes.Y:ButtonTypes.B);
        QaInput.Hold(new Vector2(dir,0),buttons);
    }
    float perfNext, frameSum, frameMax; int frames, frameSlow;
    void Update(){
        var now=Time.realtimeSinceStartup;
        // Frame times every 5 s, so that a run can be read against the load on the PC.
        frames++; float frame=Time.unscaledDeltaTime*1000f; frameSum+=frame; if(frame>frameMax)frameMax=frame; if(frame>100f)frameSlow++;
        if(now>=perfNext){ if(perfNext>0) Log(FormattableString.Invariant($"perf: frames={frames} avg_ms={frameSum/frames:F1} max_ms={frameMax:F0} over_100ms={frameSlow}")); perfNext=now+5f; frames=0; frameSum=0; frameMax=0; frameSlow=0; }
        if (StoryAudit.Enabled) StoryAudit.Sample(Gm);
        if (StoryAudit.BossEnabled && Gm!=null && !Gm.WasCollected) StoryAudit.SampleBoss(Gm);
        try { PartyAudit.Tick(); } catch (Exception e) { Log("party tick: " + e.Message); }
        try { CombatAudit.Tick(); } catch (Exception e) { Log("combat tick: " + e.Message); }
        ForcedSeed.Tidy();
        if(!handed){ StageTick(now); WalkTick(now); }
        try { ExitAudit.Tick(); } catch (Exception e) { Log("exit tick: " + e.Message); }
        if(!handed) FollowTick(now);
        if(skinLoad!=null){
            try{
                if(!skinLoad.IsLoading()){ skinLoad.RegistSkin(); GameUtility.ReserveChangeSkin(skinTarget); Log("skin: loaded; changing to "+skinTarget); skinLoad=null; }
                else if(now>skinDeadline){ Log("skin: load timed out"); skinLoad=null; }
            }catch(Exception e){ Log("skin: "+e.Message); skinLoad=null; }
        }
        try {
            SetLayout(now);

            FastStart(now);ObserveLoot(now);
            // QA only (Start-Dual -God): keep the local test player at full HP so traversal tests aren't cut short by combat.
            if(!PartyAudit.KeepHp && Environment.GetEnvironmentVariable("NOAH_GOD")=="1" && Gm?.GetPlayerCtrl()?.Character?.Parameter is {} hp && hp.GetHp()>0 && hp.GetHp()<hp.GetMaxHp())
                hp.SetHp(hp.GetMaxHp());
            if(DualSession.Active && !DualSession.Ready && choseSlot && Environment.GetEnvironmentVariable("NOAH_LOAD")=="1"
               && Gm!=null && Gm.mState?.state.ToString()=="Main" && !Gm.IsLoading() && Gm.GetPlayerCtrl()?.Character!=null){
                DualSession.Ready=true;Log("Seeded save in play; co-op online");
            }
            if(DualSession.Active && !DualSession.Ready && !intro && now>=nextMenu && DualSession.Verified){
                nextMenu=now+.65f;
                foreach(var command in new[]{"start","new","difficulty","hard","notice"}){
                    Act(command);
                    if(intro)break;
                }
            }
            if(DualSession.Active && intro && now>=nextMenu){nextMenu=now+.45f;Act("notice");}
            if(now>=poll){poll=now+.2f;string path=Path.Combine(Dir,"command.txt");if(File.Exists(path)){
                string cmd=File.ReadAllText(path).Trim();File.Delete(path);Log("Command "+cmd);Act(cmd);
            }}

            if(Environment.GetEnvironmentVariable("NOAH_QA_INPUT")=="1" && Gm?.GetPlayerCtrl()?.Character is {} hero){
                var otherName=((BattleCharaData)P2.GetValue(null))?.Character?.AnimState?.mCurrentAnimData?.AnimData?.AnimName;
                if(otherName!=otherAnim){otherAnim=otherName;Log("P2 animation "+otherName);if(otherName?.Contains("GetSmnBeast0_Lop")==true)ScreenCapture.CaptureScreenshot(Path.Combine(Dir,"pickup-"+(++pickupCount)+".png"));}
                var state=hero.Character.AnimState;
                if(!dumped && state?.mAnimData?.Count>0){dumped=true;foreach(var a in hero.Character.ActionData) if(a?.InMotion!=null)Log("Action "+a.name+" "+a.InMotion.name+" "+a.LoopTime);}
                var anim=state?.mCurrentAnimData?.AnimData?.AnimName;
                if(lastAnim!=anim){lastAnim=anim;Log("P1 animation "+anim);}
            }
            if(Begin<0 || now<nextSample)return;
            nextSample=now+.20f;float elapsed=now-Begin;
            var local=Gm?.GetPlayerCtrl()?.Character;
            var remote=(BattleCharaData)P2.GetValue(null);
            Log(string.Format(System.Globalization.CultureInfo.InvariantCulture,"t={0:F2} local={1} remote={2}",elapsed,Describe(local),Describe(remote)));
            int sec=(int)elapsed;
            if(!DualSession.Active && sec!=lastCapture && sec>=11 && sec<=20){lastCapture=sec;ScreenCapture.CaptureScreenshot(Path.Combine(Dir,"p2-"+sec+".png"));}
            if(elapsed>=90 || (elapsed>=22 && !DualSession.Active)){Begin=-1;Log("Sequence complete");}
        }catch(Exception ex){Log("Error "+ex.GetBaseException().Message);Begin=-1;}
    }
    static string Describe(BattleCharaData c){
        if(c==null)return "none";
        var tr=c.transform;var anim=c.Character.AnimState;
        return tr.position.ToString()+" "+c.Character.GetCharaWay()+" "+anim?.mCurrentAnimData?.AnimData?.AnimName+" yaw="+tr.eulerAngles.y+" mirror="+anim?.mMirrorEnabled;
    }
    float nextMenu; bool choseSlot, started;
    void Act(string cmd){
        if(CombatAudit.Handle(cmd))return;
        CombatAudit.Forcing(cmd);
        if(SaveAudit.Handle(cmd))return;
        if(FailureAudit.Handle(cmd))return;
        if(TutorialAudit.Handle(cmd))return;
        if(RouteAudit.Handle(cmd))return;
        if(PanelAudit.Handle(cmd))return;
        if(MoveAudit.Handle(cmd))return;if(LinkAudit.Handle(cmd))return;if(PartyAudit.Handle(cmd))return;if(EncounterAudit.Handle(cmd))return;
        if(ExitAudit.Handle(cmd))return;
        if(StageCommand(cmd))return;
        if(WalkCommand(cmd))return;
        if(cmd.StartsWith("seed ")){ForcedSeed.Set(int.Parse(cmd.Substring(5)));return;}
        if(cmd.StartsWith("window ")){var wa=cmd.Split(' ');layoutWidth=int.Parse(wa[1]);layoutHeight=int.Parse(wa[2]);nextLayout=0;Log("window: "+layoutWidth+"x"+layoutHeight);return;}
        if(cmd is "handover on" or "handover off"){
            handed=cmd=="handover on"; followUntil=0; clearing=false; target=null; intro=false; QaInput.HandOver(handed);
            CombatAudit.Handle("combat "+cmd); Log("handover: "+(handed?"the user has this game":"the test has this game")); return; }
        if(cmd.StartsWith("pad ")){QaInput.Press(cmd);return;}
        if(cmd.StartsWith("seq ")){followUntil=0;QaInput.Sequence(cmd.Substring(4));return;}
        if(cmd.StartsWith("clear ")){var ca=cmd.Split(' ');clearing=true;clearStay=ca.Length>2&&ca[2]=="stay";clearAssist=ca.Length>2&&ca[2]=="assist";target=null;followUntil=Time.realtimeSinceStartup+float.Parse(ca[1],System.Globalization.CultureInfo.InvariantCulture);stuckSince=0;Log("clear: for "+cmd.Substring(6)+"s");return;}
        if(cmd.StartsWith("follow ")){clearing=false;followUntil=Time.realtimeSinceStartup+float.Parse(cmd.Substring(7),System.Globalization.CultureInfo.InvariantCulture);stuckSince=0;Log("follow: for "+cmd.Substring(7)+"s");return;}
        if(cmd=="town"){
            // QA only: end the tutorial the way the game does at its end, so a new file lands in town.
            var st=Gm?.GetStateTarget(); if(st==null){Log("town: no game");return;}
            st.Reserve(new EndDungeonTarget(EndDungeonType.Tutorial)); Log("town: asked the game to end the tutorial"); return;
        }
        if(cmd.StartsWith("stackwatch ")){
            // QA only (Probe-StackWrites.ps1): the control for its watch. Another thread writes the watched four bytes back
            // unchanged, at the address the debugger leaves in the given file.
            var from=cmd.Substring(11).Trim();
            if(!DriverPlugin.IsIsolatedTestCopy()){Log("stackwatch: refused outside the server copy");return;}
            new System.Threading.Thread(()=>{
                int wrote=0;
                for(int i=0;i<400 && wrote<20;i++){
                    System.Threading.Thread.Sleep(50);
                    try{ if(!File.Exists(from))continue; var at=(IntPtr)Convert.ToInt64(File.ReadAllText(from).Trim(),16); System.Runtime.InteropServices.Marshal.WriteInt32(at,System.Runtime.InteropServices.Marshal.ReadInt32(at)); wrote++; }catch(IOException){}catch(FormatException){}
                }
                Log("stackwatch: control thread wrote "+wrote+" times");
            }){IsBackground=true,Name="stackwatch control"}.Start();
            Log("stackwatch: control thread waits for an address"); return;
        }
        if(cmd=="tryentry" || cmd.StartsWith("tryentry ")){
            // QA only (step 08): test automation asks the game to start the story dungeon from town, through the same
            // native call the server uses. Normal hosting must refuse it; developer tests allow it.
            var before=Gm?.GetStageMng()?.GetDungeonId().ToString();
            // "tryentry <seed>": the same run as another recorded one (the solo fight compared with a co-op run).
            int seed=cmd.Length>9 && int.TryParse(cmd.Substring(9),out var wanted)?wanted:4242;
            GameUtility.ReserveDungeon(new GR.IntKey128("d0001"), seed);
            Log($"tryentry: asked for d0001 from {before}; reserved={Gm?.GetStateTarget()?.IsReserve()}"); return;
        }
        if(cmd.StartsWith("endrun ")){
            // QA only (step 08): end the current run through the game's own end-of-dungeon request.
            if(!Enum.TryParse<EndDungeonType>(cmd.Substring(7).Trim(),true,out var how)){Log("endrun: unknown type");return;}
            var d=Gm?.GetStageMng()?.GetDungeonId(); if(d==null || !d.Value.IsValid()){Log("endrun: not in a run");return;}
            GameUtility.ReserveEndDungeon(how); Log($"endrun: asked the game to end {d} ({how})"); return;
        }
        if(cmd=="resultclick"){
            // QA only (step 08): press the results screen once, as P1 would, after a run ends.
            foreach(var m in UnityEngine.Object.FindObjectsOfType<ResultMenu>())
                if(m!=null && m.state==BaseMenu.State.Opened){ m.OnClick(); Log("resultclick: pressed the open results screen"); return; }
            Log("resultclick: no open results screen"); return;
        }
        if(cmd=="start"){
            var title=UnityEngine.Object.FindObjectOfType<TitleMenu>();
            if(title!=null && title.state==BaseMenu.State.Opened && (!DualSession.Active || !started)){title.OnClickStart();started=true;}
            return;
        }
        if(cmd=="new"){
            var menu=UnityEngine.Object.FindObjectOfType<LoadMenu>();
            if(menu==null || menu.state!=BaseMenu.State.Opened || (DualSession.Active && choseSlot))return;
            var headers=GameMain.GetCurrent()?.GetGameStatus()?.SystemDataStatus?.Header;
            if(headers==null)return;
            if(Environment.GetEnvironmentVariable("NOAH_LOAD")=="1"){
                foreach(var slot in menu.Slot){
                    if(slot==null || !slot.IsExistData() || slot.IsErrorData())continue;
                    Log("Loading seeded save in slot "+(slot.SlotIdx+1));
                    choseSlot=true;menu.OnClick(slot);
                    return;
                }
                Log("No seeded save to load");
                return;
            }
            foreach(var slot in menu.Slot){
                if(slot==null || slot.SlotIdx<0 || slot.SlotIdx>=headers.Length)continue;
                var file=Path.Combine(DualSession.Active?DualSession.SaveRoot:Application.persistentDataPath,"SaveData"+slot.SlotIdx.ToString("D2")+".sav");
                if(File.Exists(file) || slot.IsExistData() || slot.IsErrorData())continue;
                Log("New game in empty slot "+(slot.SlotIdx+1));
                choseSlot=true;menu.OnClick(slot);
                return;
            }
            Log("No empty slot available");
            return;
        }
        if(cmd=="difficulty"){
            var dialog=UnityEngine.Object.FindObjectOfType<DialogMenu>();
            if(dialog!=null && dialog.state==BaseMenu.State.Opened && dialog.MessageText?.text?.StartsWith("Select the difficulty")==true)
                dialog.OnClick();
            return;
        }
        if(cmd=="hard"){
            var menu=UnityEngine.Object.FindObjectOfType<DifficultyMenu>();
            if(menu==null || menu.state!=BaseMenu.State.Opened)return;
            foreach(var item in menu.DifficultyMenuElements){
                if(item!=null && item.Title?.text=="HARD" && item.Btn.IsInteractable()){
                    intro=Environment.GetEnvironmentVariable("NOAH_QA_INPUT")=="1" && !TutorialAudit.NativeIntro;
                    deadline=Time.realtimeSinceStartup+25;Log("Selected HARD");
                    menu.OnClick(item);
                    return;
                }
            }
            return;
        }
        if(cmd=="notice"){
            var notice=UnityEngine.Object.FindObjectOfType<AutoSaveDialogMenu>();
            if(notice!=null && notice.state==BaseMenu.State.Opened)notice.OnClick();
            return;
        }
        if(cmd=="status"){Log("Remote "+Describe((BattleCharaData)P2.GetValue(null)));if(Gm!=null)Log("diag dt="+TimeManager.GetCurrent().UpdateTimeData.GetDeltaTime(TimeCategory.Player)+" main="+GameMain.GetCurrent().GetFade()?.mState+" battle="+Gm.mBattleFade?.mState+" started="+Gm.IsGameStarted()+" loading="+Gm.IsLoading()+" free="+Gm.IsFreePlay()+" fade="+Gm.IsFadeMoving()+" event="+Gm.IsEventState()+" state="+Gm.mState.state+" force="+Gm.GetPlayerCtrl()?.Character?.Character?.ForceCutsceneMode);Log("Player "+Describe(Gm?.GetPlayerCtrl()?.Character));foreach(var m in UnityEngine.Object.FindObjectsOfType<BaseMenu>())if(m.state==BaseMenu.State.Opened)Log("Menu "+m.GetIl2CppType().FullName);return;}
        if(cmd=="skin" || cmd.StartsWith("skin ")){
            // QA only: "skin" reports the worn skin; "skin <id>" wears it (unlocking it in this test copy's save if needed).
            var status=GameMain.GetCurrent()?.GetGameStatus(); if(status==null){Log("skin: no status");return;}
            if(cmd=="skin"){Log("skin: wearing "+BattleUtil.GetSkin()+" have skinz="+status.HaveSkin(new GR.IntKey128("skinz")));return;}
            var id=new GR.IntKey128(cmd.Substring(5).Trim());
            if(!status.HaveSkin(id)){status.AddSkin(id);Log("skin: unlocked "+id+" in this test copy");}
            // Same order as the wardrobe menu: load the new skin's model, register it, then change.
            skinLoad=new LoadSkin(); skinLoad.StartLoadSkin(id); skinTarget=id; skinDeadline=Time.realtimeSinceStartup+20; Log("skin: loading "+id); return;
        }
        if(cmd=="coins"){
            // QA only: who collects coins, and whether the remote Noah could.
            foreach(var m in UnityEngine.Object.FindObjectsOfType<Game.Gameplay.CoinParticleManager>())
                Log("coins: manager "+m.name+" gatherer="+(m.Gatherer==null?"none":m.Gatherer.Pointer.ToString("X"))+" target="+(m.Target==null?"none":m.Target.name));
            var me=Gm?.GetPlayerCtrl()?.Character; var p2=(BattleCharaData)P2.GetValue(null);
            Log("coins: local PlayerCharaData="+(me?.GetComponent<PlayerCharaData>()?.Pointer.ToString("X")??"none")+" remote PlayerCharaData="+(p2?.GetComponent<PlayerCharaData>()?.Pointer.ToString("X")??"none"));
            return;
        }
        if(cmd=="fonts"){
            // QA only: fonts loaded in the game, and the TextMeshPro fonts its visible text uses.
            foreach(var f in Resources.FindObjectsOfTypeAll<Font>()) Log("fonts: Font "+f.name+" dynamic="+f.dynamic+" size="+f.fontSize);
            foreach(var a in Resources.FindObjectsOfTypeAll<TMPro.TMP_FontAsset>()) Log("fonts: TMP "+a.name+" source="+(a.sourceFontFile==null?"none":a.sourceFontFile.name)+" mode="+a.atlasPopulationMode);
            var used=new System.Collections.Generic.Dictionary<string,int>();
            foreach(var t in UnityEngine.Object.FindObjectsOfType<TMPro.TextMeshProUGUI>()){ var k=(t.font==null?"null":t.font.name)+" mat="+(t.fontSharedMaterial==null?"null":t.fontSharedMaterial.name); used[k]=used.TryGetValue(k,out var n)?n+1:1; }
            foreach(var kv in used) Log("fonts: used by "+kv.Value+" texts: "+kv.Key);
            return;
        }
        if(cmd.StartsWith("cutin ")||cmd.StartsWith("msgwin ")){
            // QA only: show text in the game's own info banner (cutin) or message window (msgwin).
            var text=cmd.Substring(cmd.IndexOf(' ')+1);
            if(cmd.StartsWith("cutin")){
                foreach(var v in Resources.FindObjectsOfTypeAll<Game.InformationCutinView>()){
                    if(!v.gameObject.scene.IsValid()) continue;
                    v.gameObject.SetActive(true);
                    var tmp=v.Text==null?null:v.Text.GetComponentInChildren<TMPro.TMP_Text>(true);
                    Log("cutin: "+v.name+" text="+(tmp==null?"none":tmp.name+" '"+tmp.text+"'")+" default="+v.DefaultTime);
                    v.Play(-1f); if(tmp!=null) tmp.text=text;
                    foreach(var t in v.GetComponentsInChildren<TMPro.TMP_Text>(true)) Log("cutin:   child "+t.name+" '"+t.text+"' font="+(t.font==null?"":t.font.name));
                }
            } else {
                foreach(var v in Resources.FindObjectsOfTypeAll<Game.MsgWindowPopup>()){
                    if(!v.gameObject.scene.IsValid() || !v.name.Contains("Clone")) continue;
                    v.gameObject.SetActive(true); v.bView=true;
                    if(v.Anim!=null){ v.Anim.SetBool(v.VisiblityParameterID,true); v.Anim.Play(v.OpenStateID,0,0f); }
                    if(v.Msg!=null) v.Msg.text=text;
                    Log("msgwin: "+v.name+" opened, msg="+(v.Msg==null?"none":v.Msg.name));
                }
            }
            return;
        }
        if(cmd=="pull"){
            // QA only: bring every live enemy in this room next to my Noah (for bots that can't reach ledges).
            var me=Gm?.GetPlayerCtrl()?.Character; if(me==null) return; int n=0; var at=me.transform.position;
            foreach(var ch in UnityEngine.Object.FindObjectsOfType<BattleCharaData>()){
                if(ch==null || ch.BuildCharaType is not (BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss) || ch.IsDeath() || !ch.gameObject.activeInHierarchy) continue;
                ch.Character.SetPosition(new Vector2(at.x+1.5f+n*0.6f, at.y+0.5f)); n++;
            }
            Log("pull: "+n+" enemies moved next to me");
            return;
        }
        if(cmd.StartsWith("bosshit ")){
            if (!StoryAudit.BossEnabled) { Log("bosshit refused outside the isolated boss audit"); return; }
            // QA only (S48): "bosshit <value>" sends one hit through the game's public hit entry (it left boss HP
            // unchanged on the server); "bosshit <value> dead" runs the game's own death handler with this Noah
            // as the killer, so defeat, room clear, rewards and story run natively from there. A hit added by
            // hand to the boss's hit queue crashed the game (missing native fields), so that mode was removed.
            var ba=cmd.Split(' '); float value=float.Parse(ba[1],System.Globalization.CultureInfo.InvariantCulture); bool dead=ba.Length>2 && ba[2]=="dead"; int n=0;
            var me=Gm?.GetPlayerCtrl()?.Character;
            foreach(var ch in UnityEngine.Object.FindObjectsOfType<BattleCharaData>()){
                if(ch==null || ch.BuildCharaType!=BattleCharaData.CharaType.Boss || ch.IsDeath() || !ch.gameObject.activeInHierarchy) continue;
                var hp=ch.Parameter; var before=hp?.GetHp();
                string state=" noHit="+ch.IsNoHit()+"/"+ch.bNoHit+" anim="+ch.Character?.AnimState?.mCurrentAnimData?.AnimData?.AnimName;
                if(dead){
                    // The game's own death handler with this Noah as the killer (the path WorldSync used for remote kills).
                    hp.SetHp(0); ch.OnDead(me);
                    Log("bosshit: "+ch.name+" OnDead(player) at hp 0 -> dead="+ch.IsDeath()+" (was hp "+before+state+")");
                } else {
                    var hit=new BattleCharaData.HitData(); hit.Value=value; hit.AttackCharaType=BattleCharaData.CharaType.Player;
                    ch.OnHit(hit);
                    Log("bosshit: "+ch.name+" hp "+before+" -> "+hp?.GetHp()+"/"+hp?.GetMaxHp()+" dead="+ch.IsDeath()+state);
                }
                n++;
            }
            Log("bosshit: "+n+" bosses"); return;
        }
        if(cmd=="cleared"){
            // QA only: is this room's content cleared (doors unlocked, clear chest out).
            var st=Gm?.GetStageMng();
            Log("cleared: map="+st?.GetCurrentMapId()+" clear="+st?.IsClearContent()+" mission="+st?.mCurrentMapData?.MissionId+" missionClear="+st?.mCurrentMapData?.bClearMission+" exited="+st?.MissionStatus?.bExitMission);
            return;
        }
        if(cmd=="breakables"){
            // QA only: breakable objects in this room (id, position, active).
            var dm=Gm?.GetDestructibleObjMng(); int n=0;
            if(dm?.BehaviorList!=null) foreach(var e in dm.BehaviorList){ var b=e.Value; if(b==null) continue; n++;
                Log("breakables: "+e.Key+" at "+b.transform.position.ToString("F1")+" active="+b.gameObject.activeInHierarchy+" name="+b.name); }
            Log("breakables: "+n+" total");
            return;
        }
        if(cmd=="pose"){
            // QA only: transform tree (3 levels) of my Noah and of the other player's copy.
            void Dump(string who, Transform t, int depth){
                if(t==null||depth>3) return;
                Log("pose: "+who+" "+new string(' ',depth*2)+t.name+" rot="+t.localEulerAngles+" scale="+t.localScale+" active="+t.gameObject.activeSelf);
                for(int i=0;i<t.childCount && i<12;i++) Dump(who,t.GetChild(i),depth+1);
            }
            var mine=Gm?.GetPlayerCtrl()?.Character; var theirs=(BattleCharaData)P2.GetValue(null);
            Log("pose: mine way="+mine?.Character?.GetCharaWay()+" mirror="+mine?.Character?.AnimState?.mMirrorEnabled+" | theirs way="+theirs?.Character?.GetCharaWay()+" mirror="+theirs?.Character?.AnimState?.mMirrorEnabled);
            Dump("mine",mine?.transform,0); Dump("theirs",theirs?.transform,0);
            return;
        }
        if(cmd=="items"){
            // QA only: every placement object in this room (items, chests, gimmicks) with its state.
            var mng=Gm?.GetPlacementObjMng(); var recs=mng?.mCurrentMapData?.ObjList;
            if(mng?.BehaviorList==null){ Log("items: no placement manager"); return; }
            int n=0;
            foreach(var e in mng.BehaviorList){
                var o=e.Value?.Obj; if(o==null) continue; n++;
                PlacementObjectManager.PlacementObjData d=null; recs?.TryGetValue(e.Key,out d);
                var tr=o.GetTransform();
                string items=""; if(d?.Item!=null) foreach(var it in d.Item) items+=it.Id.ToString()+"x"+it.Val+",";
                Log("items: "+e.Key+" "+o.Category+" "+(tr==null?"":tr.gameObject.name+" at "+tr.position+" active="+tr.gameObject.activeInHierarchy)+" get="+(d?.bGet)+" items="+items);
            }
            Log("items: "+n+" total");
            return;
        }
        if(cmd=="ui"){
            // QA only: every visible TextMeshPro text with its path, font, material, size and text.
            string Path(Transform t){ var p=t.name; for(var q=t.parent;q!=null;q=q.parent) p=q.name+"/"+p; return p; }
            foreach(var t in UnityEngine.Object.FindObjectsOfType<TMPro.TextMeshProUGUI>())
                Log("ui: "+Path(t.transform)+" | "+(t.font==null?"null":t.font.name)+" | "+(t.fontSharedMaterial==null?"null":t.fontSharedMaterial.name)+" | size="+t.fontSize+" | color="+t.color+" | '"+(t.text??"").Replace("\n"," ")+"'");
            foreach(var (n,ty) in new[]{("MsgWindowPopup",Il2CppInterop.Runtime.Il2CppType.Of<Game.MsgWindowPopup>()),("HudPopupView",Il2CppInterop.Runtime.Il2CppType.Of<Game.HudPopupView>()),("InformationCutinView",Il2CppInterop.Runtime.Il2CppType.Of<Game.InformationCutinView>()),("GetItemTelop",Il2CppInterop.Runtime.Il2CppType.Of<Game.GetItemTelop>())}){
                foreach(var o in Resources.FindObjectsOfTypeAll(ty)){ var c=o.TryCast<Component>(); Log("ui: "+n+" "+(c==null?o.name:Path(c.transform)+" active="+c.gameObject.activeInHierarchy+" scene="+c.gameObject.scene.name)); }
            }
            return;
        }
        if(cmd=="enemies"){
            // QA only: every enemy/boss object with HP, death flags and the mod's sync id.
            var world=Mod("WorldSync");
            var ids=(System.Collections.IDictionary)world.GetField("ids",S).GetValue(null);
            var handleKey=world.GetMethod("HandleKey",S);
            int n=0;
            foreach(var ch in UnityEngine.Object.FindObjectsOfType<BattleCharaData>()){
                if(ch==null || ch.BuildCharaType is not (BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss)) continue;
                var p=ch.transform.position; var hp=ch.Parameter;
                // The game reuses objects. Resolve the current handle generation exactly as WorldSync does.
                var handle=ch.Hdl;
                var key=handle is null ? null : handleKey.Invoke(null,new object[]{handle});
                string id=key!=null && ids[key] is GR.IntKey128 sync
                    ? $"{sync.Value0:X16}{sync.Value1:X16}" : "-";
                Log($"enemies: {ch.name.Replace("(Clone)","")} id={id} at ({p.x:0.0},{p.y:0.0}) hp={(hp==null?"-":hp.GetHp()+"/"+hp.GetMaxHp())} paramDead={hp?.IsDead()} death={ch.IsDeath()} active={ch.gameObject.activeInHierarchy} anim={ch.Character?.AnimState?.mCurrentAnimData?.AnimData?.AnimName}");
                n++;
            }
            var scope=(ulong)world.GetField("scope",S).GetValue(null);
            Log($"enemies: {n} total room={scope:X16}"); return;
        }
        if(cmd.StartsWith("deathtest ")){
            // QA only: run the native death action on enemies that are flagged dead but still acting.
            var mode=cmd.Substring(10); int n=0;
            foreach(var ch in UnityEngine.Object.FindObjectsOfType<BattleCharaData>()){
                if(ch==null || ch.BuildCharaType is not (BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss) || !ch.IsDeath()) continue;
                var anim=ch.Character?.AnimState?.mCurrentAnimData?.AnimData?.AnimName;
                if(anim=="dead") continue;
                if(mode is "react" or "both"){
                    var rp=new CharacterBehaviour.ReactionParam(); rp.ReactionData=new Game.Database.BattleReactionData(){MotionType=Game.Database.ReactionMotionType.Small}; rp.bDead=true;
                    rp.Way=new Vector2(ch.Character.GetCharaWay()==ActionWay.Left?1:-1,0);
                    bool ok=ch.Character.OnReaction(ref rp);
                    Log("deathtest: "+ch.name+" OnReaction(bDead) -> "+ok+" anim now "+ch.Character?.AnimState?.mCurrentAnimData?.AnimData?.AnimName); n++;
                }
                if(mode is "effect" or "both"){ ch.DeadEffect(); Log("deathtest: "+ch.name+" DeadEffect() anim now "+ch.Character?.AnimState?.mCurrentAnimData?.AnimData?.AnimName); n++; }
                if(mode is "react" or "effect" or "both") continue;
                var type=Enum.Parse<ActionType>(mode,true);
                var act=ch.DeathAction;
                if(act==null){ Log("deathtest: "+ch.name+" has no DeathAction"); continue; }
                ch.mDeadActHdl=ch.Character.RunAction(type,act,default);
                Log("deathtest: "+ch.name+" ran "+act.name+" as "+type+" (was "+anim+")"); n++;
            }
            Log("deathtest: "+n+" enemies"); return;
        }
        if(cmd=="drop"){
            // QA only: put your own Noah 20 units below where it stands, as if it fell out of the room.
            var ctrl=Gm?.GetPlayerCtrl(); var me=ctrl?.Character; if(me==null){Log("drop: no Noah");return;}
            var p=me.transform.position; ctrl.Warp(p+new Vector3(0,-20,0),true); Log("drop: from "+p); return;
        }
        if(cmd.StartsWith("spawngold ")){
            // QA only: "spawngold me|remote <amount>" drops coins at a Noah through the game's own spawner.
            var a=cmd.Split(' '); var who=a[1]; int amount=int.Parse(a[2]);
            var at= who=="remote" ? ((BattleCharaData)P2.GetValue(null))?.transform.position : Gm?.GetPlayerCtrl()?.Character?.transform.position;
            if(at==null){Log("spawngold: no "+who+" Noah");return;}
            BattleUtil.SpawnGold(at.Value+new Vector3(0,1,0),amount,true); Log("spawngold: "+amount+" at "+who+" "+at.Value); return;
        }
        if(cmd=="gold"){
            var st=GameMain.GetCurrent()?.GetGameStatus(); if(st==null){Log("gold: no status");return;}
            var b=st.BtlDataStatus; Log("gold: gold="+b.Gold+" townFlag="+b.bEnableGoldGetTown+" townAmount="+b.GetGoldGetTown()+" state="+Gm?.mState?.state);
            return;
        }
        if(cmd=="players"){
            // QA only: every PlayerController and the character it holds, plus the game's own pick.
            var main=Gm?.GetPlayerCtrl(); Log("players: game player ctrl="+(main==null?"none":main.Pointer.ToString("X"))+" chara="+Describe(main?.Character));
            foreach(var n in new[]{"P2Ctrl","hiddenCtrl"}){ var pc=Mod("SecondPlayer").GetField(n,S)?.GetValue(null) as PlayerController; Log("players: mod "+n+" ctrl="+(pc==null?"none":pc.Pointer.ToString("X"))+" chara="+Describe(pc?.Character)); }
            Log("players: mod hiddenChara="+Describe(Mod("SecondPlayer").GetField("hiddenChara",S)?.GetValue(null) as BattleCharaData));
            foreach(var ch in UnityEngine.Object.FindObjectsOfType<BattleCharaData>()) if(ch.gameObject.activeInHierarchy) Log("players: chara "+ch.Parameter?.CharaId+" "+ch.name+" active="+ch.gameObject.activeInHierarchy+" "+Describe(ch));
            return;
        }
        if(cmd=="starters"){
            // QA only: dump the game's starting-ally table (which set a run starts with, by condition).
            var db=GameDataManager.GetCurrent();
            var rows=db?.TownInitAllyData?.Rows; if(rows==null){Log("starters: no table");return;}
            foreach(var r in rows){ if(r==null)continue; var lots=new System.Text.StringBuilder(); if(r.AllyLotIds!=null) foreach(var l in r.AllyLotIds) lots.Append(' ').Append(l.ToString());
                Log("starters: "+r.ID+" cond="+r.Condition+" target="+r.ConditionTarget+" lots=["+lots+" ]");
                if(r.AllyLotIds!=null) foreach(var l in r.AllyLotIds){ var lot=db.AllyLotteryData?.Find(l); if(lot?.Lottery==null) continue;
                    var e=new System.Text.StringBuilder(); foreach(var x in lot.Lottery) if(x!=null) e.Append(' ').Append(x.ItemId.ToString()).Append(':').Append(x.Weight);
                    Log("  lot "+l+" ->"+e); } }
            var ranks=db.TownInitItemRankData?.Rows; if(ranks!=null) foreach(var r in ranks) if(r!=null) Log("supplyrank: "+r.ID+" rank="+r.Rank+" val="+r.Val+" reward="+r.RewardId);
            return;
        }
        if(cmd=="passivedata"){
            // QA only: the game's own values for loot and economy passives, and the perks that grant them.
            var db=GameDataManager.GetCurrent(); if(db?.BtlPassiveEffectData?.Rows==null){Log("passivedata: no tables");return;}
            var econ=new System.Collections.Generic.HashSet<BattlePassiveType>{BattlePassiveType.GoldUp,BattlePassiveType.KeepGold,BattlePassiveType.DiscountShop,
                BattlePassiveType.DiscountShopEvery,BattlePassiveType.AddRommTreasure,BattlePassiveType.AddRommAlcSmn,BattlePassiveType.AddRommAlcAcc,
                BattlePassiveType.AddRommCrystal,BattlePassiveType.ManaUp,BattlePassiveType.ManaDrop,BattlePassiveType.ManaDropRate,BattlePassiveType.ConvertManaUp,
                BattlePassiveType.AddItemTresureNoDamge,BattlePassiveType.AddItemTresureHalfDamge,BattlePassiveType.GetInitItem,BattlePassiveType.AddPotionMax,
                BattlePassiveType.AddRecoverPotion,BattlePassiveType.OpenMap};
            var effects=new System.Collections.Generic.Dictionary<string,string>();
            foreach(var e in db.BtlPassiveEffectData.Rows){ if(e==null||!econ.Contains(e.Type))continue;
                string extra=""; if(e.bExtraData && db.BattlePassiveExtraData?.Rows!=null) foreach(var x in db.BattlePassiveExtraData.Rows) if(x!=null && x.EffectId.ToString()==e.ID.ToString()) extra+=" extra["+x.Num+"="+x.Val+"]";
                var line=e.Type+" value="+e.Value+" calc="+e.ClacType+" reflect="+e.ReflectType+" cond="+e.PassiveCodition+"/"+e.ConditionParameter+extra;
                effects[e.ID.ToString()]=line; Log("passivedata: effect "+e.ID+" "+line); }
            var passives=new System.Collections.Generic.Dictionary<string,string>();
            foreach(var p in db.BtlPassiveData.Rows){ if(p==null||!effects.TryGetValue(p.EffectId.ToString(),out var ef))continue;
                passives[p.ID.ToString()]=ef; passives[p.PassiveId.ToString()]=ef; Log("passivedata: passive "+p.ID+" (passiveId "+p.PassiveId+") -> "+ef+" | name: "+GameText(p.TextNameId)+" | text: "+GameText(p.GetDetailText())); }
            if(db.PerkData?.Rows!=null) foreach(var k in db.PerkData.Rows){ if(k==null)continue; var pid=k.PassiveId.ToString();
                if(passives.TryGetValue(pid,out var ef)) Log("passivedata: perk "+k.ID+" passive "+pid+" mana="+k.Mana+" power="+k.Power+" progress="+k.Progress+" -> "+ef); }
            Log("passivedata: done "+effects.Count+" effects, "+passives.Count+" passives"); return;
        }
        if(cmd.StartsWith("players ")){
            // Step 13 (S11) QA only: stands in for the connection layer (v0.5.1-b) and tells the server how many
            // players are connected now, so inactivity is triggered directly. Works in any server copy, as nextroom does.
            int n=int.Parse(cmd.Substring(8).Trim());
            var type=Type.GetType("NoahCoop.ServerMode, NoahCoop",true);
            AccessTools.Method(type,"PlayersChanged").Invoke(null,new object[]{n});
            Log("players: connected = "+n+" ("+Gm?.GetStageMng()?.GetStageId()+"/"+Gm?.GetStageMng()?.GetCurrentMapId()+")");
            return;
        }
        if(cmd.StartsWith("nextroom ")){
            // QA only (step 14 review): the next map of the current stage, in list order, that is an uncleared fight room
            // ("fight": no special content, not cleared), an already cleared room ("cleared") or of a content type (such
            // as "Goal"), so a test lands there whatever the layout.
            var kind=cmd.Substring(9).Trim(); bool fight=kind=="fight";
            var stage=Gm?.GetStageMng(); var pc=Gm?.GetPlayerCtrl()?.Character;
            if(stage==null || pc==null){Log("nextroom: not in a stage");return;}
            var dict=stage.mapList; if(dict==null){Log("nextroom: no map list");return;} var cur=stage.GetCurrentMapKey();
            var maps=new System.Collections.Generic.List<StageManager.MapData>();
            foreach(var kv in dict) if(kv.Value!=null) maps.Add(kv.Value);
            int at=-1; for(int i=0;i<maps.Count;i++) if(maps[i].mapKey==cur){at=i;break;}
            if(at<0){Log("nextroom: current map not in list ("+maps.Count+" maps)");return;}
            for(int k=1;k<maps.Count;k++){
                var m=maps[(at+k)%maps.Count];
                bool want=fight ? (m.contentType==MapContentType.None && !m.bClearContent) : kind=="cleared" ? m.bClearContent : m.contentType.ToString()==kind;
                if(!want) continue;
                Log("nextroom: "+maps[at].mapId+" -> "+m.mapId+" ("+kind+", content "+m.contentType+", cleared "+m.bClearContent+")");
                CombatAudit.Jump(stage,m);
                return;
            }
            Log("nextroom: no "+kind+" room left in this stage");
            return;
        }
        if(cmd=="nextroom"){
            // QA only: ask the game for a normal room change to the next map of the current stage
            // (the same reservation a door makes), so room-change tests don't depend on pathfinding.
            var stage=Gm?.GetStageMng(); var pc=Gm?.GetPlayerCtrl()?.Character;
            if(stage==null || pc==null){Log("nextroom: not in a stage");return;}
            var dict=stage.mapList; if(dict==null){Log("nextroom: no map list");return;} var cur=stage.GetCurrentMapKey();
            var maps=new System.Collections.Generic.List<StageManager.MapData>();
            foreach(var kv in dict) if(kv.Value!=null) maps.Add(kv.Value);
            int at=-1; for(int i=0;i<maps.Count;i++) if(maps[i].mapKey==cur){at=i;break;}
            if(at<0 || maps.Count<2){Log("nextroom: current map not in list ("+maps.Count+" maps)");return;}
            var next=maps[(at+1)%maps.Count];
            Log("nextroom: "+maps[at].mapId+" -> "+next.mapId+" ("+(at+1)+"/"+maps.Count+")");
            CombatAudit.Jump(stage,next);
            return;
        }
        if(cmd=="nextstage" || cmd.StartsWith("nextstage ")){
            // QA only: stands in for the players choosing a route at a stage's end. Makes the game's own
            // next-stage reservation with the option index a route gate gives (default 0, the first option).
            var stage=Gm?.GetStageMng();
            if(stage==null || !stage.GetDungeonId().IsValid()){Log("nextstage: not in a dungeon");return;}
            int pick=cmd.Length>10?int.Parse(cmd.Substring(10)):0;
            var list=stage.mDungeonList; int at=stage.mStageIdx, count=list?.Count??0;
            string names="none";
            if(list!=null && at+1<count && list[at+1]?.List!=null){var o=list[at+1].List; var n=new System.Collections.Generic.List<string>(); for(int i=0;i<o.Count;i++) n.Add(o[i]?.Data?.StageId.ToString()??"?"); names=string.Join(" | ",n);}
            Log("nextstage: stage "+(at+1)+" of "+count+" ("+stage.GetStageId()+"), option "+pick+" of "+names+(at+1>=count?" (last stage)":""));
            CombatAudit.RunAuthorized(() => GameUtility.ReserveNextStage(pick,true));
            return;
        }
        if(cmd=="frame"){ScreenCapture.CaptureScreenshot(Path.Combine(Dir,"current.png"));return;}
        if(cmd=="stop" || cmd=="replay"){
            if(DualSession.Active)return;
            bool active=(bool)Peer.GetProperty("Active",S).GetValue(null);
            if(active)Peer.GetMethod("Toggle",S).Invoke(null,null);
            Begin=-1;
              if(cmd=="stop")return;
            if(Gm?.GetPlayerCtrl()?.Character==null){Log("Enter a playable room first");return;}
            Peer.GetMethod("Toggle",S).Invoke(null,null);
            if((bool)Peer.GetProperty("Active",S).GetValue(null)){Begin=Time.realtimeSinceStartup;nextSample=Begin;lastCapture=-1;}
        }
    }
}





// Server only, on a test's command: the seed the next hosted run starts with, so that a test can get a stage that has a
// given room. ServerMode draws the seed in its run start and first uses it in ServerMode.Begin: the drawn value is replaced
// there, once, and the patch is taken off again. No other random draw of the game is touched.
internal static class ForcedSeed
{
    static int seed, uses; static Harmony harmony; static bool spent;
    internal static void Set(int wanted){
        var server=Type.GetType("NoahCoop.ServerMode, NoahCoop",true);
        seed=wanted; uses=0; spent=false;
        if(harmony==null){ harmony=new Harmony("local.noah.testdriver.seed");
            harmony.Patch(AccessTools.Method(server,"Begin",new[]{typeof(float)}),prefix:new HarmonyMethod(typeof(ForcedSeed),nameof(Starting))); }
        DriverLoop.Log("seed: the next run starts with "+seed);
    }
    static void Starting(){
        if(seed<=0) return;
        var field=AccessTools.Field(Type.GetType("NoahCoop.ServerMode, NoahCoop",true),"startSeed");
        var drawn=field.GetValue(null); field.SetValue(null,seed);
        DriverLoop.Log("seed: the run's seed is forced to "+seed+" (drawn "+drawn+", use "+(++uses)+")");
        seed=0; spent=true;
    }
    // Taken off outside the patched call.
    internal static void Tidy(){
        if(!spent) return;
        spent=false; harmony.UnpatchSelf(); harmony=null;
        DriverLoop.Log("seed: the patch is removed after "+uses+" use");
    }
}

internal static class EffectTrace
{
    [HarmonyPostfix,HarmonyPatch(typeof(EffectComponent),nameof(EffectComponent.OnEnable))]
    static void Enabled(EffectComponent __instance){
        if(__instance!=null && Environment.GetEnvironmentVariable("NOAH_QA_INPUT")=="1")DriverLoop.Log("Effect "+__instance.gameObject.name+" remoteReplay="+DriverLoop.Replaying.GetValue(null));
    }
}

internal static class QaInput
{
    [HarmonyPrefix,HarmonyPatch(typeof(GameStateTarget),nameof(GameStateTarget.Reserve))]
    static bool DirectEntry(BaseStateTarget __0){
        if(!DriverLoop.intro || __0==null || __0.Type!=StateTargetType.Event || __0.Id.ToString() is not ("sev0010" or "ev_opening1" or "sev0011"))return true;
        DriverLoop.Log("Bypassed opening "+__0.Type+" "+__0.Id);
        return false;
    }
    // The launcher tests' games run in the background but believe they have the focus: a real controller, which the user may be
    // playing another game with, must not reach them. Only what the test sends counts.
    static readonly bool testOnly=!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("NOAH_ROUTE_PORT"));
    static float nextPads;
    // Real input is dropped in a test game, and in a game the user has while its window is not in front.
    static bool Muted=>DriverLoop.handed ? !Application.isFocused : testOnly || DualSession.Active && !Application.isFocused;
    static void DropRealPads()
    {
        if(!testOnly || DriverLoop.handed || Time.realtimeSinceStartup<nextPads)return;
        nextPads=Time.realtimeSinceStartup+1;
        var pads=UnityEngine.InputSystem.Gamepad.all;
        for(int i=0;i<pads.Count;i++)if(pads[i].enabled){DriverLoop.Log("A real controller is left out: "+pads[i].displayName);UnityEngine.InputSystem.InputSystem.DisableDevice(pads[i]);leftOut.Add(pads[i]);}
    }
    static readonly System.Collections.Generic.List<UnityEngine.InputSystem.Gamepad> leftOut=new();
    internal static void HandOver(bool on){
        steps.Clear(); buttons=previous=0; axis=Vector2.zero; until=0;
        if(on){ foreach(var pad in leftOut)UnityEngine.InputSystem.InputSystem.EnableDevice(pad); leftOut.Clear(); }
    }
    static float until;
    static long previous, buttons;
    static Vector2 axis;
    internal static void Press(string command)
    {
        var fields=command.Split(' ');
        axis=new Vector2(Math.Clamp(int.Parse(fields[1]),-1,1),Math.Clamp(int.Parse(fields[2]),-1,1));
        buttons=0;
        for(int i=4;i<fields.Length;i++) buttons|=1L<<(int)Enum.Parse<ButtonTypes>(fields[i]);
        until=Time.realtimeSinceStartup+Math.Clamp(int.Parse(fields[3]),20,5000)/1000f;
    }
    // Holds a stick direction and buttons for the next few frames (used by the follow bot).
    internal static void Hold(Vector2 stick,long held)
    {
        steps.Clear(); axis=stick; buttons=held; until=Time.realtimeSinceStartup+0.1f;
    }
    // "seq x y ms [buttons]; x y ms [buttons]; ..." runs timed pad steps back to back, frame-accurate.
    static readonly System.Collections.Generic.Queue<string> steps=new();
    internal static void Sequence(string list)
    {
        steps.Clear();
        foreach(var s in list.Split(';')){var t=s.Trim();if(t.Length>0)steps.Enqueue("pad "+t);}
        if(steps.Count>0)Press(steps.Dequeue());
    }
    [HarmonyPostfix,HarmonyPatch(typeof(InputSystemGeneric.GenericControllerSupport),nameof(InputSystemGeneric.GenericControllerSupport.Update))]
    static void Apply(InputSystemGeneric.GenericControllerSupport __instance)
    {
        DropRealPads();
        if(Muted){__instance.mButtonStates=0;__instance.mPressedButtons=0;__instance.mReleasedButtons=0;}
        if(Time.realtimeSinceStartup>=until && steps.Count>0 && __instance.Pointer==Game.Core.InputSystem.GetCurrent().GetController(0).Pointer)Press(steps.Dequeue());
        long active=Time.realtimeSinceStartup<until?buttons:0;
        if((active|previous)==0 || __instance.Pointer!=Game.Core.InputSystem.GetCurrent().GetController(0).Pointer)return;
        __instance.mButtonStates|=active;
        __instance.mPressedButtons|=active & ~previous;
        __instance.mReleasedButtons=(__instance.mReleasedButtons & ~active) | (previous & ~active);
        previous=active;
    }
    [HarmonyPostfix,HarmonyPatch(typeof(InputSystemGeneric.GenericControllerSupport),nameof(InputSystemGeneric.GenericControllerSupport.GetPrimaryAxis))]
    static void Axis(InputSystemGeneric.GenericControllerSupport __instance,ref Vector2 __result)
    {
        if(Muted)__result=Vector2.zero;
        if(Time.realtimeSinceStartup<until && axis.sqrMagnitude>0 && __instance.Pointer==Game.Core.InputSystem.GetCurrent().GetController(0).Pointer)
            __result=axis;
    }
}





















