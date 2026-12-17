using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using Game;
using Game.Core;
using HarmonyLib;

namespace NoahCoop
{
    // S31: the native save ID counts saves since launch and resets to 0, so it cannot identify a playthrough.
    // The mod keeps its own playthrough ID per save directory and slot, in its own configuration file and never
    // inside a save. Deleting a slot in the game retires its ID; the next save in that slot creates a new one.
    internal static class Playthroughs
    {
        internal static string Store = Path.Combine(BepInEx.Paths.ConfigPath, "NoahCoop-playthroughs.txt");
        static readonly object gate = new();
        static readonly Dictionary<IntPtr, Change> pending = new();
        // P1's game keeps IDs. A server keeps none for its own profile, except in the isolated step 05 test,
        // where a server stands in for P1's game on a disposable profile.
        static bool Enabled => !ServerMode.Active || Environment.GetCommandLineArgs().Contains("-noah-playthrough-audit");

        static string SaveDirectory()
        {
            string dir = null;
            try { dir = SaveSystemWindows.PersistentDataPath; } catch { }
            if (string.IsNullOrEmpty(dir)) dir = UnityEngine.Application.persistentDataPath;
            return Path.TrimEndingDirectorySeparator(Path.GetFullPath(dir));
        }

        static string Key(string dir, int slot) => dir.ToUpperInvariant() + "|" + slot;

        // Line format: key <tab> id <tab> created UTC.
        static Dictionary<string, string[]> Read(string store = null)
        {
            store ??= Store;
            var map = new Dictionary<string, string[]>();
            if (!File.Exists(store)) return map;
            foreach (var line in File.ReadAllLines(store))
            {
                var parts = line.Split('\t');
                if (parts.Length != 3 || !parts[0].EndsWith("|1", StringComparison.Ordinal) &&
                    !parts[0].EndsWith("|2", StringComparison.Ordinal) && !parts[0].EndsWith("|3", StringComparison.Ordinal) ||
                    !Path.IsPathFullyQualified(parts[0][..^2]) || !Guid.TryParseExact(parts[1], "N", out var id) || id == Guid.Empty ||
                    !DateTimeOffset.TryParseExact(parts[2], "O", CultureInfo.InvariantCulture, DateTimeStyles.None, out _) ||
                    !map.TryAdd(parts[0], parts))
                    throw new InvalidDataException("Invalid or duplicate playthrough record. Preserve the ID store for recovery.");
            }
            return map;
        }

