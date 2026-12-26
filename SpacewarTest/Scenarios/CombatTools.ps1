# v0.5.2-b step 01: what the combat tests share (Test-CombatBaseline.ps1 and CombatSandbox.ps1); later steps reuse it.
Add-Type -AssemblyName System.Drawing
if (-not ('NoahCombat.Shot' -as [type])) {
    Add-Type -Namespace NoahCombat -Name Shot -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
[DllImport("user32.dll")] public static extern bool IsHungAppWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
'@
}
# Without this a scaled display reports a smaller window than PrintWindow draws, and a picture holds only its top left.
[void][NoahCombat.Shot]::SetProcessDPIAware()

# What a window shows, written to a file. It fails without a window, with one that does not answer and with a blank picture.
function Save-CombatPicture([IntPtr]$window, [string]$file) {
    if ($window -eq [IntPtr]::Zero) { throw "No window for $(Split-Path $file -Leaf)" }
    if ($global:NoahGuard) { & $global:NoahGuard }   # before PrintWindow, which waits for ever on a stopped game
    for ($i = 0; [NoahCombat.Shot]::IsHungAppWindow($window); $i++) { if ($i -ge 60) { throw "The window for $(Split-Path $file -Leaf) does not answer for 60 s: the game is frozen" }; if ($global:NoahGuard) { & $global:NoahGuard }; Start-Sleep 1 }
    $r = New-Object NoahCombat.Shot+Rect
    if (![NoahCombat.Shot]::GetWindowRect($window, [ref]$r) -or $r.Right - $r.Left -lt 100 -or $r.Bottom - $r.Top -lt 100) { throw "The window for $(Split-Path $file -Leaf) has no size" }
    $bmp = New-Object Drawing.Bitmap ($r.Right - $r.Left), ($r.Bottom - $r.Top)
    $g = [Drawing.Graphics]::FromImage($bmp); $dc = $g.GetHdc()
    [void][NoahCombat.Shot]::PrintWindow($window, $dc, 2)
    $g.ReleaseHdc($dc); $g.Dispose()
    # The title bar aside: a picture of one or two colours shows no game.
    $colours = @{}
    for ($x = 10; $x -lt $bmp.Width - 10; $x += 16) { for ($y = 50; $y -lt $bmp.Height - 10; $y += 16) { $colours[$bmp.GetPixel($x, $y).ToArgb()] = $true } }
    $bmp.Save($file); $bmp.Dispose()
    if ($colours.Count -lt 8) { throw "The picture $(Split-Path $file -Leaf) is blank ($($colours.Count) colours)" }
    return [ordered]@{ file = Split-Path $file -Leaf; sha256 = (Get-FileHash -LiteralPath $file).Hash.Substring(0, 12); colours = $colours.Count }
}

# A test game has a console window too, which Windows sometimes names as the process's main one: a player's window is the
# engine's own. Replaces MoveTracks.ps1's Window.
if (!('NoahCombat.Find' -as [type])) { Add-Type -Namespace NoahCombat -Name Find -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string className, IntPtr title); [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);' }
function Game-Window([int]$process) {
    $w = [IntPtr]::Zero
    while (($w = [NoahCombat.Find]::FindWindowEx([IntPtr]::Zero, $w, 'UnityWndClass', [IntPtr]::Zero)) -ne [IntPtr]::Zero) {
        [uint32]$owner = 0; [void][NoahCombat.Find]::GetWindowThreadProcessId($w, [ref]$owner)
        if ($owner -eq $process) { return $w }
    }
    return [IntPtr]::Zero
}
function Window([string]$who) { Game-Window $(if ($who -eq 'P1') { @(Games)[0].ProcessId } else { $p2.Id }) }

function Read-Combat([string]$folder, [string]$pattern = '.') { @(Read-ServerLogLines -Path (Join-Path $folder 'combat.log') | Where-Object { $_ -match $pattern }) }
function Value([string]$line, [string]$name) { [regex]::Match($line, "\s$name=(\S*)").Groups[1].Value }

