# The server's Steam login goes away and comes back (S32). For the parts of Test-LauncherHosting.ps1 (dot-sourced).
function Lose-Steam([string]$what) {
    $script:idWas = Server-Id; $script:from = @(ServerLog).Count; $script:r1 = @(Route 'P1').Count; $script:said1 = @(Said 'P1').Count
    [void](Driver 'failsteam refuse 50' 'failsteam: '); [void](Driver 'failsteam logoff' 'failsteam: ')
    [void](Wait-Log 'Steam: game server lost its login' 20 "Steam goes away ($what)" $from); $script:lostAt = Get-Date
    [void](Wait-ServerCondition -Context $ctx -Description 'the ID file is gone' -Seconds 10 -Condition { if (!(Test-Path -LiteralPath $idFile)) { return $true }; return $null })
}
function Return-Steam {
    $script:back = @(ServerLog).Count
    [void](Driver 'failsteam refuse 0' 'failsteam: ')
    [void](Wait-Log 'Steam: reconnected .* new server ID' 90 'Steam is back' $back); $script:how = $hit -replace '^\S+ ', ''
    [void](Wait-ServerCondition -Context $ctx -Description 'the lobby names the current server' -Seconds 60 -Condition { $script:st = Ask 'P1' 'route status'; if ((Test-Path -LiteralPath $idFile) -and (Field $st 'says') -eq (Server-Id) -and (Field $st 'target') -eq (Server-Id)) { return $true }; return $null })
}
