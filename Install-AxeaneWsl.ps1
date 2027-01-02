<#
.SYNOPSIS
  One-shot Axeane / ERPNext installer for WSL2 (Ubuntu 26.04).

.DESCRIPTION
  Asks for everything up front (nothing personal is hardcoded), then:
    1. checks WSL; if it is not enabled, enables it (asks for admin rights)
       and tells you to restart the PC, then you run the script again
    2. write %USERPROFILE%\.wslconfig (mirrored networking), wsl --install Ubuntu-26.04 --name <custom name>
    3. creates the Linux user, enables systemd
    4. clones the bench fork and runs its setup.sh inside the distro
    5. creates a MariaDB user with ALL privileges
    6. run init <bench> --erpnext --print-designer --hrms --crm --drive --books
       (token supplied, no prompt)
    7. run site <site>  (db user/password + admin password supplied)
    8. run use <site>, systemd enable/start redis + mariadb
    9. run install-app <site> erpnext print_designer hrms crm drive frappe_books
   10. run clean, run restart
   11. run build + bench setup production (nginx + supervisor, services stay up)
   12. copy the browser extension to %USERPROFILE%\.axeane\extension, plus
       axeane-info.bat and axeane-setup.bat to %USERPROFILE%\.axeane
   13. add the site to the hosts file, open port 80 (private networks), keep WSL running
   14. optional: register http://localhost as an Edge app (PWA) or a Desktop shortcut
   The branches are picked from a live list and saved with the setup info.
  Setup info (no token) is saved to %USERPROFILE%\.axeane\<distro>.json

  Run from a normal PowerShell window. If WSL is not enabled the script
  re-launches itself as administrator just for that step.
#>

[CmdletBinding()]
param([switch]$Elevated)   # set internally when the script re-launches itself as admin

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Project constants (not personal data) - change here if the fork moves
# ---------------------------------------------------------------------------
$DistroImage = 'Ubuntu-26.04'
$BenchRepo   = 'https://github.com/azizios011/bench-Compatible_windows.git'
$DefaultBenchBranch = 'bench-6.1.0'    # Enter on the bench branch question
$DefaultAppBranch   = 'axeane_kompta'  # Enter on the app branch question
$BenchSrcDir = 'bench-Compatible_windows'
$MinWslVer   = [version]'2.4.4'   # first WSL release with --name

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
function Write-Step($m) { Write-Host "`n==> $m" -ForegroundColor Cyan }
function Write-Ok($m)   { Write-Host "[+] $m" -ForegroundColor Green }
function Write-Warn($m) { Write-Host "[!] $m" -ForegroundColor Yellow }
function Stop-Script($m) {
    Write-Host "[x] $m" -ForegroundColor Red
    if ($Elevated) { Read-Host 'Press Enter to close this window' | Out-Null }
    exit 1
}

function ConvertTo-B64([string]$s) {
    [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s))
}

function New-RandomString([int]$Length, [string]$Alphabet) {
    $rng   = New-Object Security.Cryptography.RNGCryptoServiceProvider
    $bytes = New-Object byte[] 4
    $sb    = New-Object Text.StringBuilder
    for ($i = 0; $i -lt $Length; $i++) {
        $rng.GetBytes($bytes)
        [void]$sb.Append($Alphabet[[int]([BitConverter]::ToUInt32($bytes, 0) % $Alphabet.Length)])
    }
    return $sb.ToString()
}

function New-RandomPassword([int]$Length = 16) {
    $all = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!@#%^&*_-+='
    do {
        $pw = New-RandomString $Length $all
    } until ($pw -cmatch '[a-z]' -and $pw -cmatch '[A-Z]' -and $pw -match '[0-9]' -and $pw -match '[!@#%^&*_+=-]')
    return $pw
}

function Read-Value([string]$Prompt, [string]$Pattern, [string]$Hint, [string]$Default) {
    $label = $Prompt
    if ($Default) { $label += " [Enter = $Default]" }
    while ($true) {
        $v = (Read-Host $label).Trim()
        if (-not $v -and $Default) { $v = $Default }
        if ($v -and $v -match $Pattern) { return $v }
        Write-Warn $Hint
    }
}

# With -Generate, pressing Enter makes a random password; $script:SecretGenerated tells the caller.
function Read-Secret([string]$Prompt, [switch]$Confirm, [switch]$Generate, [int]$Length = 16) {
    function Get-Plain {
        param([string]$p)
        $ss  = Read-Host $p -AsSecureString
        $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($ss)
        try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
        finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    }
    $script:SecretGenerated = $false
    $label = $Prompt
    if ($Generate) { $label += ' [Enter = generate]' }
    while ($true) {
        $a = Get-Plain $label
        if (-not $a) {
            if ($Generate) { $script:SecretGenerated = $true; return (New-RandomPassword $Length) }
            Write-Warn 'Cannot be empty.'; continue
        }
        if ($Confirm) {
            $b = Get-Plain "$Prompt (again)"
            if ($a -ne $b) { Write-Warn 'Does not match, try again.'; continue }
        }
        return $a
    }
}

function Get-WslText([string[]]$WslArgs) {
    # wsl.exe prints UTF-16; strip NULs so -match works
    $ErrorActionPreference = 'Continue'   # PS 5.1 turns native stderr into terminating errors under 'Stop'
    $out = & wsl.exe @WslArgs 2>&1 | Out-String
    return ($out -replace "`0", '')
}

# Returns the installed WSL version (language independent) or $null when WSL is not usable.
function Test-WslReady {
    if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) { return $null }
    $t = Get-WslText @('--version')
    # the "not installed" stub exits non-zero, a working WSL exits 0 and prints a version number
    if ($LASTEXITCODE -eq 0 -and $t -match '(\d+\.\d+\.\d+(?:\.\d+)?)') { return [version]$Matches[1] }
    return $null
}

