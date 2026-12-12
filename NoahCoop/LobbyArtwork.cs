using System;
using System.IO;
using BepInEx;
using UnityEngine;

namespace NoahCoop
{
    internal static class LobbyArtwork
    {
        static bool loaded, simpleBanner;
        static Texture2D hero, logo;

        static Texture2D Load(string folder, string file)
        {
            var path = Path.Combine(folder, file);
            if (!File.Exists(path)) return null;
            var texture = new Texture2D(2, 2, TextureFormat.RGBA32, false);
            if (ImageConversion.LoadImage(texture, File.ReadAllBytes(path), true)) return texture;
            UnityEngine.Object.Destroy(texture);
            return null;
        }

        internal static void Draw(Rect banner, Rect crest)
        {
            if (!loaded)
            {
                loaded = true;
                try
                {
                    var library = Path.GetFullPath(Path.Combine(Paths.GameRootPath, "..", "..", ".."));
                    var steam = !OperatingSystem.IsWindows() ? library : Microsoft.Win32.Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam", "SteamPath", library) as string ?? library;
                    var folder = Path.Combine(steam, "appcache", "librarycache", "1883260");
                    hero = Load(folder, "library_hero.jpg");
                    logo = Load(folder, "logo.png");
                }
                catch (Exception ex) { Plugin.L.LogWarning("Lobby artwork: " + ex.Message); }
            }
            if (hero != null)
            {
                // Crop the panoramic airship art to the banner without stretching it.
                float fraction = Mathf.Min(1, (float)hero.width / hero.height * banner.height / banner.width);
                if (!simpleBanner)
                {
                    try { GUI.DrawTextureWithTexCoords(banner, hero, new Rect(0, (1 - fraction) * .5f, 1, fraction), false); }
                    catch (NotSupportedException) { simpleBanner = true; }
                }
                if (simpleBanner) GUI.DrawTexture(banner, hero);
            }
            if (logo != null)
            {
                float fit = Mathf.Min(crest.width / logo.width, crest.height / logo.height);
                GUI.DrawTexture(new Rect(crest.x, crest.y + (crest.height - logo.height * fit) / 2,
                    logo.width * fit, logo.height * fit), logo);
            }
            else GUI.Box(crest, "Little Noah");
        }
    }
}
