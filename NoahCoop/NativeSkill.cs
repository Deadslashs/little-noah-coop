using System;
using Game;
using Il2CppInterop.Runtime;

namespace NoahCoop
{
    // The game's own skill start, on a character's own skill state. BattleSkill is a value inside the character: the
    // interop wrapper's getter hands out a copy of it, so the game's method is called on the field itself.
    internal static class NativeSkill
    {
        static IntPtr method;
        static int offset;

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
            if (method == IntPtr.Zero)
            {
                var field = IL2CPP.il2cpp_class_get_field_from_name(Il2CppClassPointerStore<BattleCharaData>.NativeClassPtr, "BtlSkill");
                var found = IL2CPP.il2cpp_class_get_method_from_name(Il2CppClassPointerStore<BattleSkill>.NativeClassPtr, "RunSkill", 1);
                if (field == IntPtr.Zero || found == IntPtr.Zero) throw new InvalidOperationException("the game's BtlSkill or RunSkill was not found");
                offset = (int)IL2CPP.il2cpp_field_get_offset(field); method = found;
            }
            void** args = stackalloc void*[1];
            args[0] = (void*)IL2CPP.il2cpp_object_unbox(p.Pointer);
            IntPtr error = IntPtr.Zero;
            IntPtr result = IL2CPP.il2cpp_runtime_invoke(method, c.Pointer + offset, args, ref error);
            Il2CppException.RaiseExceptionIfNecessary(error);
            return *(bool*)IL2CPP.il2cpp_object_unbox(result);
        }
    }
}
