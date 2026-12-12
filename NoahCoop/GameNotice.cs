using System;
using Game;
using TMPro;
using UnityEngine;

namespace NoahCoop
{
    // Shows co-op messages in the game's own information banner (the one that announces
    // "FOES DEFEATED!"), so they look and animate like the game's own text.
    internal static class GameNotice
    {
        static InformationCutinView view;
        static TMP_Text main, glow;
        static string oldMain, oldGlow, current;
        static float until;
        static bool showing;
        static Font font;

        // The game's HUD font, for the small status line drawn with IMGUI.
        internal static Font HudFont
        {
            get
            {
                if (font != null && !font.WasCollected) return font;
                font = null;
                foreach (var f in Resources.FindObjectsOfTypeAll<Font>())
                    if (f.name == "FOT-HummingStd-E") { font = f; break; }
                return font;
            }
        }

        internal static bool Show(string text, float seconds = 3f)
        {
            try
            {
                float now = Time.realtimeSinceStartup;
                if (showing && current == text) { until = now + seconds + 1.5f; return true; }
                if (view == null || view.WasCollected)
                {
                    view = null; main = glow = null;
                    foreach (var v in Resources.FindObjectsOfTypeAll<InformationCutinView>())
                        if (v.gameObject.scene.IsValid()) { view = v; break; }
                    if (view == null) return false;
                    foreach (var t in view.GetComponentsInChildren<TMP_Text>(true))
                        if (t.name == "Text") main = t; else if (t.name == "Text_Glow") glow = t;
                }
                if (main == null) return false;
                // Never cut off the game's own announcement.
                if (!showing && view.gameObject.activeInHierarchy && !view.IsEnded()) return false;
                if (!showing) { oldMain = main.text; oldGlow = glow?.text; }
                view.gameObject.SetActive(true);
                view.Play(seconds);
                main.text = text;
                if (glow != null) glow.text = text;
                showing = true; current = text; until = now + seconds + 1.5f;
                return true;
            }
            catch (Exception e)
            {
                Plugin.L.LogWarning("[online] Game banner unavailable: " + e.Message);
                return false;
            }
        }

        internal static void Tick()
        {
            if (!showing) return;
            if (view == null || view.WasCollected) { showing = false; return; }
            if (Time.realtimeSinceStartup < until && !view.IsEnded()) return;
            if (main != null && !main.WasCollected && main.text == current) main.text = oldMain;
            if (glow != null && !glow.WasCollected && glow.text == current) glow.text = oldGlow;
            showing = false; current = null;
        }
    }
}
