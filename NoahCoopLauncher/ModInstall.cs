using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using Microsoft.Win32;

internal sealed class ModInstall
{
    internal const string Expected = "0.4.0";
    internal string Version;
    internal readonly List<string> Extra = new List<string>();
    internal bool Healthy { get { return Version == Expected && Extra.Count == 0; } }

    static string Hash(Stream input)
    {
        using (var sha = SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(input)).Replace("-", "");
    }

    internal static ModInstall Inspect(string root)
    {
        var result = new ModInstall { Version = "missing" };
        string plugin = Path.GetFullPath(Path.Combine(root, Updates.PluginPath));
        if (File.Exists(plugin))
        {
            string digest;
            using (var input = File.OpenRead(plugin)) digest = Hash(input);
            result.Version = "unrecognized";
            using (var versions = new StreamReader(typeof(ModInstall).Assembly.GetManifestResourceStream("PluginVersions")))
                while (!versions.EndOfStream)
                {
                    var row = versions.ReadLine().Split(' ');
                    if (row[0] == digest) { result.Version = row[1]; break; }
                }
        }
        var folder = Path.Combine(root, "BepInEx", "plugins");
        if (Directory.Exists(folder))
            foreach (string dll in Directory.GetFiles(folder, "*.dll", SearchOption.AllDirectories))
            {
                if (String.Equals(Path.GetFullPath(dll), plugin, StringComparison.OrdinalIgnoreCase)) continue;
                try { if (AssemblyName.GetAssemblyName(dll).Name == "NoahCoop") result.Extra.Add(dll); }
                catch (BadImageFormatException) { } // Native plugin dependency.
            }
        return result;
    }

    internal static void CheckGameFolder(string root)
    {
        var dir = new DirectoryInfo(root);
        string registered = Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 1883260", "InstallLocation", null) as string
            ?? Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 1883260", "InstallLocation", null) as string;
        string manifest = Path.GetFullPath(Path.Combine(root, @"..\..\appmanifest_1883260.acf"));
        if (!File.Exists(Path.Combine(root,"LittleNoah.exe")) || !File.Exists(manifest) ||
            !Regex.IsMatch(File.ReadAllText(manifest), "\"" + "installdir" + "\"\\s+\"" + Regex.Escape(dir.Name) + "\"", RegexOptions.IgnoreCase) ||
            (!String.IsNullOrEmpty(registered) && !String.Equals(new DirectoryInfo(registered).FullName.TrimEnd('\\'), dir.FullName.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)))
            throw new IOException("Open the launcher beside LittleNoah.exe in Steam > Manage > Browse local files.");
    }

    internal static void CheckRunningGame(string root)
    {
        foreach (var game in Process.GetProcessesByName("LittleNoah"))
            using (game)
            {
                string path = Path.GetFullPath(Path.Combine(root, "LittleNoah.exe"));
                string log = Path.Combine(root, "BepInEx", "LogOutput.log");
                if (String.Equals(game.MainModule.FileName, path, StringComparison.OrdinalIgnoreCase) &&
                    File.Exists(log) && File.GetLastWriteTime(log) >= game.StartTime)
                    using (var file = new FileStream(log, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    using (var reader = new StreamReader(file))
                        if (reader.ReadToEnd().Contains("Loading [NoahCoop " + Expected + "]")) continue;
                throw new IOException("Close Little Noah and try again so the game loads the verified mod.");
            }
    }

    internal void Repair(string root)
    {
        if (Healthy) return;
        Updates.EnsureGameClosed();
        string plugin = Path.Combine(root, Updates.PluginPath);
        Directory.CreateDirectory(Path.GetDirectoryName(plugin));
        string suffix = "." + Guid.NewGuid().ToString("N");
        if (Version != Expected)
        {
            string temp = plugin + suffix + ".tmp";
            try
            {
                using (var src = typeof(ModInstall).Assembly.GetManifestResourceStream("BundledPlugin"))
                using (var dest = File.Create(temp)) src.CopyTo(dest);
                if (File.Exists(plugin)) File.Replace(temp, plugin, plugin + suffix + ".bak");
                else File.Move(temp, plugin);
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
        }
        foreach (var duplicate in Extra) File.Move(duplicate, duplicate + suffix + ".disabled");
        if (!Inspect(root).Healthy) throw new IOException("Mod repair could not be verified.");
    }
}