        static void Write(Dictionary<string, string[]> map)
        {
            var temp = Store + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write))
                using (var writer = new StreamWriter(file))
                {
                    foreach (var row in map.Values) writer.WriteLine(string.Join("\t", row));
                    writer.Flush();
                    file.Flush(true);
                }
                File.Move(temp, Store, true);
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
        }

        internal static string Get(string dir, int slot)
        {
            dir = Path.TrimEndingDirectorySeparator(Path.GetFullPath(dir));
            lock (gate) return Read().TryGetValue(Key(dir, slot), out var p) ? p[1] : null;
        }

        // Step 07: a server waiting for P1 reads the ID P1's game recorded, from P1's own ID store (read only).
        internal static string GetFrom(string store, string dir, int slot)
        {
            dir = Path.TrimEndingDirectorySeparator(Path.GetFullPath(dir));
            return Read(Path.GetFullPath(store)).TryGetValue(Key(dir, slot), out var p) ? p[1] : null;
        }

        static void Log(string line)
        {
            if (ServerMode.Active) ServerMode.Log(line); else Plugin.L.LogInfo(line);
        }

        sealed class Change
        {
            public SaveDataManager Manager;
            public PlatformAsyncRequest Request;
            public int Slot;
            public string Directory, File;
            public bool Delete;
        }

        static void ObserveRequest(SaveDataManager manager, int slot, bool accepted, bool delete, IntPtr previous)
        {
            if (!Enabled || slot < 0 || slot >= 3 || !accepted) return;
            try
            {
                var request = delete ? manager.mDeleteRequest : manager.mSaveRequest;
                if (request == null || request.Pointer == previous) return;
                string dir = SaveDirectory();
                var descriptor = new SaveDescriptor(manager.GetSlotName(slot), slot, false);
                pending.Add(request.Pointer, new Change
                {
                    Manager = manager, Request = request, Slot = slot + 1, Directory = dir, Delete = delete,
                    File = Path.GetFullPath(SaveSystemWindows.GetSaveDataPath(ref descriptor)),
                });
                FinishRequest(request);
            }
            catch (Exception e) { Plugin.L.LogWarning("[playthrough] Could not observe native request: " + e.Message); }
        }

        static void FinishRequest(PlatformAsyncRequest request)
        {
            if (request == null || !pending.TryGetValue(request.Pointer, out var change)) return;
            try
            {
                if (request.IsInvalid()) { pending.Remove(request.Pointer); return; }
                if (!request.IsDone()) return;
                pending.Remove(request.Pointer);
                if (!request.GetResult())
                {
                    Log($"[playthrough] Native {(change.Delete ? "delete" : "save")} failed for slot {change.Slot}. ID unchanged.");
                    return;
                }
                if (!change.File.StartsWith(change.Directory + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Native slot path is outside the save directory.");
                if (change.Delete)
                {
                    try
                    {
                        File.GetAttributes(change.File);
                        throw new InvalidDataException("Native deletion reported success with the slot still present.");
                    }
                    catch (FileNotFoundException) { }
                }
                else if (!File.Exists(change.File))
                    throw new InvalidDataException("Native save reported success without a readable slot.");

                lock (gate)
                {
                    var map = Read();
                    var key = Key(change.Directory, change.Slot);
                    if (change.Delete)
                    {
                        if (!map.Remove(key, out var old)) return;
                        Write(map);
                        Log($"[playthrough] Slot {change.Slot} deleted; playthrough ID {old[1]} retired.");
                    }
                    else if (!map.ContainsKey(key))
                    {
                        var id = Guid.NewGuid().ToString("N");
                        map[key] = new[] { key, id, DateTime.UtcNow.ToString("O") };
                        Write(map);
                        Log($"[playthrough] Slot {change.Slot} has a new playthrough ID {id}.");
                    }
                }
            }
            catch (Exception e)
            {
                pending.Remove(request.Pointer);
                Plugin.L.LogWarning("[playthrough] ID unchanged: " + e.Message);
            }
        }

        // The one-argument native SaveGame calls this overload. Observe the request
        // that was actually submitted, including direct callers of the overload.
        [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int), typeof(ulong) })]
        static void BeforeSave(SaveDataManager __instance, out IntPtr __state) =>
            __state = Enabled ? __instance.mSaveRequest?.Pointer ?? IntPtr.Zero : IntPtr.Zero;

        [HarmonyPostfix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int), typeof(ulong) })]
        static void AfterSave(SaveDataManager __instance, int __0, bool __result, IntPtr __state) =>
            ObserveRequest(__instance, __0, __result, false, __state);

        [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.DeleteSaveData))]
        static void BeforeDelete(SaveDataManager __instance, out IntPtr __state) =>
            __state = Enabled ? __instance.mDeleteRequest?.Pointer ?? IntPtr.Zero : IntPtr.Zero;

        [HarmonyPostfix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.DeleteSaveData))]
        static void AfterDelete(SaveDataManager __instance, int __0, bool __result, IntPtr __state) =>
            ObserveRequest(__instance, __0, __result, true, __state);

        [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.Update))]
        static void ObserveCompletions(SaveDataManager __instance)
        {
            if (pending.Count == 0) return;
            foreach (var change in pending.Values.ToArray())
                if (change.Manager.Pointer == __instance.Pointer) FinishRequest(change.Request);
        }

        [HarmonyPrefix, HarmonyPatch(typeof(PlatformAsyncRequest), nameof(PlatformAsyncRequest.Dispose))]
        static void BeforeDispose(PlatformAsyncRequest __instance) => FinishRequest(__instance);
    }
}
