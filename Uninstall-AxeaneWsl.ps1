<#
.SYNOPSIS
  Uninstaller for what Install-AxeaneWsl.ps1 sets up.

.DESCRIPTION
  1. picks an install from %USERPROFILE%\.axeane\<distro>.json
  2. offers to export the distro to a .tar backup
  3. wsl --unregister <distro>  (bench, sites, databases and Linux user are all inside it)
  4. removes the Desktop shortcut / Edge app for http://localhost
     (kept if another Axeane install still exists)
  5. removes the "127.0.0.1 <site>" hosts line, the keep-running task and the firewall rules
  6. deletes the setup info file, and the .axeane folder if no other install remains

  WSL itself and its Windows features are left enabled: other distros may use them.
  Admin rights are asked for only when something above needs them.
#>

[CmdletBinding()]
param([string]$Distro)

$ErrorActionPreference = 'Stop'
$AppUrl  = 'http://localhost'
$InfoDir = Join-Path $env:USERPROFILE '.axeane'
$EdgeKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'

function Write-Step($m) { Write-Host "`n==> $m" -ForegroundColor Cyan }
function Write-Ok($m)   { Write-Host "[+] $m" -ForegroundColor Green }
function Write-Warn($m) { Write-Host "[!] $m" -ForegroundColor Yellow }
function Stop-Script($m) { Write-Host "[x] $m" -ForegroundColor Red; exit 1 }
function Confirm-Yes($q) { (Read-Host "$q y/N") -match '^[Yy]' }

