using System;
using System.Linq;
using System.Text.RegularExpressions;
using HarmonyLib;
using UnityEngine;

// QA only: the in-game lobby panel and the game's own menu art.
//   panel art <regex>      sprites and fonts in memory whose name matches
//   panel join|host|close  opens or closes the lobby panel without asking Steam for anything
//   panel id <digits>      the ID the join panel shows
//   panel say <text>       the message it shows
//   panel pad <layout>     adds a made-up controller, so the panel shows that controller's buttons
internal static class PanelAudit
{
    static Type Lobby => Type.GetType("NoahCoop.SteamLobby, NoahCoop", true);
    internal static bool Handle(string cmd)
    {
        if (!cmd.StartsWith("panel ", StringComparison.Ordinal)) return false;
        try { Do(cmd.Substring(6).Trim()); }
        catch (Exception e) { DriverLoop.Log("panel: failed: " + e.GetBaseException()); }
        return true;
    }

    static void Do(string what)
    {
        if (what.StartsWith("art ", StringComparison.Ordinal))
        {
            var wanted = new Regex(what.Substring(4), RegexOptions.IgnoreCase);
            int n = 0;
            foreach (var s in Resources.FindObjectsOfTypeAll<Sprite>().OrderBy(s => s.name))
            {
                if (!wanted.IsMatch(s.name) || n++ > 150) continue;
                string at; try { at = s.textureRect.ToString("F0"); } catch (Exception e) { at = e.GetType().Name; }
                DriverLoop.Log($"panel: sprite {s.name} rect {s.rect.ToString("F0")} in {s.texture?.name} {s.texture?.width}x{s.texture?.height} at {at} border {s.border.ToString("F0")} packed {s.packed}");
            }
            foreach (var f in Resources.FindObjectsOfTypeAll<Font>()) DriverLoop.Log("panel: font " + f.name);
            DriverLoop.Log($"panel: {n} sprites match");
            return;
        }
        if (what.StartsWith("id ", StringComparison.Ordinal)) AccessTools.Field(Lobby, "joinId").SetValue(null, what.Substring(3));
        else if (what.StartsWith("say ", StringComparison.Ordinal)) AccessTools.Method(Lobby, "Report").Invoke(null, new object[] { what.Substring(4) });
        else if (what.StartsWith("pad ", StringComparison.Ordinal)) { var d = UnityEngine.InputSystem.InputSystem.AddDevice(what.Substring(4)); d.MakeCurrent(); }
        else if (what is "join" or "host") AccessTools.Method(Lobby, "OpenPanel").Invoke(null, new object[] { what == "join" });
        else if (what == "close") AccessTools.Method(Lobby, "ClosePanel").Invoke(null, null);
        else { DriverLoop.Log("panel: what?"); return; }
        DriverLoop.Log("panel: done " + what.Split(' ')[0]);
    }
}