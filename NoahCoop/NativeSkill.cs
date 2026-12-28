using System;
using Game;
using Il2CppInterop.Runtime;

namespace NoahCoop
{
    // The game's own skill start, on a character's own skill state. BattleSkill is a value inside the character: the
    // interop wrapper's getter hands out a copy of it, so the game's method is called on the field itself.
    internal static class NativeSkill
    {
        static IntPtr method, onReaction, resetData;
        static int offset;

        static void EnsureField()
        {
            if (offset != 0) return;
            var field = IL2CPP.il2cpp_class_get_field_from_name(Il2CppClassPointerStore<BattleCharaData>.NativeClassPtr, "BtlSkill");
            if (field == IntPtr.Zero) throw new InvalidOperationException("the game's BtlSkill was not found");
            offset = (int)IL2CPP.il2cpp_field_get_offset(field);
        }

        // Puts another target into the running skill. The wrapper's getters hand out copies here too, so the field is
        // written in place, and only if it holds what the caller read there.
        static int targetAt;
        internal static void Retarget(BattleCharaData c, BattleCharaData was, BattleCharaData now)
        {
            if (targetAt == 0)
            {
                int Offset(IntPtr of, string name)
                {
                    var f = IL2CPP.il2cpp_class_get_field_from_name(of, name);
                    if (f == IntPtr.Zero) throw new InvalidOperationException($"the game's field {name} was not found");
                    return (int)IL2CPP.il2cpp_field_get_offset(f);
                }
                int header = 2 * IntPtr.Size;   // a value type's field offsets count an object header it has no room for here
                targetAt = Offset(Il2CppClassPointerStore<BattleCharaData>.NativeClassPtr, "BtlSkill")
                    + Offset(Il2CppClassPointerStore<BattleSkill>.NativeClassPtr, "mRunSkillData") - header
                    + Offset(Il2CppClassPointerStore<BattleSkill.RunSkillData>.NativeClassPtr, "Target") - header;
            }
            var at = c.Pointer + targetAt;
            if (System.Runtime.InteropServices.Marshal.ReadIntPtr(at) != was.Pointer) throw new InvalidOperationException("the running skill's target is not where it was looked for");
            IL2CPP.il2cpp_gc_wbarrier_set_field(c.Pointer, at, now?.Pointer ?? IntPtr.Zero);
        }

        internal static unsafe bool Run(BattleCharaData c, BattleSkill.RunSkillParam p)
        {
            EnsureField();
            if (method == IntPtr.Zero)
            {
                var found = IL2CPP.il2cpp_class_get_method_from_name(Il2CppClassPointerStore<BattleSkill>.NativeClassPtr, "RunSkill", 1);
                if (found == IntPtr.Zero) throw new InvalidOperationException("the game's RunSkill was not found");
                method = found;
            }
            void** args = stackalloc void*[1];
            args[0] = (void*)IL2CPP.il2cpp_object_unbox(p.Pointer);
            IntPtr error = IntPtr.Zero;
            IntPtr result = IL2CPP.il2cpp_runtime_invoke(method, c.Pointer + offset, args, ref error);
            Il2CppException.RaiseExceptionIfNecessary(error);
            return *(bool*)IL2CPP.il2cpp_object_unbox(result);
        }

        // Invokes only the game's own BattleSkill.OnReaction on the struct field in place, matching native UpdateHit.
        internal static unsafe void OnReaction(BattleCharaData c)
        {
            EnsureField();
            if (onReaction == IntPtr.Zero)
            {
                var cls = Il2CppClassPointerStore<BattleSkill>.NativeClassPtr;
                onReaction = IL2CPP.il2cpp_class_get_method_from_name(cls, "OnReaction", 0);
                if (onReaction == IntPtr.Zero)
                    throw new InvalidOperationException("the game's BattleSkill.OnReaction was not found");
            }
            IntPtr error = IntPtr.Zero;
            IL2CPP.il2cpp_runtime_invoke(onReaction, c.Pointer + offset, null, ref error);
            Il2CppException.RaiseExceptionIfNecessary(error);
        }

        // Cleanly aborts an outdated local skill on a puppet (e.g. after a personal menu while the server moved on),
        // invoking the game's own BattleSkill.OnReaction and ResetData on the struct field in place.
        internal static unsafe void Cancel(BattleCharaData c)
        {
            OnReaction(c);
            if (resetData == IntPtr.Zero)
            {
                var cls = Il2CppClassPointerStore<BattleSkill>.NativeClassPtr;
                resetData = IL2CPP.il2cpp_class_get_method_from_name(cls, "ResetData", 0);
                if (resetData == IntPtr.Zero)
                    throw new InvalidOperationException("the game's BattleSkill.ResetData was not found");
            }
            IntPtr error = IntPtr.Zero;
            IL2CPP.il2cpp_runtime_invoke(resetData, c.Pointer + offset, null, ref error);
            Il2CppException.RaiseExceptionIfNecessary(error);
        }
    }
}
