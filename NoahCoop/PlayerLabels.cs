using System.Globalization;
using System.Text;
using Game;
using UnityEngine;

namespace NoahCoop
{
    internal static class PlayerLabels
    {
        internal static readonly Color Gold = new(1f, .84f, .48f);
        internal static readonly Color Sky = new(.54f, .88f, 1f);
        static readonly Color Ink = new(.08f, .13f, .23f, .92f);
        static readonly Color Health = new(.36f, .91f, .55f);
        static readonly Color Low = new(1f, .40f, .31f);
        static GUIStyle text;

        // Steam names can contain line breaks, direction overrides and markup.
        sealed class Caption
        {
            string source;
            int fontSize;
            float availableWidth;
            GUIContent content;

            internal GUIContent Fit(string name, string fallback, float width)
            {
                if (content != null && source == name && fontSize == text.fontSize && availableWidth == width) return content;
                source = name;
                fontSize = text.fontSize;
                availableWidth = width;
                var clean = new StringBuilder();
                foreach (var rune in (name ?? "").EnumerateRunes())
                {
                    if (clean.Length >= 64) break;
                    if (Rune.IsWhiteSpace(rune)) clean.Append(' ');
                    else if (!Rune.IsControl(rune) && Rune.GetUnicodeCategory(rune) != UnicodeCategory.Format)
                        clean.Append(rune.ToString());
                }
                string value = clean.ToString().Trim();
                if (value.Length == 0) value = fallback;
                content = new GUIContent(value);
                if (text.CalcSize(content).x <= width) return content;
                var elements = StringInfo.ParseCombiningCharacters(value);
                for (int i = elements.Length - 1; i >= 0; i--)
                {
                    content.text = value.Substring(0, elements[i]) + "…";
                    if (text.CalcSize(content).x <= width) break;
                }
                return content;
            }
        }

        static readonly Caption second = new();

        static bool Project(Camera camera, BattleCharaData actor, float scale, out Rect area)
        {
            area = default;
            if (actor == null || actor.WasCollected || !actor.gameObject.activeInHierarchy) return false;
            var feet = actor.transform.position;
            var top = actor.ColHitTopPosition;
            float height = top != null ? top.position.y - feet.y : 0f;
            if (height <= 0f) height = actor.mColHitOffset.y + actor.mColHitSize.y * .5f;
            var point = camera.WorldToScreenPoint(feet + Vector3.up * Mathf.Max(1.35f, height));
            if (!(point.z > 0 && point.x >= 0 && point.x <= Screen.width && point.y >= 0) ||
                camera.WorldToScreenPoint(feet).y > Screen.height) return false;
            float width = 134 * scale, margin = 5 * scale;
            float x = Mathf.Clamp(point.x - width / 2, margin, Screen.width - width - margin);
            float y = Mathf.Max(margin, Screen.height - point.y - 46 * scale);
            area = new Rect(Mathf.Round(x), Mathf.Round(y), width, 34 * scale);
            return true;
        }

        static void Fill(Rect rect, Color color)
        {
            GUI.color = color;
            GUI.DrawTexture(rect, Texture2D.whiteTexture);
        }

        static void Paint(Rect area, GUIContent name, int hp, int max, Color trim, float scale)
        {

            Fill(area, trim);
            float edge = Mathf.Max(1, Mathf.Round(scale));
            Fill(new Rect(area.x + edge, area.y + edge, area.width - 2 * edge, area.height - 2 * edge), Ink);
            GUI.color = Color.white;
            GUI.Box(new Rect(area.x, area.y, area.width, 23 * scale), name, text);

            var bar = new Rect(area.x + 6 * scale, area.y + 24 * scale, area.width - 12 * scale, 6 * scale);
            Fill(bar, new Color(.22f, .27f, .36f));
            if (max <= 0 || hp < 0)
            {
                // A neutral dash distinguishes unavailable health from a depleted bar.
                Fill(new Rect(bar.center.x - 5 * scale, bar.y + 2 * scale, 10 * scale, 2 * scale), Color.white);
                return;
            }
            float fraction = Mathf.Clamp01((float)hp / max);
            bar.width *= fraction;
            if (bar.width > 0) Fill(bar, fraction <= .25f ? Low : Health);
        }

        internal static void Draw(BattleCharaData other, string name2,
            int hp2, int max2)
        {
            if (Event.current.type != EventType.Repaint) return;
            var camera = GameMain.GetCurrent()?.GetCameraMng()?.GetCamera();
            if (camera == null || !camera.isActiveAndEnabled) camera = Camera.main;
            if (camera == null || !camera.isActiveAndEnabled) return;
            float scale = Mathf.Clamp(Mathf.Min(Screen.width / 1280f, Screen.height / 720f), .75f, 3f);
            if (!Project(camera, other, scale, out var b)) return;
            text = GUI.skin.label;
            var alignment = text.alignment;
            var richText = text.richText;
            var wrap = text.wordWrap;
            var fontSize = text.fontSize;
            var tint = GUI.color;
            var foreground = GUI.contentColor;
            try
            {
                text.alignment = TextAnchor.MiddleCenter;
                text.richText = false;
                text.wordWrap = false;
                text.fontSize = Mathf.RoundToInt(16 * scale);
                GUI.contentColor = SteamLobby.Hosting ? Sky : Gold;
                Paint(b, second.Fit(name2, SteamLobby.Hosting ? "P2" : "P1", b.width - 10 * scale), hp2, max2, SteamLobby.Hosting ? Sky : Gold, scale);
            }
            finally
            {
                GUI.color = tint;
                GUI.contentColor = foreground;
                text.alignment = alignment;
                text.richText = richText;
                text.wordWrap = wrap;
                text.fontSize = fontSize;
            }
        }
    }
}




