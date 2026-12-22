using System;
using System.Collections.Generic;
using UnityEngine;

namespace NoahCoop
{
    // The game's own menu pieces for the co-op lobby panel: its dialog frame, buttons, input box, button icons and menu
    // fonts, used from the running game's memory. Nothing is copied into the mod. Where the game has not loaded them,
    // plain paper-colored areas stand in, so the panel stays readable.
    internal static class MenuArt
    {
        internal const string Dialog = "UI_bg_dialog_s_b00", Field = "UI_bg_dialog_or", Note = "UI_bg_keyhelp",
            Button = "UI_tab_normal", Chosen = "UI_tab_selected";
        internal static readonly Color Ink = new Color(73 / 255f, 54 / 255f, 50 / 255f, 1f), Faint = new Color(.55f, .47f, .42f, 1f);
        static readonly Color Paper = new Color(1f, .97f, .91f, 1f);

        static readonly Dictionary<string, Sprite> sprites = new();
        static Font title, body;
        static float nextSearch;
        static bool failed, fontFails;

        static bool Gone(UnityEngine.Object o) => o == null || o.WasCollected;

        static Sprite Find(string name)
        {
            if (sprites.TryGetValue(name, out var s) && !Gone(s) && !Gone(s.texture)) return s;
            if (Time.realtimeSinceStartup < nextSearch) return null;
            nextSearch = Time.realtimeSinceStartup + 2;
            sprites.Clear();
            foreach (var found in Resources.FindObjectsOfTypeAll<Sprite>())
            {
                string n = found.name;
                if (n is Dialog or Field or Note or Button or Chosen || n.StartsWith("UI_btns_", StringComparison.Ordinal)) sprites[n] = found;
            }
            return sprites.TryGetValue(name, out s) ? s : null;
        }

        // Draws a sprite into the area. Its stretch borders keep their shape, as in the game's own menus.
        internal static bool Draw(string name, Rect area, float scale)
        {
            var s = failed ? null : Find(name);
            if (s != null)
            {
                try { Slices(s, area, scale); return true; }
                catch (Exception e) { failed = true; Plugin.L.LogWarning("[panel] The game's menu art cannot be drawn: " + e.Message); }
            }
            return false;
        }
        internal static void DrawOr(string name, Rect area, float scale, bool dark = false)
        {
            if (Draw(name, area, scale)) return;
            var old = GUI.color;
            GUI.color = dark ? Ink : Paper;
            GUI.DrawTexture(area, Texture2D.whiteTexture);
            GUI.color = old;
        }

        static void Slices(Sprite s, Rect area, float scale)
        {
            var t = s.texture; var r = s.textureRect; var b = s.border;   // left, bottom, right, top
            // A piece without borders above and below is stretched as a whole that way, and its ends keep their proportion.
            if (b.y == 0 && b.w == 0) scale = area.height / r.height;
            float l = Mathf.Min(b.x * scale, area.width / 2), rr = Mathf.Min(b.z * scale, area.width / 2);
            float top = Mathf.Min(b.w * scale, area.height / 2), bottom = Mathf.Min(b.y * scale, area.height / 2);
            var x = new[] { area.x, area.x + l, area.xMax - rr, area.xMax };
            var y = new[] { area.y, area.y + top, area.yMax - bottom, area.yMax };
            // Whole pixels, or a seam shows between the pieces; half a texel inside, or the sheet's neighbours do.
            for (int i = 0; i < 4; i++) { x[i] = Mathf.Round(x[i]); y[i] = Mathf.Round(y[i]); }
            var u = new[] { r.x + .5f, r.x + b.x, r.xMax - b.z, r.xMax - .5f };
            var v = new[] { r.yMax - .5f, r.yMax - b.w, r.y + b.y, r.y + .5f };
            for (int i = 0; i < 3; i++)
                for (int j = 0; j < 3; j++)
                {
                    if (x[i + 1] - x[i] < .01f || y[j + 1] - y[j] < .01f) continue;
                    // GUI.DrawTextureWithTexCoords fails in this game's build, so the whole sheet is drawn behind a clip.
                    float w = x[i + 1] - x[i], h = y[j + 1] - y[j];
                    float kx = w / Mathf.Max(u[i + 1] - u[i], .01f), ky = h / Mathf.Max(v[j] - v[j + 1], .01f);
                    GUI.BeginClip(new Rect(x[i], y[j], w, h));
                    try { GUI.DrawTexture(new Rect(-u[i] * kx, -(t.height - v[j]) * ky, t.width * kx, t.height * ky), t); }
                    finally { GUI.EndClip(); }
                }
        }

        static Font Load(ref Font font, string name)
        {
            if (!Gone(font)) return font;
            font = null;
            foreach (var f in Resources.FindObjectsOfTypeAll<Font>()) if (f.name == name) { font = f; break; }
            return font;
        }

        // Text in the game's heading or body font. Borrows the skin's label style and gives it back unchanged
        // (new GUIStyle() is stripped from this game).
        internal static void Text(Rect area, string text, float size, Color color, bool heading = false)
        {
            var style = GUI.skin.label;
            Font oldFont = null; bool fontSet = false;
            int oldSize = style.fontSize; var oldAlign = style.alignment; bool oldWrap = style.wordWrap, oldRich = style.richText;
            var oldColor = GUI.contentColor;
            try
            {
                var font = heading ? Load(ref title, "FOT-HummingStd-E") : Load(ref body, "FOT-SeuratCapiePro-B");
                if (font != null && !fontFails)
                {
                    try { oldFont = style.font; style.font = font; fontSet = true; }
                    catch (Exception e) { fontFails = true; Plugin.L.LogWarning("[panel] The panel keeps the default font: " + e.Message); }
                }
                style.fontSize = Mathf.Max(8, Mathf.RoundToInt(size)); style.alignment = TextAnchor.MiddleCenter; style.wordWrap = true; style.richText = false;
                GUI.contentColor = color;
                GUI.Box(area, text, style);
            }
            finally
            {
                if (fontSet) style.font = oldFont;
                style.fontSize = oldSize; style.alignment = oldAlign; style.wordWrap = oldWrap; style.richText = oldRich; GUI.contentColor = oldColor;
            }
        }

        // One of the game's buttons. The icon names a controller button; without a controller the key is written out.
        internal static bool Press(Rect area, string label, string icon, string key, float scale, bool primary)
        {
            var e = Event.current;
            bool lit = primary || area.Contains(e.mousePosition);
            DrawOr(lit ? Chosen : Button, area, scale, !lit);
            float side = 44 * scale;
            var words = area;
            if (icon != null)
            {
                var spot = new Rect(area.x + 58 * scale, area.y + (area.height - side) / 2, side, side);
                if (Draw(icon, spot, scale)) words = new Rect(spot.xMax, area.y, area.xMax - 40 * scale - spot.xMax, area.height);
                else icon = null;
            }
            Text(words, icon != null ? label : $"{label}  ({key})", 25 * scale, lit ? Ink : Color.white, true);
            if (e.type != EventType.MouseDown || e.button != 0 || !area.Contains(e.mousePosition)) return false;
            e.Use();
            return true;
        }
    }
}