# One capture of the sandbox: capture-<tag>.json with both windows, all three processes' logs, the builds, the room each
# process is in and the save hashes. Uses the names of TwoGames.ps1 and MoveTracks.ps1. Fails on anything missing.
function Capture-Sandbox([string]$tag) {
    $capture = [ordered]@{ tag = $tag; utc = [DateTime]::UtcNow.ToString('O'); windows = [ordered]@{}; logs = [ordered]@{}; build = $observed.build; rooms = [ordered]@{}; saves = [ordered]@{} }
    foreach ($w in 'P1', 'P2') { $capture.windows[$w] = Save-CombatPicture (Window $w) (Join-Path $pictures "$tag-$w.png") }
    $files = [ordered]@{
        P1 = @($gameLogs['mod.log'], $gameLogs['trace.log'], (Join-Path $drivers.P1 'combat.log'))
        P2 = @($guestLogs['mod.log'], $guestLogs['trace.log'], (Join-Path $drivers.P2 'combat.log'))
        server = @((Join-Path $serverCopy 'BepInEx\NoahCoop-server.log'), $serverTrace, (Join-Path $drivers.server 'combat.log'))
    }
    foreach ($w in $files.Keys) {
        $capture.logs[$w] = @(foreach ($f in $files[$w]) {
            $lines = @(Read-ServerLogLines -Path $f)
            if (!$lines.Count) { throw "$w has no log $(Split-Path $f -Leaf)" }
            $bytes = [Text.Encoding]::UTF8.GetBytes(($lines -join "`n"))
            [ordered]@{ file = Split-Path $f -Leaf; bytes = (Get-Item -LiteralPath $f).Length; lines = $lines.Count; sha256 = ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($bytes)) -replace '-').Substring(0, 12) }
        })
    }
    foreach ($w in 'P1', 'P2', 'server') {
        $reply = if ($w -eq 'server') { [void](Driver 'combat address' 'combat: address'); @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'combat: address' })[-1] } else { Ask $w 'combat address' '^combat: address' }
        if ($reply -notmatch 'dungeon=\S+.* room=\S+') { throw "$w gives no room address: $reply" }
        # The camera may still be catching up after a move: a second look 2 s later decides.
        if ($reply -match ' inview=0 ') {
            Start-Sleep 2
            $reply = if ($w -eq 'server') { [void](Driver 'combat address' 'combat: address'); @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'combat: address' })[-1] } else { Ask $w 'combat address' '^combat: address' }
        }
        if ($w -ne 'server' -and $reply -notmatch ' inview=1 ') { throw "$w`: Noah is not in the camera's view: $reply" }
        $capture.rooms[$w] = $reply -replace '^.*?combat: address ', ''
    }
    foreach ($pair in @(@('P1', (Join-Path $saves 'SaveData00.sav')), @('P2', (Join-Path $guestSaves 'SaveData00.sav')), @('server-slot', (Join-Path $current 'SaveData00.sav')))) {
        $capture.saves[$pair[0]] = (Get-FileHash -LiteralPath $pair[1] -ErrorAction Stop).Hash.Substring(0, 12)
    }
    $capture.saves['originals'] = @((Get-SourceSaveSnapshot -RealDir $ctx.RealSaves -EarlyDir $ctx.EarlySaves).entries | ForEach-Object { $p = $_ -split ' '; "$($p[0..($p.Count - 2)] -join ' ') $($p[-1].Substring(0, 12))" })
    [IO.File]::WriteAllText((Join-Path $ctx.EvidenceDir "capture-$tag.json"), (Format-ServerEvidenceText -Context $ctx -Text ($capture | ConvertTo-Json -Depth 6)))
    Step "captured $tag`: rooms P1 $(Value $capture.rooms.P1 'room'), P2 $(Value $capture.rooms.P2 'room'), server $(Value $capture.rooms.server 'room')"
    return $capture
}