function Show-WslDiag {
    Write-Host '--- wsl --version ---'
    Write-Host (Get-WslText @('--version'))
    Write-Host "(exit code $LASTEXITCODE)"
    Write-Host '--- wsl --status ---'
    Write-Host (Get-WslText @('--status'))
    Write-Host "(exit code $LASTEXITCODE)"
}

# ---- GitHub token and branches ----
function Invoke-GitHub([string]$Path, [string]$Token) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $headers = @{ Authorization = "Bearer $Token"; Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }
    Invoke-WebRequest -UseBasicParsing -Uri "https://api.github.com$Path" -Headers $headers -TimeoutSec 20
}

# Asks which kind of token to use, reads it, checks it and prints what GitHub reports about it
function Read-GitHubToken {
    $kinds = @{ '1' = @('Fine-grained personal access token', 'github_pat_'); '2' = @('Classic personal access token', 'ghp_') }
    Write-Host ''
    Write-Host 'Which GitHub token do you want to use?' -ForegroundColor Cyan
    Write-Host '  1) Fine-grained personal access token  (github_pat_...)'
    Write-Host '  2) Classic personal access token       (ghp_...)'
    $label, $prefix = $kinds[(Read-Value 'Choice' '^[12]$' 'Type 1 or 2.' -Default '1')]

    while ($true) {
        $token = (Read-Secret "$label - required").Trim()
        if (-not $token.StartsWith($prefix)) { Write-Warn "That is not a $label (it must start with $prefix)."; continue }
        try { $r = Invoke-GitHub '/user' $token }
        catch { Write-Warn ('GitHub did not accept the token: ' + $_.Exception.Message); continue }

        $user    = $r.Content | ConvertFrom-Json
        $owner   = '@' + $user.login
        if ($user.name) { $owner += " ($($user.name))" }
        $scopes  = $r.Headers['X-OAuth-Scopes']
        $expires = $r.Headers['github-authentication-token-expiration']
        if ($null -eq $scopes) { $scopes = 'not reported by GitHub for this token type' }
        elseif (-not "$scopes") { $scopes = 'none (public read only)' }
        if (-not $expires) { $expires = 'no expiry reported' }

        Write-Ok 'GitHub token verified'
        Write-Host "  Type        : $label"
        Write-Host "  Owner       : $owner"
        Write-Host "  Permissions : $scopes"
        Write-Host "  Expires     : $expires"
        Write-Host '  Token name and creation date: see https://github.com/settings/tokens'
        return $token
    }
}

# Lists every branch of a fork; Enter takes the default
function Select-Branch([string]$Repo, [string]$Token, [string]$Default) {
    $names = @()
    try {
        for ($page = 1; ; $page++) {
            $json  = (Invoke-GitHub "/repos/$Repo/branches?per_page=100&page=$page" $Token).Content | ConvertFrom-Json
            $batch = @($json | ForEach-Object { $_.name })
            $names += $batch
            if ($batch.Count -lt 100) { break }
        }
    } catch { Stop-Script "Could not list the branches of $Repo : $($_.Exception.Message)" }
    if (-not $names.Count) { Stop-Script "No branches found on $Repo." }
    if ($names -cnotcontains $Default) { $Default = $names[0] }
    $names = @($Default) + @($names | Where-Object { $_ -cne $Default })

    Write-Host ''
    Write-Host "Branches of $Repo :" -ForegroundColor Cyan
    for ($i = 0; $i -lt $names.Count; $i++) {
        $mark = if ($i -eq 0) { '  (default)' } else { '' }
        Write-Host ('  {0,2}) {1}{2}' -f ($i + 1), $names[$i], $mark)
    }
    while ($true) {
        $v = (Read-Host "Pick a number or name [Enter = $Default]").Trim()
        if (-not $v) { return $Default }
        if ($names -ccontains $v) { return $v }
        $n = 0
        if ([int]::TryParse($v, [ref]$n) -and $n -ge 1 -and $n -le $names.Count) { return $names[$n - 1] }
        Write-Warn 'Not in the list, try again.'
    }
}

# ---- Install info file (saved in %USERPROFILE%\.axeane, owner-only) ----
function Get-InfoObject([string]$Status, [string[]]$Urls) {
    $o = [ordered]@{
        savedAt     = (Get-Date).ToString('s')
        status      = $Status
        distro      = $Distro
        enterDistro = "wsl -d $Distro"
        linuxUser   = $LinuxUser
        branch      = $Branch
        benchBranch = $BenchBranch
        benchFolder = "/home/$LinuxUser/$BenchDir"
        siteName    = $SiteName
        siteLogin   = 'Administrator'
        mariaDbUser = $DbUser
        urls        = $Urls
    }
    if ($SaveLinuxPw) { $o['linuxPassword']   = $LinuxPass }
    if ($SaveDbPw)    { $o['mariaDbPassword'] = $DbPass }
    if ($SaveAdminPw) { $o['adminPassword']   = $AdminPass }
    return $o
}

function Save-InstallInfo($Info) {
    $dir = Join-Path $env:USERPROFILE '.axeane'
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        & icacls.exe $dir /inheritance:r /grant:r ($me + ':(OI)(CI)F') | Out-Null   # only this Windows account
    }
    $file = Join-Path $dir ($Info.distro + '.json')
    [IO.File]::WriteAllText($file, ($Info | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false)))
    return $file
}