function Get-Distros {
    $ErrorActionPreference = 'Continue'
    $out = (& wsl.exe --list --quiet 2>&1 | Out-String) -replace "`0", ''
    if ($LASTEXITCODE -ne 0) { return @() }
    return @($out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function Get-InfoFiles {
    if (-not (Test-Path -LiteralPath $InfoDir)) { return @() }
    return @(Get-ChildItem -LiteralPath $InfoDir -Filter '*.json' -File)
}

Write-Host '=== Axeane WSL uninstaller ===' -ForegroundColor Cyan
if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) { Stop-Script 'wsl.exe was not found.' }

# ---- 1. which install ----
if (-not $Distro) {
    $files = Get-InfoFiles
    if ($files.Count -eq 0) {
        Write-Warn 'No Axeane setup info file found. Installed WSL distros:'
        Get-Distros | ForEach-Object { Write-Host "  $_" }
        $Distro = (Read-Host 'Distro name to remove (Enter = cancel)').Trim()
    } else {
        for ($i = 0; $i -lt $files.Count; $i++) { Write-Host ("  {0} = {1}" -f ($i + 1), $files[$i].BaseName) }
        $n = 0
        if (-not [int]::TryParse((Read-Host 'Install number to remove (Enter = cancel)'), [ref]$n) -or $n -lt 1 -or $n -gt $files.Count) {
            Stop-Script 'Cancelled.'
        }
        $Distro = $files[$n - 1].BaseName
    }
}
if ($Distro -notmatch '^[A-Za-z0-9_.-]{1,40}$') { Stop-Script 'Cancelled or invalid distro name.' }

$infoFile = Join-Path $InfoDir "$Distro.json"
$site = ''
if (Test-Path -LiteralPath $infoFile) {
    try { $site = [string](Get-Content -LiteralPath $infoFile -Raw | ConvertFrom-Json).siteName } catch { }
}
$exists = (Get-Distros) -contains $Distro
if (-not $exists -and -not (Test-Path -LiteralPath $infoFile)) { Stop-Script "Nothing found for '$Distro'." }

Write-Warn "This permanently deletes '$Distro' with every site, database and file inside it."
if ((Read-Host "Type the distro name to confirm") -cne $Distro) { Stop-Script 'Name does not match. Nothing was changed.' }

# ---- 2 + 3. backup, then unregister ----
if ($exists) {
    if (Confirm-Yes 'Export a backup of the whole distro first?') {
        $tar = Join-Path $env:USERPROFILE ("{0}-{1}.tar" -f $Distro, (Get-Date -Format 'yyyyMMdd-HHmmss'))
        Write-Step "wsl --export to $tar"
        & wsl.exe --terminate $Distro | Out-Null
        & wsl.exe --export $Distro $tar
        if ($LASTEXITCODE -ne 0) { Stop-Script 'Backup failed. Nothing was removed.' }
        Write-Ok 'Backup written. It contains your data and any saved tokens: keep it private.'
    }
    Write-Step "wsl --unregister $Distro"
    & wsl.exe --unregister $Distro
    if ($LASTEXITCODE -ne 0) { Stop-Script 'wsl --unregister failed.' }
    Write-Ok 'Distro removed.'
} else {
    Write-Warn "Distro '$Distro' is not registered. Cleaning up leftovers only."
}

# ---- 4 + 5. Windows leftovers ----
$others = @(Get-InfoFiles | Where-Object { $_.BaseName -ne $Distro -and ((Get-Distros) -contains $_.BaseName) })
$adminCode = ''

if ($others.Count -gt 0) {
    Write-Warn "Another Axeane install exists, so the $AppUrl app and shortcut are kept."
} else {
    Write-Step 'Removing the Edge app and shortcut'
    try {
        $ws = New-Object -ComObject WScript.Shell
        $pattern = '--app=' + [regex]::Escape($AppUrl) + '(/?)(\s|$)'
        Get-ChildItem -LiteralPath ([Environment]::GetFolderPath('Desktop')) -Filter '*.lnk' -File | ForEach-Object {
            $lnk = $ws.CreateShortcut($_.FullName)
            if ($lnk.TargetPath -like '*msedge.exe' -and $lnk.Arguments -match $pattern) {
                Remove-Item -LiteralPath $_.FullName -Force
                Write-Ok "Deleted shortcut $($_.Name)"
            }
        }
    } catch { Write-Warn ('Could not check Desktop shortcuts: ' + $_.Exception.Message) }

    $policy = (Get-ItemProperty $EdgeKey -Name WebAppInstallForceList -ErrorAction SilentlyContinue).WebAppInstallForceList
    if ($policy -and $policy -match [regex]::Escape($AppUrl)) {
        # remove only our entry; keep any other forced web apps
        $adminCode += @'
$k = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
$parsed = (Get-ItemProperty $k -Name WebAppInstallForceList).WebAppInstallForceList | ConvertFrom-Json
$keep = @(@($parsed) | Where-Object { $_.url.TrimEnd('/') -ne 'http://localhost' })
if ($keep.Count) { Set-ItemProperty $k -Name WebAppInstallForceList -Value (ConvertTo-Json -InputObject $keep -Compress -Depth 5) }
else { Remove-ItemProperty $k -Name WebAppInstallForceList }

'@
    }
}

if ($site -match '^[A-Za-z0-9][A-Za-z0-9.-]*$' -and $site -ne 'localhost' -and $env:SystemRoot) {
    $hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    $line  = '^\s*127\.0\.0\.1\s+' + [regex]::Escape($site) + '\s*$'
    $otherSites = @($others | ForEach-Object { try { (Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json).siteName } catch { } })
    if ($otherSites -notcontains $site -and (Test-Path -LiteralPath $hosts) -and (Get-Content -LiteralPath $hosts) -match $line) {
        if (Confirm-Yes "Remove '127.0.0.1 $site' from the hosts file?") {
            $adminCode += "`$h = '$hosts'`n`$kept = @(Get-Content -LiteralPath `$h | Where-Object { `$_ -notmatch '$line' })`nSet-Content -LiteralPath `$h -Value `$kept -Encoding Default`n"
        }
    }
}

# keep-running task for this distro
$taskMatch = '-d ' + [regex]::Escape($Distro) + ' '
$tasks = @(Get-ScheduledTask -TaskName 'Axeane WSL*' -ErrorAction SilentlyContinue |
    Where-Object { ($_.Actions | ForEach-Object { $_.Arguments }) -match $taskMatch })
foreach ($t in $tasks) {
    $adminCode += "Unregister-ScheduledTask -TaskName '$($t.TaskName.Replace("'", "''"))' -Confirm:`$false`n"
}
# firewall rules, only when no other install needs them
if ($others.Count -eq 0 -and (Get-NetFirewallRule -DisplayName 'Axeane HTTP' -ErrorAction SilentlyContinue)) {
    $adminCode += @'
Remove-NetFirewallRule -DisplayName 'Axeane HTTP'
if (Get-Command Remove-NetFirewallHyperVRule -ErrorAction SilentlyContinue) { Remove-NetFirewallHyperVRule -Name 'Axeane-HTTP' -ErrorAction SilentlyContinue }

'@
}

if ($adminCode) {
    Write-Step 'Asking for administrator rights (Edge policy, hosts file, firewall, task)'
    try {
        $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes("`$ErrorActionPreference = 'Stop'`n" + $adminCode))
        $p = Start-Process -FilePath powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile', '-EncodedCommand', $enc)
        if ($p.ExitCode -ne 0) { throw "exit $($p.ExitCode)" }
        Write-Ok 'Done. Restart Edge to remove the installed app.'
    } catch { Write-Warn ('Administrator step failed: ' + $_.Exception.Message) }
}

# ---- 6. info file ----
if (Test-Path -LiteralPath $infoFile) {
    Remove-Item -LiteralPath $infoFile -Force
    Write-Ok "Deleted $infoFile"
}
if (Test-Path -LiteralPath $InfoDir) {
    if ($others.Count -eq 0) {
        Remove-Item -LiteralPath $InfoDir -Recurse -Force
        Write-Ok "Deleted folder $InfoDir"
    } else {
        Write-Warn "Kept $InfoDir : it holds the setup info of another install."
    }
}
Write-Ok 'Uninstall finished.'
