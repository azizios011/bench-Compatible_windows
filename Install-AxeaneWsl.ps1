<#
.SYNOPSIS
  One-shot Axeane / ERPNext installer for WSL2 (Ubuntu 26.04).

.DESCRIPTION
  Asks for everything up front (nothing personal is hardcoded), then:
    1. checks WSL; if it is not enabled, enables it (asks for admin rights)
       and tells you to restart the PC, then you run the script again
    2. wsl --install Ubuntu-26.04 --name <custom name>
    3. creates the Linux user, enables systemd
    4. clones the bench fork and runs its setup.sh inside the distro
    5. creates a MariaDB user with ALL privileges
    6. run init <bench> --erpnext --print-designer   (token supplied, no prompt)
    7. run site <site>  (db user/password + admin password supplied)
    8. run use <site>, systemd enable/start redis + mariadb
    9. run install-app <site> erpnext print_designer
   10. run clean, run restart
   11. run build + bench setup production (nginx + supervisor, services stay up)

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
$BenchBranch = 'bench-6.1.0'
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

function Read-Value([string]$Prompt, [string]$Pattern, [string]$Hint) {
    while ($true) {
        $v = (Read-Host $Prompt).Trim()
        if ($v -and $v -match $Pattern) { return $v }
        Write-Warn $Hint
    }
}

function Read-Secret([string]$Prompt, [switch]$Confirm) {
    function Get-Plain {
        param([string]$p)
        $ss  = Read-Host $p -AsSecureString
        $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($ss)
        try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
        finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    }
    while ($true) {
        $a = Get-Plain $Prompt
        if (-not $a) { Write-Warn 'Cannot be empty.'; continue }
        if ($Confirm) {
            $b = Get-Plain "$Prompt (again)"
            if ($a -ne $b) { Write-Warn 'Does not match, try again.'; continue }
        }
        return $a
    }
}

function Get-WslText([string[]]$WslArgs) {
    # wsl.exe prints UTF-16; strip NULs so -match works
    $out = & wsl.exe @WslArgs 2>&1 | Out-String
    return ($out -replace "`0", '')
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
    & wsl.exe -d $Distro -u $User --cd '~' --exec bash -c $cmd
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

$verText = ''
if (Get-Command wsl.exe -ErrorAction SilentlyContinue) {
    $verText = Get-WslText @('--version')
}

if ($verText -notmatch 'WSL version:\s*([\d\.]+)') {
    Write-Warn 'WSL is not enabled / not installed yet.'

    if (-not $isAdmin) {
        # re-launch this same script elevated, it only enables WSL and asks for a restart
        if (-not $PSCommandPath) {
            Stop-Script 'Administrator rights are needed to enable WSL. Save the script to a file and run it, or open an elevated PowerShell and run it again.'
        }
        Write-Warn 'Asking for administrator rights to enable WSL...'
        try {
            Start-Process -FilePath powershell.exe -Verb RunAs -Wait -ArgumentList @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath), '-Elevated')
        } catch {
            Stop-Script 'Administrator rights were refused. WSL cannot be enabled without them.'
        }
        Write-Host ''
        Write-Warn 'WSL was enabled. RESTART YOUR PC, then run this script again.'
        exit 0
    }

    # elevated: turn on the Windows features, then install the WSL package
    foreach ($feature in 'Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform') {
        Write-Step "Enable-WindowsOptionalFeature $feature"
        try {
            Enable-WindowsOptionalFeature -Online -FeatureName $feature -NoRestart -ErrorAction Stop | Out-Null
        } catch {
            Stop-Script "Enabling $feature failed: $($_.Exception.Message)"
        }
    }

    Write-Step 'wsl --install'
    & wsl.exe --install --no-distribution 2>&1 | Out-Host        # may need the restart first, that is fine
    Write-Step 'wsl --set-default-version 2'
    & wsl.exe --set-default-version 2 2>&1 | Out-Host
    Write-Step 'wsl -l -v'
    (Get-WslText @('-l', '-v')) | Write-Host

    Write-Host ''
    Write-Warn 'WSL was enabled. RESTART YOUR PC, then run this script again.'
    if ($Elevated) { Read-Host 'Press Enter to close this window' | Out-Null }
    exit 0
}