# ---- Microsoft Edge app (PWA) helpers ----
function Get-EdgePath {
    $cands = @(
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe")
    foreach ($c in $cands) { if ($c -and (Test-Path $c)) { return $c } }
    $reg = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe' -ErrorAction SilentlyContinue
    if ($reg -and $reg.'(default)' -and (Test-Path $reg.'(default)')) { return $reg.'(default)' }
    return $null
}

# Reads Edge's own profile list (Local State) -> objects with Dir ("Default", "Profile 1") and Name
function Get-EdgeProfiles {
    $ls = Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data\Local State'
    $out = @()
    try {
        $j = Get-Content -LiteralPath $ls -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
        foreach ($p in $j.profile.info_cache.PSObject.Properties) {
            $out += [pscustomobject]@{ Dir = $p.Name; Name = [string]$p.Value.name }
        }
    } catch { }
    if ($out.Count -eq 0) { $out += [pscustomobject]@{ Dir = 'Default'; Name = 'Default' } }
    return $out
}

function New-EdgeAppShortcut([string]$Edge, [string]$Url, [string]$AppName, [string]$ProfileDir) {
    $ws  = New-Object -ComObject WScript.Shell
    $lnk = $ws.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) ($AppName + '.lnk')))
    $lnk.TargetPath   = $Edge
    $lnk.Arguments    = '--app=' + $Url + ' --profile-directory="' + $ProfileDir + '"'
    $lnk.IconLocation = $Edge + ',0'
    $lnk.Save()
    return $lnk.FullName
}

# Force-installs the site as an Edge web app (PWA) through the WebAppInstallForceList policy (needs admin)
function Set-EdgeAppPolicy([string]$Url, [string]$AppName) {
    $entry = ConvertTo-Json @{ url = $Url; default_launch_container = 'window'; create_desktop_shortcut = $true; fallback_app_name = $AppName; custom_name = $AppName } -Compress
    $code = @"
`$k = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
if (-not (Test-Path `$k)) { New-Item -Path `$k -Force | Out-Null }
`$old = (Get-ItemProperty `$k -Name WebAppInstallForceList -ErrorAction SilentlyContinue).WebAppInstallForceList
`$keep = @()
if (`$old) { `$keep = @((`$old | ConvertFrom-Json) | Where-Object { `$_.url.TrimEnd('/') -ne '$($Url.TrimEnd('/'))' }) }
`$list = @(`$keep) + ('$entry' | ConvertFrom-Json)
New-ItemProperty -Path `$k -Name 'WebAppInstallForceList' -Value (ConvertTo-Json -InputObject `$list -Compress -Depth 5) -PropertyType String -Force | Out-Null
"@
    if ($isAdmin) {
        Invoke-Expression $code
    } else {
        $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
        $p = Start-Process -FilePath powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile', '-EncodedCommand', $enc)
        if ($p.ExitCode -ne 0) { throw "policy write failed (exit $($p.ExitCode))" }
    }
    $v = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' -Name WebAppInstallForceList -ErrorAction SilentlyContinue).WebAppInstallForceList
    if (-not $v) { throw 'policy value not found after writing' }
}

# Sets our keys in %USERPROFILE%\.wslconfig and keeps everything else in the file. Returns $true if it changed.
function Set-WslConfig([string]$Path, [int]$MemoryGB, [int]$Processors, [string]$Networking) {
    $want = [ordered]@{
        wsl2         = [ordered]@{ memory = "${MemoryGB}GB"; processors = "$Processors"; swap = '4GB'; networkingMode = $Networking }
        experimental = [ordered]@{ hostAddressLoopback = 'true' }
    }
    $old = @()
    if (Test-Path -LiteralPath $Path) { $old = @(Get-Content -LiteralPath $Path) }
    $lines = New-Object 'Collections.Generic.List[string]'
    $lines.AddRange([string[]]$old)
    foreach ($section in $want.Keys) {
        foreach ($key in $want[$section].Keys) {
            $line = "$key=$($want[$section][$key])"
            $start = -1
            for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -eq "[$section]") { $start = $i; break } }
            if ($start -lt 0) { $lines.Add("[$section]"); $lines.Add($line); continue }
            $found = -1; $last = $start
            for ($i = $start + 1; $i -lt $lines.Count -and $lines[$i] -notmatch '^\s*\['; $i++) {
                if ($lines[$i] -match "^\s*$key\s*=") { $found = $i }
                if ($lines[$i].Trim()) { $last = $i }
            }
            if ($found -ge 0) { $lines[$found] = $line } else { $lines.Insert($last + 1, $line) }
        }
    }
    if (($lines -join "`n") -ceq ($old -join "`n")) { return $false }
    if ($old.Count) { Copy-Item -LiteralPath $Path -Destination "$Path.bak" -Force }
    [IO.File]::WriteAllLines($Path, $lines.ToArray())   # UTF-8 without BOM
    return $true
}

