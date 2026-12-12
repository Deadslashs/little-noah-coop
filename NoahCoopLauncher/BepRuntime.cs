using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Security.Cryptography;

internal static class BepRuntime
{
    const string Url = "https://builds.bepinex.dev/projects/bepinex_be/793/BepInEx-Unity.IL2CPP-win-x64-6.0.0-be.793%2Bdbc82f0.zip";
    const string Digest = "5B63D7D0E92A2448CCD13B738FF95FF1CC1026C6D718555D4DF8E6C824953AC4";
    const int PackageSize = 34339235;

    static string Hash(string path)
    {
        using (var input = File.OpenRead(path))
        using (var sha = SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(input)).Replace("-", "");
    }

    static bool ConfigWorks(string path)
    {
        bool general = false, enabled = false, target = false;
        foreach (string raw in File.ReadLines(path))
        {
            string line = raw.Trim();
            if (line.StartsWith("[")) general = line.Equals("[General]", StringComparison.OrdinalIgnoreCase);
            if (!general) continue;
            string[] pair = line.Split(new[] {'='}, 2);
            if (pair.Length != 2) continue;
            string key = pair[0].Trim().ToLowerInvariant(), value = pair[1].Trim();
            if (key == "enabled") enabled = value.Equals("true", StringComparison.OrdinalIgnoreCase);
            if (key == "target_assembly") target = value.Replace('\\','/').Equals("BepInEx/core/BepInEx.Unity.IL2CPP.dll", StringComparison.OrdinalIgnoreCase);
        }
        return enabled && target;
    }

    static IEnumerable<string> Needed(string root)
    {
        using (var reader = new StreamReader(typeof(BepRuntime).Assembly.GetManifestResourceStream("Runtime793")))
            while (!reader.EndOfStream)
            {
                string line = reader.ReadLine(), name = line.Substring(65), path = Path.Combine(root, name);
                if (!File.Exists(path) || !(name == "doorstop_config.ini" ? ConfigWorks(path) : Hash(path) == line.Substring(0,64)))
                    yield return name;
            }
    }
    internal static bool IsReady(string root)
    {
        foreach (var file in Needed(root)) return false;
        return true;
    }

    internal static void Ensure(string root)
    {
        if (IsReady(root)) return;
        Updates.EnsureGameClosed();
        string dir = Updates.Stage(root);
        Directory.CreateDirectory(dir);
        string zip = Path.Combine(dir, "runtime-" + Guid.NewGuid().ToString("N") + ".zip");
        try
        {
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            var request = (HttpWebRequest)WebRequest.Create(Url);
            request.Timeout = request.ReadWriteTimeout = 60000;
            using (var response = request.GetResponse())
            using (var input = response.GetResponseStream())
            using (var output = File.Create(zip))
            {
                byte[] buffer = new byte[81920];
                int count;
                while ((count = input.Read(buffer, 0, buffer.Length)) > 0)
                {
                    if (output.Length + count > PackageSize) throw new InvalidDataException("Unexpected BepInEx download size.");
                    output.Write(buffer, 0, count);
                }
            }
            Install(root, zip);
        }
        finally { if (File.Exists(zip)) File.Delete(zip); }
    }

    internal static void Install(string root, string zip)
    {
        if (Hash(zip) != Digest) throw new InvalidDataException("BepInEx download failed verification. Click Join or Host to retry.");
        Updates.EnsureGameClosed();
        string backup = Path.Combine(Updates.Stage(root), "runtime-backup-" + Guid.NewGuid().ToString("N"));
        using (var package = ZipFile.OpenRead(zip))
            foreach (string name in Needed(root))
            {
                string dest = Path.Combine(root, name);
                string temp = Path.Combine(Updates.Stage(root), Path.GetRandomFileName());
                Directory.CreateDirectory(Updates.Stage(root));
                Directory.CreateDirectory(Path.GetDirectoryName(dest));
                try
                {
                    package.GetEntry(name).ExtractToFile(temp);
                    if (File.Exists(dest))
                    {
                        Directory.CreateDirectory(backup);
                        string previous = Path.Combine(backup, Path.GetRandomFileName());
                        File.AppendAllText(Path.Combine(backup, "files.txt"), Path.GetFileName(previous) + " " + name + Environment.NewLine);
                        File.Replace(temp, dest, previous);
                    }
                    else File.Move(temp, dest);
                }
                finally { if (File.Exists(temp)) File.Delete(temp); }
            }
        if (!IsReady(root)) throw new IOException("BepInEx installation is incomplete. Click Join or Host to retry.");
    }
}
