using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Reflection;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Security.Cryptography;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyVersion(BuildInfo.Version)]
internal static class Updates
{
    const string Repo = "Deadslashs/little-noah-coop";
    const string StageName = ".NoahCoopUpdate";
    internal const string LauncherName = "NoahCoopLauncher.exe";
    internal const string PluginPath = "BepInEx/plugins/NoahCoop/NoahCoop.dll";
    internal static readonly Version Current = new Version(BuildInfo.Version);

    [DataContract] internal class Asset {
        [DataMember] public string name { get; set; }
        [DataMember] public string digest { get; set; }
        [DataMember] public long size { get; set; }
    }
    [DataContract] internal class Release {
        [DataMember] public string tag_name { get; set; }
        [DataMember] public bool draft { get; set; }
        [DataMember] public bool prerelease { get; set; }
        [DataMember] public Asset[] assets { get; set; }
    }
    internal static string Stage(string root) { return Path.Combine(root, StageName); }
    internal static Release Latest()
    {
        ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
        using (var response = Request("https://api.github.com/repos/" + Repo + "/releases/latest"))
        using (var stream = response.GetResponseStream())
            return (Release)new DataContractJsonSerializer(typeof(Release)).ReadObject(stream);
    }
    static WebResponse Request(string url)
    {
        var request = (HttpWebRequest)WebRequest.Create(url);
        request.UserAgent = "NoahCoopLauncher/" + Current;
        request.Timeout = 20000;
        request.ReadWriteTimeout = 30000;
        return request.GetResponse();
    }
    internal static Asset NewAsset(Release release)
    {
        Version v;
        if (release == null || release.draft || release.prerelease || release.tag_name == null ||
            !release.tag_name.StartsWith("v") || !Version.TryParse(release.tag_name.Substring(1), out v) ||
            release.tag_name != "v" + v || v <= Current) return null;
        string name = "NoahCoop-" + v + "-Windows-x64.zip";
        var asset = Array.Find(release.assets ?? new Asset[0], item => item != null && item.name == name);
        if (asset == null || asset.size <= 0 || asset.size > 128L*1024*1024 ||
            !System.Text.RegularExpressions.Regex.IsMatch(asset.digest ?? "", @"\Asha256:[0-9a-fA-F]{64}\z"))
            throw new InvalidDataException("The release has no verified Windows update package.");
        return asset;
    }
    internal static void Download(string root, Release release, Asset asset)
    {
        string dir = Stage(root);
        Directory.CreateDirectory(dir);
        string zip = Path.Combine(dir, "package.zip");
        using (var response = Request("https://github.com/" + Repo + "/releases/download/" + release.tag_name + "/" + asset.name))
        using (var source = response.GetResponseStream())
        using (var output = File.Create(zip))
        {
            byte[] buffer = new byte[81920];
            int read;
            while ((read = source.Read(buffer, 0, buffer.Length)) > 0)
            {
                if (output.Length + read > asset.size) throw new InvalidDataException("Unexpected download size.");
                output.Write(buffer, 0, read);
            }
        }
        StagePackage(dir, zip, asset);
    }
    internal static void StagePackage(string dir, string zip, Asset asset)
    {
        using (var input = File.OpenRead(zip))
        using (var hash = SHA256.Create())
        {
            string digest = "sha256:" + BitConverter.ToString(hash.ComputeHash(input)).Replace("-", "");
            if (input.Length != asset.size || !String.Equals(digest, asset.digest, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("The downloaded ZIP failed verification.");
        }
        using (var archive = ZipFile.OpenRead(zip))
        {
            foreach (var path in new[] { LauncherName, PluginPath })
            {
                var entry = archive.GetEntry(path);
                if (entry == null || entry.Length <= 0 || entry.Length > 64L*1024*1024)
                    throw new InvalidDataException("Missing or invalid update file: " + path);
                entry.ExtractToFile(Path.Combine(dir, Path.GetFileName(path) + ".new"), true);
            }
        }
    }
    internal static void EnsureGameClosed()
    {
        foreach (var p in Process.GetProcessesByName("LittleNoah"))
            using (p) throw new IOException("Close Little Noah before installing the update.");
    }
    // Both old files are backed up before the journal is written. Recovery is idempotent.
    internal static void Recover(string root)
    {
        string dir = Stage(root), journal = Path.Combine(dir, "installing");
        if (!File.Exists(journal)) return;
        foreach (var path in new[] { PluginPath, LauncherName })
        {
            string dest = Path.Combine(root, path);
            string restore = Path.Combine(dir, Path.GetFileName(path) + ".restore");
            File.Copy(Path.Combine(dir, Path.GetFileName(path) + ".old"), restore, true);
            File.Replace(restore, dest, null);
        }
        File.Delete(journal);
    }
    internal static void Install(string root)
    {
        string dir = Stage(root), journal = Path.Combine(dir, "installing");
        Recover(root);
        foreach (var path in new[] { PluginPath, LauncherName })
            File.Copy(Path.Combine(root, path), Path.Combine(dir, Path.GetFileName(path) + ".old"), true);
        File.WriteAllText(journal, "installing");
        try
        {
            foreach (var path in new[] { PluginPath, LauncherName })
                File.Replace(Path.Combine(dir, Path.GetFileName(path) + ".new"), Path.Combine(root, path), null);
            File.Delete(journal);
        }
        catch { Recover(root); throw; }
    }
    internal static void StartHelper(string root, bool recover)
    {
        string dir = Stage(root);
        Directory.CreateDirectory(dir);
        string helper = Path.Combine(dir, "ApplyUpdate.exe");
        File.Copy(Path.Combine(root, LauncherName), helper, true);
        Process.Start(new ProcessStartInfo(helper, (recover ? "--recover " : "--apply ") + Process.GetCurrentProcess().Id)
            { UseShellExecute = false, WorkingDirectory = root });
    }
    internal static void RunHelper(string mode, int parent)
    {
        var dir = new DirectoryInfo(AppDomain.CurrentDomain.BaseDirectory);
        if (dir.Name != StageName || dir.Parent == null) return;
        string root = dir.Parent.FullName;
        try
        {
            try { using (var p = Process.GetProcessById(parent)) if (!p.WaitForExit(15000)) throw new IOException("Launcher is still open."); }
            catch (ArgumentException) { }
            using (var gate = new Mutex(false, MutexName(root)))
            {
                bool acquired;
                try { acquired = gate.WaitOne(15000); } catch (AbandonedMutexException) { acquired = true; }
                if (!acquired) throw new IOException("Another launcher is open.");
                try { EnsureGameClosed(); if (mode == "--recover") Recover(root); else Install(root); }
                finally { gate.ReleaseMutex(); }
            }
            Process.Start(new ProcessStartInfo(Path.Combine(root, LauncherName)) { WorkingDirectory = root });
        }
        catch (Exception ex) { MessageBox.Show(ex.Message, "Little Noah Co-op update"); }
    }
    internal static string MutexName(string root)
    {
        using (var sha = SHA256.Create())
            return "Local\\NoahCoop-" + BitConverter.ToString(sha.ComputeHash(System.Text.Encoding.UTF8.GetBytes(
                Path.GetFullPath(root).TrimEnd(Path.DirectorySeparatorChar).ToUpperInvariant()))).Replace("-", "");
    }
}