# Code for the Windows side of the install; it needs admin rights
function Get-WindowsSetupCode([string]$Distro, [string]$SiteName, [string]$UserId, [string]$HostsPath) {
    $code = @'
$ErrorActionPreference = 'Stop'
$failed = 0
try {
    $h = '@@HOSTS@@'
    if (-not (@(Get-Content -LiteralPath $h) -match ('^\s*127\.0\.0\.1\s+' + [regex]::Escape('@@SITE@@') + '\s*$'))) {
        [IO.File]::AppendAllText($h, "`r`n127.0.0.1 @@SITE@@`r`n")
    }
} catch { Write-Host "hosts: $_"; $failed = 1 }
try {
    if (-not (Get-NetFirewallRule -DisplayName 'Axeane HTTP' -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -DisplayName 'Axeane HTTP' -Direction Inbound -Protocol TCP -LocalPort 80 -Action Allow -Profile Private | Out-Null
    }
    if ((Get-Command New-NetFirewallHyperVRule -ErrorAction SilentlyContinue) -and -not (Get-NetFirewallHyperVRule -Name 'Axeane-HTTP' -ErrorAction SilentlyContinue)) {
        New-NetFirewallHyperVRule -Name 'Axeane-HTTP' -DisplayName 'Axeane HTTP (WSL)' -Direction Inbound -VMCreatorId '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}' -Protocol TCP -LocalPorts 80 | Out-Null
    }
} catch { Write-Host "firewall: $_"; $failed = 1 }
try {
    $a = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument '--headless wsl.exe -d @@DISTRO@@ --exec sleep infinity'
    $t = New-ScheduledTaskTrigger -AtLogOn -User '@@USER@@'
    $p = New-ScheduledTaskPrincipal -UserId '@@USER@@' -LogonType Interactive
    $s = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName 'Axeane WSL @@DISTRO@@' -Action $a -Trigger $t -Principal $p -Settings $s -Force | Out-Null
    Start-ScheduledTask -TaskName 'Axeane WSL @@DISTRO@@'
} catch { Write-Host "keep-alive task: $_"; $failed = 1 }
exit $failed
'@
    return $code.Replace('@@HOSTS@@', $HostsPath.Replace("'", "''")).Replace('@@SITE@@', $SiteName).Replace('@@DISTRO@@', $Distro).Replace('@@USER@@', $UserId.Replace("'", "''"))
}

# Runs a bash script inside the distro. The script is shipped base64-encoded and
# written to a temp file, so stdin stays free and no quoting can break it.
function Invoke-Wsl {
    param(
        [string]$Distro,
        [string]$User,
        [string]$Script,
        [switch]$AllowFail
    )
    $Script = ($Script -replace "`r`n", "`n")
    $b64    = ConvertTo-B64 $Script
    $cmd    = 'f=$(mktemp); printf %s ' + $b64 + ' | base64 -d > $f; bash $f; rc=$?; rm -f $f; exit $rc'
    # Out-Host shows Linux stdout (errors included) and keeps it out of the return value
    & wsl.exe -d $Distro -u $User --cd '~' --exec bash -c $cmd | Out-Host
    $rc = $LASTEXITCODE
    if ($rc -ne 0 -and -not $AllowFail) { Stop-Script "Step failed inside WSL (exit $rc)." }
    return $rc
}

# Common prelude for scripts that run as the normal user
$UserPrelude = @'
set -euo pipefail
export HOME="$(getent passwd "$(id -un)" | cut -d: -f6)"
export PATH="$HOME/.local/bin:$PATH"
export NVM_DIR="$HOME/.nvm"
if [ -s "$NVM_DIR/nvm.sh" ]; then set +u; . "$NVM_DIR/nvm.sh"; set -u; fi
d() { printf '%s' "$1" | base64 -d; }
'@

# ---------------------------------------------------------------------------
# 1. WSL check (before any question): enable WSL if it is not enabled
# ---------------------------------------------------------------------------
Write-Host '=== Axeane WSL installer ===' -ForegroundColor Cyan
Write-Step 'Checking WSL'
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)

$wslVer = Test-WslReady

if (-not $wslVer) {
    Write-Warn 'WSL is not ready (not enabled, or the WSL package is missing).'

    if (-not $isAdmin) {
        # re-launch this same script elevated; it enables/installs WSL and reports back via its exit code
        if (-not $PSCommandPath) {
            Stop-Script 'Administrator rights are needed to enable WSL. Save the script to a file and run it, or open an elevated PowerShell and run it again.'
        }
        Write-Warn 'Asking for administrator rights to enable WSL...'
        try {
            $child = Start-Process -FilePath powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath), '-Elevated')
        } catch {
            Stop-Script 'Administrator rights were refused. WSL cannot be enabled without them.'
        }
        Write-Host ''
        if ($child.ExitCode -eq 10) {
            Write-Warn 'WSL was enabled. RESTART YOUR PC, then run this script again.'
            exit 0
        }
        $wslVer = Test-WslReady
        if (-not $wslVer) {
            Write-Warn 'WSL is still not usable. Output above (admin window) shows why. Diagnostics from this window:'
            Show-WslDiag
            Write-Warn 'If you have not restarted since enabling WSL, RESTART YOUR PC and run this script again.'
            exit 1
        }
        # WSL is ready now: carry on without a restart
    }
    else {
        # elevated: turn on the Windows features, then install the WSL package
        $needRestart = $false
        foreach ($feature in 'Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform') {
            Write-Step "Enable-WindowsOptionalFeature $feature"
            try {
                $r = Enable-WindowsOptionalFeature -Online -FeatureName $feature -NoRestart -ErrorAction Stop
                if ($r -and $r.RestartNeeded) { $needRestart = $true }
            } catch {
                Stop-Script "Enabling $feature failed: $($_.Exception.Message)"
            }
        }

        Write-Step 'wsl --install'
        & wsl.exe --install --no-distribution | Out-Host
        if (-not (Test-WslReady)) {
            Write-Warn 'Retrying the WSL download with --web-download...'
            & wsl.exe --install --no-distribution --web-download | Out-Host
        }
        Write-Step 'wsl --set-default-version 2'
        & wsl.exe --set-default-version 2 | Out-Host
        Write-Step 'wsl -l -v'
        (Get-WslText @('-l', '-v')) | Write-Host

        $wslVer = Test-WslReady
        if ($needRestart -or -not $wslVer) {
            Write-Host ''
            if (-not $wslVer) { Show-WslDiag }
            Write-Warn 'WSL was enabled. RESTART YOUR PC, then run this script again.'
            if ($Elevated) { Read-Host 'Press Enter to close this window' | Out-Null; exit 10 }
            exit 0
        }
        Write-Ok 'WSL is ready.'
        if ($Elevated) { Start-Sleep -Seconds 2; exit 0 }   # the first window re-checks and continues
    }
}

Write-Ok "WSL $wslVer found."
if ($wslVer -lt $MinWslVer) {
    Write-Warn "WSL $MinWslVer or newer is needed for --name. Updating..."
    & wsl.exe --update
    if ($LASTEXITCODE -ne 0) { Stop-Script 'wsl --update failed.' }
}