$wslVer = [version]$Matches[1]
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
$Distro   = Read-Value 'WSL distro name (custom)'          '^[A-Za-z0-9_-]{1,40}$'              'Letters, digits, - and _ only.'
$LinuxUser= Read-Value 'Linux username'                    '^[a-z_][a-z0-9_-]{0,30}$'           'Lowercase letters/digits/-/_, must start with a letter or _.'
$LinuxPass= Read-Secret 'Linux password' -Confirm
$BenchDir = Read-Value 'Bench folder name'                 '^[A-Za-z0-9._-]{1,60}$'             'Letters, digits, . - _ only (no slashes).'
$DbUser   = Read-Value 'New MariaDB username (gets ALL privileges)' '^[A-Za-z0-9_]{1,32}$'      'Letters, digits and _ only.'
$DbPass   = Read-Secret 'New MariaDB password' -Confirm
$GhToken  = Read-Secret 'GitHub Personal Access Token (for bench init)'
$SiteName = Read-Value 'Site name (e.g. mycompany.local)'  '^[A-Za-z0-9][A-Za-z0-9.-]{0,100}$'  'Letters, digits, dots and dashes only.'
$AdminPass= Read-Secret 'Administrator password for the site' -Confirm

# SQL-escape the DB password (MariaDB default sql_mode: backslash escapes active)
$DbPassSql = $DbPass.Replace('\', '\\').Replace("'", "\'")

$existing = (Get-WslText @('--list', '--quiet')) -split "`r?`n" | ForEach-Object { $_.Trim() }
if ($existing -contains $Distro) { Stop-Script "A distro named '$Distro' already exists. Pick another name." }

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
Write-Step "run init $BenchDir --erpnext --print-designer"
$initScript = $UserPrelude + @'

export BENCH_GH_TOKEN="$(d '@@TOKEN@@')"
cd "$HOME"
run init '@@BENCH@@' --erpnext --print-designer
'@
$initScript = $initScript.Replace('@@TOKEN@@', (ConvertTo-B64 $GhToken)).Replace('@@BENCH@@', $BenchDir)
Invoke-Wsl -Distro $Distro -User $LinuxUser -Script $initScript | Out-Null
Write-Ok 'Bench initialised with erpnext + print_designer only.'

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

Write-Step 'Installing erpnext + print_designer, clean, restart'
$appsScript = $UserPrelude + @'

cd "$HOME"
run install-app '@@SITE@@' erpnext print_designer --bench-dir '@@BENCH@@'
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
# Done
# ---------------------------------------------------------------------------
# quick check from Windows: ask nginx for the site (Host header = site name)
$http = ''
try { $http = (& curl.exe -s -o NUL -w '%{http_code}' -H "Host: $SiteName" --max-time 20 http://127.0.0.1/) } catch { }

Write-Host ''
if ($prodOk) { Write-Ok 'All done.' } else { Write-Warn 'Finished with warnings (production step failed).' }
Write-Host "  Distro : $Distro   (wsl -d $Distro)"
Write-Host "  Bench  : ~/$BenchDir"
Write-Host "  Site   : $SiteName   (login: Administrator)"
if ($http) { Write-Host "  HTTP   : $http  (from http://127.0.0.1 with Host: $SiteName)" }
Write-Host ''
Write-Host '  URL    : http://localhost' -ForegroundColor Green
Write-Host "  URL    : http://$SiteName" -ForegroundColor Green
Write-Host "           (needs this line in C:\Windows\System32\drivers\etc\hosts:  127.0.0.1 $SiteName)"
