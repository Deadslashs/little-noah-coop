# Step 01. Run from a fresh PowerShell process after building both projects with SkipDeploy=true.
# Only use the isolated test installation. Route skips are for observation, never boss-clear evidence.
param([ValidateSet('both','early','p1')][string]$Save='both')
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot\..\..").Path
$dir=(Resolve-Path "$root\SpacewarTest\Dual\Server").Path
if (Get-Process LittleNoah -ErrorAction SilentlyContinue) { throw 'A game is running.' }
if (!(Get-Process steam -ErrorAction SilentlyContinue)) { throw 'Desktop Steam is required.' }
$stamp=[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
$work=New-Item -ItemType Directory "$dir\Profiles\story-$stamp"
$out=New-Item -ItemType Directory "$root\SpacewarTest\Evidence\v0.5.0-b-story\$stamp" -Force
$real="$env:USERPROFILE\AppData\LocalLow\Cygames, Inc_\Little Noah_ Scion of Paradise"
$early="$root\SpacewarTest\FreshSave"
$driver="$dir\SpacewarTest\GameDriver"
$trace="$driver\trace.log"
$server="$dir\BepInEx\NoahCoop-server.log"
$mod="$dir\BepInEx\LogOutput.log"
$command="$driver\command.txt"
$files=@{"$dir\BepInEx\plugins\NoahCoop\NoahCoop.dll"="$root\NoahCoop\bin\Release\net6.0\NoahCoop.dll"
         "$dir\BepInEx\plugins\NoahTestDriver\NoahTestDriver.dll"="$root\SpacewarTest\GameDriver\bin\Release\net6.0\NoahTestDriver.dll"}
function Get-StoryHashes {
    foreach ($folder in $real,$early) {
        Get-ChildItem -LiteralPath $folder -Filter '*.sav' | Sort-Object Name | ForEach-Object { "$($_.Name) $((Get-FileHash $_.FullName).Hash)" }
    }
}
function Write-StoryLog($text) {
    "$([DateTime]::UtcNow.ToString('O')) $text" | Tee-Object -FilePath "$out\steps.log" -Append
}
function Get-StorySequence($tag) {
    # Ignore render timing and intermediate loading frames. Compare the settled town
    # after seeding, room entry/exit, active event IDs and each open dialogue in order.
    $lines = Get-Content "$out\$tag.log"
    if (!($lines -match 'AUDIT dungeonSeed=874996794$')) { throw "$tag missing controlled seed" }
    $snapshots = @($lines -match 'AUDIT room=' | ForEach-Object { $_ -replace '^.*AUDIT ','' })
    $town = $snapshots -match '^room=/Town0001 .* state=Main ' | Select-Object -Last 1
    if (!$town) { throw "$tag missing town snapshot" }
    $town
    $arrivals = @(Get-Content "$out\$tag-server.log" | ForEach-Object {
        if ($_ -match 'Room checkpoint: (\S+) saved') { $Matches[1] }
    })
    if ($arrivals.Count -ne 8 -or $arrivals[1] -notlike 'stg_0102_n/*' -or $arrivals[-1] -notlike 'stg_0203_nb_*') {
        throw "$tag incomplete route"
    }
    foreach ($room in $arrivals) {
        $visits = @($snapshots | Where-Object { $_.StartsWith("room=$room ") })
        $main = @($visits -match ' state=Main ')
        if (!$main.Count) { throw "$tag missing settled state at $room" }
        $main[0]
        $lastEvent = ''
        foreach ($snapshot in $visits -match ' state=Event ') {
            if ($snapshot -notmatch ' event=(\S+) dialog=(\S+) ') { throw "$tag missing event ID" }
            $pair = "$($Matches[1]) $($Matches[2])"
            if ($Matches[2] -ne '-' -and $Matches[1] -in '?','-') { throw "$tag missing dialogue event ID" }
            if ($pair -ne $lastEvent) { $snapshot }
            $lastEvent = $pair
        }
        $main[-1]
    }
}
function Compare-StoryArms($name) {
    $whole = @(Get-StorySequence "$name-whole")
    $seed = @(Get-StorySequence "$name-seeded")
    if (!($whole -match 'dialog=\d+pages')) {throw "$name no dialogue observed"}
    for ($i=0; $i -lt [Math]::Max($whole.Count,$seed.Count); $i++) {
        if ($whole[$i] -cne $seed[$i]) {
            Write-StoryLog "$name divergence at sample $i. Whole $($whole[$i]) / Seeded $($seed[$i])"
            throw "$name mismatched story sequences"
        }
    }
    Write-StoryLog "$name matched $($whole.Count) samples across town, eight stages and events"
}
function Invoke-StoryArm($tag,$src,$seeded) {
    $profile=New-Item -ItemType Directory "$work\$tag"
    $arg="-batchmode -nographics -logFile `"$work\$tag.log`" -noah-server `"$profile`""
    if ($seeded) {
        Copy-Item "$early\SaveData00.sav","$early\SystemSave.sav" $profile
        $copy="$work\$tag-seed.sav"
        Copy-Item "$src\SaveData00.sav" $copy
        Set-ItemProperty $copy IsReadOnly $true
        $arg+=" -noah-seed `"$copy`""
    } else {
        Copy-Item "$src\SaveData00.sav","$src\SystemSave.sav" $profile
    }
    foreach ($path in $trace,$server,$mod,$command) {
        if (Test-Path -LiteralPath $path) { Move-Item -LiteralPath $path -Destination "$work\$tag-prior-$(Split-Path $path -Leaf)" }
    }
    $p=Start-Process "$dir\LittleNoah.exe" -WorkingDirectory $dir -WindowStyle Hidden -PassThru -ArgumentList $arg
    try {
        Write-StoryLog "$tag started pid $($p.Id)"
        $previous=''
        for ($i=1;$i -le 8;$i++) {
            $deadline=(Get-Date).AddSeconds(130)
            do {
                Start-Sleep -Milliseconds 600
                if ($p.HasExited) {throw "$tag unexpected exit"}
                if ((Get-Date) -gt $deadline) {throw "$tag stalled at $previous"}
                $lines=@(Get-Content $server -ErrorAction SilentlyContinue)
                if ($lines -match 'verified=False|Seeding .* failed|World report failed') {throw "$tag invalid profile"}
                $last=($lines -match 'Room checkpoint: stg_' | Select-Object -Last 1)
            } until ($last -and $last -ne $previous)
            if (!($lines -match 'Save path verified=True') -or $last -notmatch 'checkpoint: (stg_\w+/\w+) saved .*: True;') {throw "$tag checkpoint or isolation failed"}
            Write-StoryLog "$tag $i $($Matches[1])"
            $previous=$last
            Start-Sleep -Milliseconds 500
            if (!(Select-String -LiteralPath $trace -Pattern 'AUDIT room=' -Quiet) -or (Select-String -LiteralPath $trace -Pattern 'AUDIT ERROR' -Quiet)) {throw 'Observer unavailable'}
            if (!(Select-String -LiteralPath $trace -Pattern 'AUDIT dungeonSeed=874996794' -Quiet)) {throw 'Missing fixed seed'}
            if ($i -lt 8) {Set-Content -LiteralPath $command -Value 'nextstage 0' -NoNewline}
        }
    } finally {
        if (!$p.HasExited) {$p.Kill(); $p.WaitForExit()}
        if (Test-Path $trace) {Get-Content $trace | Where-Object {$_ -match 'AUDIT |nextstage: '} | Set-Content "$out\$tag.log"}
        if (Test-Path $server) {Get-Content $server | Where-Object {$_ -match 'Story scene in |Room checkpoint: |World report: story phase|Seeded from|Starting dungeon|Save path verified='} | ForEach-Object {$_ -replace 'verified=True: .*','verified=True'} | Set-Content "$out\$tag-server.log"}
    }
    if (Select-String -LiteralPath $mod -Pattern 'Exception:|\[Error\s*:' -Quiet) {throw "$tag check mod log"}
    if (Select-String -LiteralPath $server -Pattern 'using its own skip|World report failed|[Ss]eeding .*failed' -Quiet) {throw "$tag invalid story trace"}
}
$before=Get-StoryHashes
$env:SteamAppId='1883260'; $env:SteamGameId='1883260'; $env:NOAH_STORY_AUDIT='1'
foreach ($key in 'NOAH_DUAL','NOAH_QA_INPUT','NOAH_GOD','NOAH_LOAD','NOAH_SESSION','NOAH_BRIDGE') {Remove-Item "env:$key" -ErrorAction SilentlyContinue}
Write-StoryLog "Evidence $stamp. Compare whole and seeded native rows, triggers, event IDs and counters on the same route. The driver overrides the proposed dungeon seed with 874996794."
try {
    foreach ($path in $files.Keys) {
        $name=Split-Path $path -Leaf
        Copy-Item -LiteralPath $path -Destination "$work\$name"
        Copy-Item -LiteralPath $files[$path] -Destination $path -Force
        Write-StoryLog "$name $((Get-FileHash $path).Hash)"
    }
    foreach ($name in 'p1','early') {
        if ($Save -ne 'both' -and $Save -ne $name) {continue}
        $src=if($name -eq 'early'){$early}else{$real}
        Invoke-StoryArm "$name-seeded" $src $true
        Invoke-StoryArm "$name-whole" $src $false
        Compare-StoryArms $name
    }
} finally {
    foreach ($path in $files.Keys) {
        $backup="$work\$(Split-Path $path -Leaf)"
        if (Test-Path $backup) {Copy-Item -LiteralPath $backup -Destination $path -Force}
    }
    if (Compare-Object $before (Get-StoryHashes)) {throw 'Original saves changed'}
    Write-StoryLog 'Original save hashes unchanged. Test plugin backups restored.'
    # Only discard the disposable copies created for this run. Keep prior sandbox logs.
    foreach ($name in 'early','p1') {
        foreach ($relative in "$name-seeded-seed.sav","$name-seeded\SaveData00.sav","$name-seeded\SystemSave.sav",
                              "$name-whole\SaveData00.sav","$name-whole\SystemSave.sav") {
            $file=Join-Path $work.FullName $relative
            if (Test-Path -LiteralPath $file -PathType Leaf) {Remove-Item -LiteralPath $file -Force}
        }
    }
}
Write-StoryLog 'PASS: story comparison only. No boss victory tested.'