$online = Get-WslText @('--list', '--online')
if ($online -notmatch [regex]::Escape($DistroImage)) {
    Stop-Script "$DistroImage is not offered by 'wsl --list --online'. Update WSL (wsl --update) and try again."
}

# ---------------------------------------------------------------------------
# 2. Questions (everything is asked here, nothing hardcoded)
# ---------------------------------------------------------------------------
Write-Host 'Press Enter on any question to accept the generated default. Only the GitHub token is required.' -ForegroundColor DarkGray
$existingNames = (Get-WslText @('--list', '--quiet')) -split "`r?`n" | ForEach-Object { $_.Trim() }
$alnum = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'
do { $defDistro = 'Frappe_bench-' + (New-RandomString 4 $alnum) } while ($existingNames -contains $defDistro)
$defUser = 'erp_' + (New-RandomString 5 'abcdefghijklmnopqrstuvwxyz0123456789')
$defDb   = 'ERP_DB_' + (New-RandomString 4 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789')

$Distro    = Read-Value 'WSL distro name'                  '^[A-Za-z0-9_-]{1,40}$'              'Letters, digits, - and _ only.' -Default $defDistro
$LinuxUser = Read-Value 'Linux username'                   '^[a-z_][a-z0-9_-]{0,30}$'           'Lowercase letters/digits/-/_, must start with a letter or _.' -Default $defUser
$LinuxPass = Read-Secret 'Linux password' -Confirm -Generate
$GenLinux  = $script:SecretGenerated
$BenchDir  = Read-Value 'Bench folder name'                '^[A-Za-z0-9._-]{1,60}$'             'Letters, digits, . - _ only (no slashes).' -Default 'frappe-bench'
$DbUser    = Read-Value 'New MariaDB username (gets ALL privileges)' '^[A-Za-z0-9_]{1,32}$'     'Letters, digits and _ only.' -Default $defDb
$DbPass    = Read-Secret 'New MariaDB password' -Confirm -Generate -Length 18
$GenDb     = $script:SecretGenerated
$SiteName  = Read-Value 'Site name'                        '^[A-Za-z0-9][A-Za-z0-9.-]{0,100}$'  'Letters, digits, dots and dashes only.' -Default 'dev.local'
$AdminPass = Read-Secret 'Administrator password for the site' -Confirm -Generate
$GenAdmin  = $script:SecretGenerated
$GhToken   = Read-GitHubToken
$BenchBranch = Select-Branch 'azizios011/bench-Compatible_windows'   $GhToken $DefaultBenchBranch
$Branch      = Select-Branch 'azizios011/erpnext-Compatible_windows' $GhToken $DefaultAppBranch

# SQL-escape the DB password (MariaDB default sql_mode: backslash escapes active)
$DbPassSql = $DbPass.Replace('\', '\\').Replace("'", "\'")

$existing = (Get-WslText @('--list', '--quiet')) -split "`r?`n" | ForEach-Object { $_.Trim() }
if ($existing -contains $Distro) { Stop-Script "A distro named '$Distro' already exists. Pick another name." }

# generated passwords are always saved in the info file (you could not know them otherwise); typed ones only if you say yes
$SavePasswords = $false
if (-not ($GenLinux -and $GenDb -and $GenAdmin)) {
    $SavePasswords = ((Read-Host 'Also save the passwords you typed in the info file (plain text)? y/N') -match '^[Yy]')
}
$SaveLinuxPw = ($GenLinux -or $SavePasswords)
$SaveDbPw    = ($GenDb    -or $SavePasswords)
$SaveAdminPw = ($GenAdmin -or $SavePasswords)

$infoFile = $null
try {
    $infoFile = Save-InstallInfo (Get-InfoObject 'started' @())
    Write-Ok "Setup info file: $infoFile"
} catch { Write-Warn ("Could not write the info file: " + $_.Exception.Message) }

# ---------------------------------------------------------------------------
# WSL settings. The install runs with NAT networking: with mirrored networking,
# connecting to a stopped Redis times out instead of being refused, and
# 'bench build' crashes. Mirrored mode is switched on at the end.
# ---------------------------------------------------------------------------
Write-Step 'Writing %USERPROFILE%\.wslconfig'
$wslConfig = Join-Path $env:USERPROFILE '.wslconfig'
$memGB = 8; $cpus = 4
try {
    $pc = Get-CimInstance Win32_ComputerSystem
    $ramGB = [math]::Floor($pc.TotalPhysicalMemory / 1GB)
    # 12 GB and 6 processors, lowered on smaller PCs
    $memGB = if ($ramGB -ge 14) { 12 } else { [int][math]::Max(2, [math]::Floor($ramGB * 0.75)) }
    $cpus  = [int][math]::Min(6, $pc.NumberOfLogicalProcessors)
    if (Set-WslConfig $wslConfig $memGB $cpus 'nat') {
        Write-Warn 'Restarting WSL to apply it (running distros and Docker Desktop containers stop).'
        & wsl.exe --shutdown
    }
    Write-Ok "WSL: ${memGB}GB memory, $cpus processors."
} catch { Write-Warn ('Could not write .wslconfig: ' + $_.Exception.Message) }

# ---------------------------------------------------------------------------
# 3. Install the distro
# ---------------------------------------------------------------------------
Write-Step "wsl --install $DistroImage --name $Distro"
& wsl.exe --install $DistroImage --name $Distro --no-launch
if ($LASTEXITCODE -ne 0) { Stop-Script 'wsl --install failed.' }

$existing = (Get-WslText @('--list', '--quiet')) -split "`r?`n" | ForEach-Object { $_.Trim() }
if ($existing -notcontains $Distro) {
    Stop-Script "Distro '$Distro' is not registered after install. Check 'wsl --list --verbose'."
}
Write-Ok "Distro '$Distro' installed."

Write-Step "wsl --set-default $Distro"
& wsl.exe --set-default $Distro
if ($LASTEXITCODE -ne 0) {
    Write-Warn "Could not set '$Distro' as the default distro. Run: wsl --set-default $Distro"
} else {
    Write-Ok "'$Distro' is now the default WSL distro (running plain 'wsl' opens it)."
}

# ---------------------------------------------------------------------------
# 4. Linux user + systemd
# ---------------------------------------------------------------------------
Write-Step 'Creating Linux user and enabling systemd'
$rootScript = @'
set -euo pipefail
U='@@USER@@'
P="$(printf '%s' '@@PASS@@' | base64 -d)"
id "$U" >/dev/null 2>&1 || useradd -m -s /bin/bash -G sudo "$U"
printf '%s:%s\n' "$U" "$P" | chpasswd
printf '[boot]\nsystemd=true\n\n[user]\ndefault=%s\n' "$U" > /etc/wsl.conf
# temporary passwordless sudo so setup can run unattended (removed at the end)
printf '%s ALL=(ALL) NOPASSWD:ALL\n' "$U" > /etc/sudoers.d/90-axeane-setup
chmod 440 /etc/sudoers.d/90-axeane-setup
'@
$rootScript = $rootScript.Replace('@@USER@@', $LinuxUser).Replace('@@PASS@@', (ConvertTo-B64 $LinuxPass))
Invoke-Wsl -Distro $Distro -User root -Script $rootScript | Out-Null

& wsl.exe --terminate $Distro | Out-Null   # restart so systemd + default user apply
Start-Sleep -Seconds 3

# ---------------------------------------------------------------------------
# 5. Bench setup.sh
# ---------------------------------------------------------------------------
Write-Step 'Waiting for systemd, installing git/curl, cloning bench, running setup.sh'
$setupScript = $UserPrelude + @'

for i in $(seq 1 30); do
  s="$(systemctl is-system-running 2>/dev/null || true)"
  case "$s" in running|degraded) break ;; esac
  sleep 2
done
echo "systemd state: ${s:-unknown}"

sudo apt-get update
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y git curl ca-certificates

cd "$HOME"
if [ ! -d '@@SRC@@/.git' ]; then
  git clone -b '@@BRANCH@@' '@@REPO@@' '@@SRC@@'
fi
cd '@@SRC@@'
bash ./setup.sh
'@
$setupScript = $setupScript.Replace('@@SRC@@', $BenchSrcDir).Replace('@@BRANCH@@', $BenchBranch).Replace('@@REPO@@', $BenchRepo)
Invoke-Wsl -Distro $Distro -User $LinuxUser -Script $setupScript | Out-Null
Write-Ok 'setup.sh finished.'

# ---------------------------------------------------------------------------
# 6. MariaDB: frappe charset config + user with all privileges
# ---------------------------------------------------------------------------
Write-Step "Creating MariaDB user '$DbUser'"
$dbScript = $UserPrelude + @'

DBU='@@DBU@@'
DBP_SQL="$(d '@@DBP@@')"

# Frappe requires utf8mb4 on the server
printf '%s\n' \
  '[mysqld]' \
  'character-set-client-handshake = FALSE' \
  'character-set-server = utf8mb4' \
  'collation-server = utf8mb4_unicode_ci' \
  '' \
  '[mysql]' \
  'default-character-set = utf8mb4' \
  | sudo tee /etc/mysql/mariadb.conf.d/99-frappe.cnf >/dev/null
sudo systemctl enable --now mariadb
sudo systemctl restart mariadb

for h in localhost 127.0.0.1; do
  sudo mariadb -e "CREATE USER IF NOT EXISTS '$DBU'@'$h' IDENTIFIED BY '$DBP_SQL'; ALTER USER '$DBU'@'$h' IDENTIFIED BY '$DBP_SQL'; GRANT ALL PRIVILEGES ON *.* TO '$DBU'@'$h' WITH GRANT OPTION;"
done
sudo mariadb -e "FLUSH PRIVILEGES;"
echo "MariaDB user $DBU ready."
'@
$dbScript = $dbScript.Replace('@@DBU@@', $DbUser).Replace('@@DBP@@', (ConvertTo-B64 $DbPassSql))
Invoke-Wsl -Distro $Distro -User $LinuxUser -Script $dbScript | Out-Null

# ---------------------------------------------------------------------------
# 7. run init -> run site -> run use -> systemd -> install-app -> clean -> restart
# ---------------------------------------------------------------------------
Write-Step "run init $BenchDir (erpnext, print_designer, hrms, crm, drive, books)"
$initScript = $UserPrelude + @'

export BENCH_GH_TOKEN="$(d '@@TOKEN@@')"
export BENCH_BRANCH="$(d '@@APPBRANCH@@')"
cd "$HOME"
run init '@@BENCH@@' --erpnext --print-designer --hrms --crm --drive --books
'@
$initScript = $initScript.Replace('@@TOKEN@@', (ConvertTo-B64 $GhToken)).Replace('@@APPBRANCH@@', (ConvertTo-B64 $Branch)).Replace('@@BENCH@@', $BenchDir)
Invoke-Wsl -Distro $Distro -User $LinuxUser -Script $initScript | Out-Null
Write-Ok 'Bench initialised.'

Write-Step "run site $SiteName"
$siteScript = $UserPrelude + @'

DBU='@@DBU@@'
DBP="$(d '@@DBP@@')"
ADM="$(d '@@ADM@@')"
cd "$HOME"
run site '@@SITE@@' --bench-dir '@@BENCH@@' \
  --db-root-user "$DBU" --db-root-password "$DBP" --admin-password "$ADM"
run use '@@SITE@@' --bench-dir '@@BENCH@@'
sudo systemctl enable --now mariadb redis-server
'@
$siteScript = $siteScript.Replace('@@DBU@@', $DbUser).Replace('@@DBP@@', (ConvertTo-B64 $DbPass)).Replace('@@ADM@@', (ConvertTo-B64 $AdminPass)).Replace('@@SITE@@', $SiteName).Replace('@@BENCH@@', $BenchDir)
Invoke-Wsl -Distro $Distro -User $LinuxUser -Script $siteScript | Out-Null
Write-Ok "Site '$SiteName' created, default site set, mariadb + redis enabled."

Write-Step 'Installing erpnext, print_designer, hrms, crm, drive, books, then clean and restart'
$appsScript = $UserPrelude + @'

# app install hooks can queue jobs, so run the bench's own redis until production takes over
cd "$HOME/@@BENCH@@"
ports=""
for c in redis_cache redis_queue; do
  redis-server "config/$c.conf" --daemonize yes
  ports="$ports $(awk '$1=="port"{print $2}' "config/$c.conf")"
done
trap 'for p in $ports; do redis-cli -p "$p" shutdown nosave >/dev/null 2>&1 || true; done' EXIT

cd "$HOME"
run install-app '@@SITE@@' erpnext print_designer hrms crm drive frappe_books --bench-dir '@@BENCH@@'
run clean --bench-dir '@@BENCH@@'
# restart can fail before production is configured; the production step below restarts everything
run restart --bench-dir '@@BENCH@@' || echo "[!] run restart reported an error (expected before production setup)."
'@
$appsScript = $appsScript.Replace('@@SITE@@', $SiteName).Replace('@@BENCH@@', $BenchDir)
Invoke-Wsl -Distro $Distro -User $LinuxUser -Script $appsScript | Out-Null

# ---------------------------------------------------------------------------
# 8. Production build (nginx + supervisor, survive restarts)
# ---------------------------------------------------------------------------
Write-Step 'Building assets and setting up production (nginx + supervisor)'
$prodScript = $UserPrelude + @'

cd "$HOME"
run build --bench-dir '@@BENCH@@'

sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y nginx supervisor
sudo rm -f /etc/nginx/sites-enabled/default
chmod o+rx "$HOME"      # nginx must be able to read the bench assets

cd "$HOME/@@BENCH@@"
bench set-config -g default_site '@@SITE@@'

# sudo resets HOME to /root; keep the user's HOME so root can import bench
sudo env "PATH=$PATH" "HOME=$HOME" bench setup production "$(id -un)" --yes

# bench setup production does not always link the supervisor config (seen on WSL) -> make sure it is loaded
if [ ! -f config/supervisor.conf ]; then
  sudo env "PATH=$PATH" "HOME=$HOME" bench setup supervisor --yes --user "$(id -un)"
fi
if ! sudo find -L /etc/supervisor/conf.d -maxdepth 1 -name '*.conf' -samefile "$PWD/config/supervisor.conf" 2>/dev/null | grep -q .; then
  sudo ln -sf "$PWD/config/supervisor.conf" '/etc/supervisor/conf.d/@@BENCH@@.conf'
fi

sudo systemctl enable --now nginx supervisor mariadb redis-server
sudo supervisorctl reread
sudo supervisorctl update
sleep 8
sudo supervisorctl status
sudo nginx -t && sudo systemctl reload nginx

# fail the step if supervisor is not actually running the bench processes
sudo supervisorctl status | grep -q RUNNING || { echo "[x] no supervisor program is RUNNING"; exit 1; }
'@
$prodScript = $prodScript.Replace('@@SITE@@', $SiteName).Replace('@@BENCH@@', $BenchDir)
$rc = Invoke-Wsl -Distro $Distro -User $LinuxUser -Script $prodScript -AllowFail
$prodOk = ($rc -eq 0)
if (-not $prodOk) { Write-Warn 'Production setup reported an error - see the output above.' }

# ---------------------------------------------------------------------------
# 9. Cleanup: remove temporary passwordless sudo
# ---------------------------------------------------------------------------
Write-Step 'Removing temporary passwordless sudo'
Invoke-Wsl -Distro $Distro -User root -Script 'rm -f /etc/sudoers.d/90-axeane-setup' | Out-Null

# ---------------------------------------------------------------------------
# Browser extension -> %USERPROFILE%\.axeane\extension
# ---------------------------------------------------------------------------
Write-Step 'Copying the browser extension and helper batch files'
$axeaneDir = Join-Path $env:USERPROFILE '.axeane'
$extDir = Join-Path $axeaneDir 'extension'
$extScript = $UserPrelude + @'

dst="$(wslpath -u "$(d '@@DST@@')")"
mkdir -p "$dst"
cp -r "$HOME/@@SRC@@/extension/." "$dst/"
cp "$HOME/@@SRC@@"/windows/*.bat "$dst/../"
'@
$extScript = $extScript.Replace('@@DST@@', (ConvertTo-B64 $extDir)).Replace('@@SRC@@', $BenchSrcDir)
$extOk = ((Invoke-Wsl -Distro $Distro -User $LinuxUser -Script $extScript -AllowFail) -eq 0)
if ($extOk) { Write-Ok "Extension and batch files copied to $axeaneDir" } else { Write-Warn 'Could not copy the extension or batch files - see the output above.' }

# ---------------------------------------------------------------------------
# Switch to mirrored networking so the LAN can reach the site
# ---------------------------------------------------------------------------
Write-Step 'Switching WSL to mirrored networking'
try {
    if (Set-WslConfig $wslConfig $memGB $cpus 'mirrored') { & wsl.exe --shutdown }
    Write-Ok 'Mirrored networking on; the keep-running task below starts WSL again.'
    if ([Environment]::OSVersion.Version.Build -lt 22621) {
        Write-Warn 'Mirrored networking needs Windows 11 22H2 or newer: other PCs will not reach this one.'
    }
} catch { Write-Warn ('Could not write .wslconfig: ' + $_.Exception.Message) }

# ---------------------------------------------------------------------------
# Windows side: hosts line, firewall, keep WSL running
# ---------------------------------------------------------------------------
Write-Step 'Hosts file, firewall rules and keep-running task (needs admin)'
$hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$winCode = Get-WindowsSetupCode $Distro $SiteName "$env:USERDOMAIN\$env:USERNAME" $hostsPath
try {
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($winCode))
    $start = @{ FilePath = 'powershell.exe'; ArgumentList = @('-NoProfile', '-EncodedCommand', $enc); Wait = $true; PassThru = $true }
    if (-not $isAdmin) { $start.Verb = 'RunAs' }
    $p = Start-Process @start
    if ($p.ExitCode -ne 0) { throw "exit $($p.ExitCode)" }
    Write-Ok "Added 127.0.0.1 $SiteName, opened port 80 on private networks, WSL starts at sign-in."
} catch { Write-Warn ('Windows setup was not completed (run the installer as administrator): ' + $_.Exception.Message) }
try {
    $public = @(Get-NetConnectionProfile | Where-Object { $_.NetworkCategory -eq 'Public' })
    foreach ($n in $public) {
        Write-Warn "Network '$($n.Name)' is Public, so other PCs are blocked. If you trust it: Set-NetConnectionProfile -InterfaceAlias '$($n.InterfaceAlias)' -NetworkCategory Private"
    }
} catch { }

# ---------------------------------------------------------------------------
# Done
# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# 10. Edge app (PWA) for http://localhost
# ---------------------------------------------------------------------------
Write-Step 'Edge app (PWA)'
$AppUrl = 'http://localhost'     # must be localhost: browsers only allow PWA install on a secure context
$edge = Get-EdgePath
if (-not $edge) {
    Write-Warn 'Microsoft Edge was not found - skipping the app step.'
} else {
    $edgeProfiles = @(Get-EdgeProfiles)
    Write-Ok ("Edge found. Profiles: " + (($edgeProfiles | ForEach-Object { $_.Name + ' (' + $_.Dir + ')' }) -join ', '))
    Write-Host '  1 = install as a real Edge app (PWA) for all profiles  [policy, needs admin]'
    Write-Host '  2 = app-window shortcut on the Desktop only            [no admin]'
    Write-Host '  3 = skip'
    $edgeChoice = Read-Value 'Edge app choice (1/2/3)' '^[123]$' 'Type 1, 2 or 3.'
    if ($edgeChoice -ne '3') {
        $AppName = Read-Value 'App name on the Desktop (press a name, e.g. the site title)' '^[A-Za-z0-9 ._-]{1,50}$' 'Letters, digits, space . _ - only (max 50).'
        try {
            if ($edgeChoice -eq '1') {
                Set-EdgeAppPolicy -Url $AppUrl -AppName $AppName
                Write-Ok 'Edge policy written (WebAppInstallForceList).'
                Write-Warn 'Close ALL Edge windows (also from the tray), then open Edge. The app installs by itself within a minute or two and a Desktop shortcut appears.'
                Write-Host '  Check: edge://policy (Reload policies) and edge://apps'
                Write-Host '  Undo : delete the WebAppInstallForceList value under HKLM\SOFTWARE\Policies\Microsoft\Edge'
            } else {
                $profileDir = $edgeProfiles[0].Dir
                if ($edgeProfiles.Count -gt 1) {
                    for ($i = 0; $i -lt $edgeProfiles.Count; $i++) { Write-Host ("  {0} = {1}" -f ($i + 1), $edgeProfiles[$i].Name) }
                    $n = [int](Read-Value 'Edge profile number' ('^[1-' + $edgeProfiles.Count + ']$') 'Pick one of the numbers above.')
                    $profileDir = $edgeProfiles[$n - 1].Dir
                }
                $lnkPath = New-EdgeAppShortcut -Edge $edge -Url $AppUrl -AppName $AppName -ProfileDir $profileDir
                Write-Ok "Shortcut created: $lnkPath"
            }
        } catch {
            Write-Warn ("Edge app step failed: " + $_.Exception.Message)
        }
    }
}

# quick check from Windows: ask nginx for the site (Host header = site name)
$http = ''
try { $http = (& curl.exe -s -o NUL -w '%{http_code}' -H "Host: $SiteName" --max-time 20 http://127.0.0.1/) } catch { }

try {
    $infoFile = Save-InstallInfo (Get-InfoObject $(if ($prodOk) { 'installed' } else { 'installed-with-warnings' }) @('http://localhost', "http://$SiteName"))
} catch { Write-Warn ("Could not update the info file: " + $_.Exception.Message) }

Write-Host ''
if ($prodOk) { Write-Ok 'All done.' } else { Write-Warn 'Finished with warnings (production step failed).' }
Write-Host "  Distro : $Distro   (wsl -d $Distro)"
Write-Host "  Bench  : ~/$BenchDir"
Write-Host "  Branch : $Branch   (bench: $BenchBranch)"
Write-Host "  Site   : $SiteName   (login: Administrator)"
if ($infoFile) { Write-Host "  Info   : $infoFile" }
if ($extOk) { Write-Host "  Extension : $extDir  (chrome://extensions or edge://extensions > Developer mode > Load unpacked)" }
if ($GenLinux -or $GenDb -or $GenAdmin) {
    Write-Host ''
    Write-Warn 'Generated values (also saved in the info file):'
    if ($GenLinux) { Write-Host "  Linux password ($LinuxUser) : $LinuxPass" }
    if ($GenDb)    { Write-Host "  MariaDB password ($DbUser) : $DbPass" }
    if ($GenAdmin) { Write-Host "  Administrator password     : $AdminPass" }
}
if ($http) { Write-Host "  HTTP   : $http  (from http://127.0.0.1 with Host: $SiteName)" }
Write-Host ''
Write-Host '  URL    : http://localhost' -ForegroundColor Green
Write-Host "  URL    : http://$SiteName" -ForegroundColor Green
