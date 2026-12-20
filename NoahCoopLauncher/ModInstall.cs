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
    readonly bool development;
    bool accepted;
    ModInstall(bool development) { this.development = development; }
    internal string Version;
    internal readonly List<string> Extra = new List<string>();
    internal bool Healthy { get { return accepted && Extra.Count == 0; } }

    static string Hash(Stream input)
    {
        using (var sha = SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(input)).Replace("-", "");
    }

    internal static ModInstall Inspect(string root, bool development)
    {
        var result = new ModInstall(development) { Version = "missing" };
        string plugin = Path.GetFullPath(Path.Combine(root, Updates.PluginPath));
        if (File.Exists(plugin))
        {
            string digest;
            using (var input = File.OpenRead(plugin)) digest = Hash(input);
            result.accepted = digest == BuildInfo.Sha256;
            result.Version = result.accepted ? BuildInfo.Version : "unrecognized";
            if (!result.accepted)
            using (var versions = new StreamReader(typeof(ModInstall).Assembly.GetManifestResourceStream("PluginVersions")))
                while (!versions.EndOfStream)
                {
                    var row = versions.ReadLine().Split(' ');
                    if (row[0] == digest) { result.Version = row[1]; break; }
                }
            if (development && !result.accepted)
            {
                try
                {
                    var name = AssemblyName.GetAssemblyName(plugin);
                    var fileVersion = FileVersionInfo.GetVersionInfo(plugin).FileVersion;
                    System.Version parsed;
                    if (name.Name == "NoahCoop" && System.Version.TryParse(fileVersion, out parsed)
                        && parsed.Build >= 0 && parsed.Revision == -1)
                    {
                        result.Version = fileVersion;
                        result.accepted = true;
                    }
                }
                catch (BadImageFormatException) { }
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

    // Step 13 tests: a development launcher started with --test-root runs from a test copy of the game.
    internal static bool TestRoot;

    internal static void CheckGameFolder(string root)
    {
        if (TestRoot)
        {
            if (!File.Exists(Path.Combine(root, "LittleNoah.exe"))) throw new IOException("The test root has no LittleNoah.exe.");
            return;
        }
        var dir = new DirectoryInfo(root);
        string registered = Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 1883260", "InstallLocation", null) as string
            ?? Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 1883260", "InstallLocation", null) as string;
        string manifest = Path.GetFullPath(Path.Combine(root, @"..\..\appmanifest_1883260.acf"));
        if (!File.Exists(Path.Combine(root,"LittleNoah.exe")) || !File.Exists(manifest) ||
            !Regex.IsMatch(File.ReadAllText(manifest), "\"" + "installdir" + "\"\\s+\"" + Regex.Escape(dir.Name) + "\"", RegexOptions.IgnoreCase) ||
            (!String.IsNullOrEmpty(registered) && !String.Equals(new DirectoryInfo(registered).FullName.TrimEnd('\\'), dir.FullName.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)))
            throw new IOException("Open the launcher beside LittleNoah.exe in Steam > Manage > Browse local files.");
    }

    // The co-op server's own copy (serverCopy) is not P1's game: Host Co-op runs it alongside.
    internal static void CheckRunningGame(string root, string version, string serverCopy)
    {
        foreach (var game in Process.GetProcessesByName("LittleNoah"))
            using (game)
            {
                string path = Path.GetFullPath(Path.Combine(root, "LittleNoah.exe"));
                if (serverCopy != null && game.MainModule.FileName.StartsWith(Path.GetFullPath(serverCopy).TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase)) continue;
                string log = Path.Combine(root, "BepInEx", "LogOutput.log");
                if (String.Equals(game.MainModule.FileName, path, StringComparison.OrdinalIgnoreCase) &&
                    File.Exists(log) && File.GetLastWriteTime(log) >= game.StartTime)
                    using (var file = new FileStream(log, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    using (var reader = new StreamReader(file))
                        if (reader.ReadToEnd().Contains("Loading [NoahCoop " + version + "]")) continue;
                throw new IOException("Close Little Noah and try again so the game loads the verified mod.");
            }
    }

    internal string Prepare(string root)
    {
        if (Healthy) return Version;
        if (development) throw new IOException("Development mode needs one local NoahCoop build. Rebuild the plugin and remove extra copies. No repair was attempted.");
        Updates.EnsureGameClosed();
        string plugin = Path.Combine(root, Updates.PluginPath);
        Directory.CreateDirectory(Path.GetDirectoryName(plugin));
        string suffix = "." + Guid.NewGuid().ToString("N");
        if (!accepted)
        {
            string temp = plugin + suffix + ".tmp";
            try
            {
                using (var src = typeof(ModInstall).Assembly.GetManifestResourceStream("BundledPlugin"))
                using (var dest = File.Create(temp)) src.CopyTo(dest);
                using (var input = File.OpenRead(temp))
                    if (Hash(input) != BuildInfo.Sha256) throw new InvalidDataException("Bundled plugin failed verification.");
                if (File.Exists(plugin)) File.Replace(temp, plugin, plugin + suffix + ".bak");
                else File.Move(temp, plugin);
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
        }
        foreach (var duplicate in Extra) File.Move(duplicate, duplicate + suffix + ".disabled");
        if (!Inspect(root, false).Healthy) throw new IOException("Mod repair could not be verified.");
        return BuildInfo.Version;
    }
}

