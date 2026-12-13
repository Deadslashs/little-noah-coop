# Pure comparison of two complete "enemies" reports from the same room.
function Compare-EnemyReplication([string[]]$HostRows, [string[]]$GuestRows) {
    $live = @{Host=@{}; Guest=@{}}
    $counts = @{Host=0; Guest=0}
    $issues = [Collections.Generic.List[string]]::new()
    $complete = $true
    $room = $null
    foreach ($role in 'Host','Guest') {
        $rows = if ($role -eq 'Host') { $HostRows } else { $GuestRows }
        $rows = @($rows | Where-Object { $_ })
        if (!$rows.Count -or $rows[-1] -notmatch '^(\d+) total room=([0-9A-F]{16})$' -or [int]$Matches[1] -ne ($rows.Count-1)) {
            $issues.Add("$role incomplete report")
            $complete = $false
            continue
        }
        if ($Matches[2] -eq '0000000000000000' -or ($room -and $room -ne $Matches[2])) {
            $issues.Add("$role unknown or mismatched WorldSync room")
            $complete = $false
        }
        $room = $Matches[2]
        for ($i=0; $i -lt $rows.Count-1; $i++) {
            if ($rows[$i] -notmatch '^(.+?) id=(\S+) at .*? hp=(\S+) paramDead=\S* death=(True|False) active=(True|False)\b') {
                $issues.Add("$role unreadable row $i")
                $complete = $false
                continue
            }
            if ($Matches[4] -eq 'True' -or $Matches[5] -eq 'False') { continue }
            $counts[$role]++
            $name,$id,$hp = $Matches[1],$Matches[2],$Matches[3]
            if ($id -notmatch '^[0-9A-F]{32}$') { $issues.Add("$role missing ID for $name"); continue }
            if ($live[$role].ContainsKey($id)) { $issues.Add("$role duplicate ID $id"); continue }
            $live[$role][$id] = "$name hp=$hp"
            if ($hp -eq '-') { $issues.Add("$role missing HP for $id") }
        }
    }
    if ($complete) {
        foreach ($id in $live.Host.Keys) {
            if (!$live.Guest.ContainsKey($id)) { $issues.Add("missing on guest $id") }
            elseif ($live.Host[$id] -cne $live.Guest[$id]) {
                $issues.Add("$id host=$($live.Host[$id]) guest=$($live.Guest[$id])")
            }
        }
        foreach ($id in $live.Guest.Keys) {
            if (!$live.Host.ContainsKey($id)) { $issues.Add("extra on guest $id") }
        }
    }
    [pscustomobject]@{ Room=$room; Counts=$counts; Complete=$complete; Issues=$issues.ToArray(); Live=$live }
}
