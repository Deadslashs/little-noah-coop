using System;
using System.Collections.Generic;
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
        static Dictionary<string, string[]> Read()
        {
            var map = new Dictionary<string, string[]>();
            if (!File.Exists(Store)) return map;
            foreach (var line in File.ReadAllLines(Store))
            {
                var parts = line.Split('\t');
                if (parts.Length >= 3) map[parts[0]] = parts;
            }
            return map;
        }

        static void Write(Dictionary<string, string[]> map)
        {
            var temp = Store + ".tmp";
            File.WriteAllLines(temp, map.Values.Select(p => string.Join("\t", p)));
            File.Move(temp, Store, true);
        }

        internal static string Get(string dir, int slot)
        {
            lock (gate) return Read().TryGetValue(Key(dir, slot), out var p) ? p[1] : null;
        }

        static void Log(string line)
        {
            if (ServerMode.Active) ServerMode.Log(line); else Plugin.L.LogInfo(line);
        }

        // Before the game writes a slot: give it an ID if it has none (a new playthrough, or one first seen).
        [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int) })]
        static void BeforeSave(int __0)
        {
            if (!Enabled) return;
            try
            {
                var dir = SaveDirectory();
                lock (gate)
                {
                    var map = Read();
                    var key = Key(dir, __0 + 1);
                    if (map.ContainsKey(key)) return;
                    var id = Guid.NewGuid().ToString("N");
                    map[key] = new[] { key, id, DateTime.UtcNow.ToString("O") };
                    Write(map);
                    Log($"[playthrough] Slot {__0 + 1} has a new playthrough ID {id}.");
                }
            }
            catch (Exception e) { Plugin.L.LogWarning("[playthrough] ID not recorded: " + e.Message); }
        }

        // Deleting a slot in the game ends its playthrough.
        [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.DeleteSaveData))]
        static void BeforeDelete(int __0)
        {
            if (!Enabled) return;
            try
            {
                var dir = SaveDirectory();
                lock (gate)
                {
                    var map = Read();
                    if (map.Remove(Key(dir, __0 + 1), out var old))
                    {
                        Write(map);
                        Log($"[playthrough] Slot {__0 + 1} deleted; playthrough ID {old[1]} retired.");
                    }
                }
            }
            catch (Exception e) { Plugin.L.LogWarning("[playthrough] ID not retired: " + e.Message); }
        }
    }
}
