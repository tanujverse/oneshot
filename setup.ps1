<#
.SYNOPSIS
    OneShot - set up a fresh Windows PC with one command.

.DESCRIPTION
    Opens a window with three tabs:
      Apps     - tick the apps you want; they are installed with winget
      Drivers  - NVIDIA (Game Ready / Studio, pick a version), AMD, Intel
      Tweaks   - remove bloatware, set a power plan, update all apps

    Nothing happens until you click Start. Everything is logged to
    %LOCALAPPDATA%\OneShot\logs.

    Run it with:
        irm https://tanujsaini.com/oneshot | iex

.NOTES
    Project : OneShot
    Author  : Tanuj Saini (https://github.com/tanujverse/OneShot)
    License : MIT
    Needs   : Windows 10 (1809+) or Windows 11, internet, winget (App Installer)
#>

& {
    param([string]$SelfPath)

    # =========================================================================
    #  CONFIG - if you fork OneShot, change these two URLs to your own
    # =========================================================================
    $Config = @{
        Version   = '1.3.0'
        ScriptUrl = 'https://tanujsaini.com/oneshot'      # where setup.ps1 is served
        AppsUrl   = 'https://tanujsaini.com/oneshot/apps.json'  # where apps.json is served
    }

    $ErrorActionPreference = 'Continue'
    $ProgressPreference    = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
    $UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) OneShot/' + $Config.Version

    # =========================================================================
    #  1. ELEVATION - one UAC prompt, then continue in Windows PowerShell 5.1
    # =========================================================================
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    $isAdmin   = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $isCore    = $PSVersionTable.PSEdition -eq 'Core'

    if (-not $isAdmin -or $isCore) {
        $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        if ($SelfPath -and (Test-Path $SelfPath)) {
            $argLine = "-NoProfile -NoExit -ExecutionPolicy Bypass -File `"$SelfPath`""
        }
        else {
            $argLine = "-NoProfile -NoExit -ExecutionPolicy Bypass -Command `"irm '$($Config.ScriptUrl)' | iex`""
        }

        Write-Host ''
        Write-Host 'OneShot needs Administrator rights to install apps and drivers.' -ForegroundColor Cyan
        try {
            if ($isAdmin) { Start-Process -FilePath $psExe -ArgumentList $argLine -ErrorAction Stop }
            else          { Start-Process -FilePath $psExe -ArgumentList $argLine -Verb RunAs -ErrorAction Stop }
            Write-Host 'OneShot continues in a new Administrator window. You can close this one.' -ForegroundColor Green
        }
        catch {
            Write-Host 'Administrator permission was declined, so OneShot stopped. Nothing was changed.' -ForegroundColor Yellow
        }
        return
    }

    try { $Host.UI.RawUI.WindowTitle = "OneShot $($Config.Version) (Administrator)" } catch { }

    # Turn off QuickEdit for this window only: otherwise a mouse click starts a text
    # selection and Windows freezes the script (and its downloads) until Enter/Esc.
    try {
        Add-Type -Namespace OneShot -Name Console -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern System.IntPtr GetStdHandle(int h);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(System.IntPtr h, out uint m);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(System.IntPtr h, uint m);
'@ -ErrorAction Stop
        $hIn  = [OneShot.Console]::GetStdHandle(-10)   # STD_INPUT_HANDLE
        $mode = 0
        if ([OneShot.Console]::GetConsoleMode($hIn, [ref]$mode)) {
            # clear ENABLE_QUICK_EDIT_MODE (0x40), keep ENABLE_EXTENDED_FLAGS (0x80) so the change sticks
            [void][OneShot.Console]::SetConsoleMode($hIn, (($mode -band (-bnot 0x40)) -bor 0x80))
        }
    }
    catch { }

    # =========================================================================
    #  2. LOGGING + RESULTS
    # =========================================================================
    $LogDir  = Join-Path $env:LOCALAPPDATA 'OneShot\logs'
    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    $LogFile = Join-Path $LogDir ('OneShot_{0:yyyy-MM-dd_HH-mm-ss}.log' -f (Get-Date))
    $WorkDir = Join-Path $env:TEMP 'OneShot'
    New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null

    $Results = New-Object System.Collections.Generic.List[object]
    $State   = @{ Reboot = $false; Winget = $null; InstalledIds = @{}; Interactive = $false; Gui = $true; Quit = $false; StoreSkip = $false; LastOutput = '' }

    function Write-Log {
        param([string]$Message, [ValidateSet('INFO', 'STEP', 'OK', 'SKIP', 'WARN', 'FAIL')][string]$Level = 'INFO')
        $colors = @{ INFO = 'Gray'; STEP = 'Cyan'; OK = 'Green'; SKIP = 'DarkGray'; WARN = 'Yellow'; FAIL = 'Red' }
        $line = '[{0:HH:mm:ss}] [{1,-4}] {2}' -f (Get-Date), $Level, $Message
        Add-Content -Path $LogFile -Value $line -ErrorAction SilentlyContinue
        Write-Host $line -ForegroundColor $colors[$Level]
    }

    function Add-Result {
        param([string]$Section, [string]$Name, [ValidateSet('OK', 'SKIP', 'FAIL')][string]$Status, [string]$Detail = '')
        $Results.Add([pscustomobject]@{ Section = $Section; Name = $Name; Status = $Status; Detail = $Detail })
        $level = @{ OK = 'OK'; SKIP = 'SKIP'; FAIL = 'FAIL' }[$Status]
        $msg = "$Name"
        if ($Detail) { $msg += " - $Detail" }
        Write-Log $msg $level
    }

    # =========================================================================
    #  3. HELPERS
    # =========================================================================
    function Get-WebText {
        param([string]$Url, [hashtable]$Headers = @{})
        $resp = Invoke-WebRequest -Uri $Url -UseBasicParsing -UserAgent $UA -Headers $Headers -ErrorAction Stop
        $content = $resp.Content
        if ($content -is [byte[]]) { $content = [System.Text.Encoding]::UTF8.GetString($content) }
        return [string]$content
    }

    function Save-WebFile {
        param([string]$Url, [string]$OutFile, [hashtable]$Headers = @{})
        Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing -UserAgent $UA -Headers $Headers -ErrorAction Stop
    }

    function Set-RegDword {
        param([string]$Path, [string]$Name, [int]$Value)
        if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
        New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType DWord -Force | Out-Null
    }

    function Invoke-DefaultUserHive {
        # Runs $Action against the Default user profile (the template for new accounts).
        param([scriptblock]$Action)
        $hive = Join-Path $env:SystemDrive 'Users\Default\NTUSER.DAT'
        if (-not (Test-Path $hive)) { return }
        & reg.exe load 'HKU\OneShotDefault' $hive *> $null
        if ($LASTEXITCODE -ne 0) { return }
        try { & $Action 'Registry::HKEY_USERS\OneShotDefault' }
        finally {
            [gc]::Collect()
            [gc]::WaitForPendingFinalizers()
            Start-Sleep -Milliseconds 300
            & reg.exe unload 'HKU\OneShotDefault' *> $null
        }
    }

    function Test-InstalledByName {
        param([string]$Pattern)
        $keys = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
        [bool](Get-ItemProperty -Path $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like $Pattern })
    }

    function ConvertTo-IndexList {
        # "1,3,5-7" -> 0,2,4,5,6 (zero-based, unique, in range)
        param([string]$Text, [int]$Count)
        if ([string]::IsNullOrWhiteSpace($Text)) { return @() }
        if ($Text.Trim() -match '^(a|all)$') { return @(0..($Count - 1)) }
        $nums = foreach ($part in ($Text -split '[,\s]+')) {
            if ($part -match '^(\d+)-(\d+)$') { [int]$Matches[1]..[int]$Matches[2] }
            elseif ($part -match '^\d+$') { [int]$part }
        }
        @($nums | ForEach-Object { $_ - 1 } | Where-Object { $_ -ge 0 -and $_ -lt $Count } | Select-Object -Unique)
    }

    # =========================================================================
    #  4. WINGET
    # =========================================================================
    function Get-WingetPath {
        $cmd = Get-Command winget.exe -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
        $p = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
        if (Test-Path $p) { return $p }
        return $null
    }

    function Initialize-Winget {
        $w = Get-WingetPath
        if (-not $w) {
            Write-Log 'winget not found - asking Windows to register App Installer...' WARN
            try { Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction Stop } catch { }
            Start-Sleep -Seconds 3
            $w = Get-WingetPath
        }
        return $w
    }

    function Get-InstalledWingetIds {
        # One 'winget export' (run in the background during the scan) replaces a 'winget list' per app.
        param([string]$Tmp)
        $ids = @{}
        if (Test-Path $Tmp) {
            try {
                $json = Get-Content $Tmp -Raw | ConvertFrom-Json
                foreach ($src in $json.Sources) {
                    foreach ($pkg in $src.Packages) { $ids[$pkg.PackageIdentifier.ToLower()] = $true }
                }
            }
            catch { }
            Remove-Item $Tmp -Force -ErrorAction SilentlyContinue
        }
        return $ids
    }

    function Install-WingetApp {
        param([string]$Name, [string]$Id, [string]$Scope, [bool]$RunAsUser = $false, [string]$Section = 'Apps', [string]$Source = 'winget')
        Write-Log "Installing $Name ($Id)" STEP

        # Already found by the scan? Skip without asking winget again (saves seconds per app).
        if ($State.InstalledIds -and $State.InstalledIds.ContainsKey($Id.ToLower())) {
            Add-Result $Section $Name 'SKIP' 'already installed'; return
        }

        $mode  = $(if ($State.Interactive) { '--interactive' } else { '--silent' })
        $wArgs = @('install', '--id', $Id, '--exact', $mode, '--source', $Source,
                   '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
        if ($Scope) { $wArgs += @('--scope', $Scope) }

        if ($RunAsUser) {
            $code = Invoke-WingetAsUser -WingetArgs $wArgs -Id $Id
        }
        else {
            $code = Invoke-WingetQuiet -WingetArgs $wArgs -Name $Name
            # 0x8A150014 = no package found. With --exact, winget also matches upper/lower case,
            # so a wrongly-cased ID in apps.json fails; retry once without --exact.
            if ($code -eq -1978335212) {
                Write-Log "  '$Id' not found with exact case - retrying" WARN
                $code = Invoke-WingetQuiet -WingetArgs @($wArgs | Where-Object { $_ -ne '--exact' }) -Name $Name
            }
            # 0x8A150056 = this installer refuses to run as Administrator (e.g. Spotify).
            # Retry automatically as the signed-in user without admin rights.
            if ($code -eq -1978335146) {
                Write-Log "  $Name can't install as Administrator - retrying as your normal user" WARN
                $code = Invoke-WingetAsUser -WingetArgs $wArgs -Id $Id
            }
        }

        # The Store refused because nobody is signed in: ask, then retry once
        if ($Source -eq 'msstore' -and $code -ne 0 -and $State.LastOutput -match 'store account|acquisition') {
            switch (Request-StoreSignIn $Name) {
                'retry' { $code = Invoke-WingetQuiet -WingetArgs $wArgs -Name $Name }
                'skip'  { $State.StoreSkip = $true; Add-Result $Section $Name 'SKIP' 'needs a Microsoft Store sign-in'; return }
                default { $State.Quit = $true; Add-Result $Section $Name 'SKIP' 'stopped by you'; return }
            }
        }

        switch ($code) {
            0           { Add-Result $Section $Name 'OK' }
            -1978335135 { Add-Result $Section $Name 'SKIP' 'already installed' }        # 0x8A150061
            -1978335189 { Add-Result $Section $Name 'SKIP' 'already up to date' }       # 0x8A15002B
            -1978334967 { Add-Result $Section $Name 'OK' 'restart needed to finish'     # 0x8A150109
                          $State.Reboot = $true }
            -1978335215 { Add-Result $Section $Name 'FAIL' 'installer changed since winget last checked it - skipped for safety, try again later' }  # 0x8A150011 hash mismatch
            default     { Add-Result $Section $Name 'FAIL' ("winget exit code $code (0x{0:X8})" -f $code) }
        }
    }

    function Invoke-WingetQuiet {
        # Runs winget behind a small spinner instead of its raw output.
        # If it fails, the last lines of winget's output are saved in the log for troubleshooting.
        param([string[]]$WingetArgs, [string]$Name)
        $out = Join-Path $WorkDir 'winget-out.txt'
        $p = Start-Process -FilePath $State.Winget -ArgumentList $WingetArgs -NoNewWindow -PassThru `
                          -RedirectStandardOutput $out -RedirectStandardError "$out.err"
        $null = $p.Handle   # needed so ExitCode can be read later
        $spin = '|/-\'
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $k = 0
        while (-not $p.HasExited) {
            $what = $(if ($State.Interactive) { "waiting for $Name setup window" } else { "installing $Name" })
            Write-Host ("`r    {0} {1}... {2:N0}s   " -f $spin[$k % 4], $what, $sw.Elapsed.TotalSeconds) -NoNewline -ForegroundColor DarkCyan
            Start-Sleep -Milliseconds 150
            $k++
        }
        $p.WaitForExit()
        Write-Host ("`r" + (' ' * 75) + "`r") -NoNewline
        $code = $p.ExitCode
        if ($code -ne 0 -and (Test-Path $out)) {
            Get-Content $out -Tail 15 | Where-Object { $_.Trim() } | ForEach-Object { Add-Content -Path $LogFile -Value "    winget: $_" -ErrorAction SilentlyContinue }
        }
        $State.LastOutput = $(if (Test-Path $out) { Get-Content $out -Raw } else { '' })
        Remove-Item $out, "$out.err" -Force -ErrorAction SilentlyContinue
        return $code
    }

    function Invoke-WingetAsUser {
        # Some installers (e.g. Spotify) refuse to run as Administrator.
        # This runs winget as the signed-in user WITHOUT admin rights, using a
        # one-time scheduled task, waits for it, and returns winget's exit code.
        param([string[]]$WingetArgs, [string]$Id)

        $user = (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).UserName
        if (-not $user) { $user = "$env:USERDOMAIN\$env:USERNAME" }

        # Use the winget alias from that user's profile when we can find it
        $exe = $State.Winget
        $profilePath = (Get-CimInstance Win32_UserProfile -ErrorAction SilentlyContinue |
                        Where-Object { $_.LocalPath -and $_.LocalPath.EndsWith('\' + $user.Split('\')[-1]) } |
                        Select-Object -First 1).LocalPath
        if ($profilePath) {
            $alias = Join-Path $profilePath 'AppData\Local\Microsoft\WindowsApps\winget.exe'
            if (Test-Path $alias) { $exe = $alias }
        }

        $taskName = 'OneShot-' + ($Id -replace '[^A-Za-z0-9]', '')
        Write-Log "  running as $user without admin rights (this installer requires it)" INFO
        try {
            $action    = New-ScheduledTaskAction -Execute $exe -Argument ($WingetArgs -join ' ')
            $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
            $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
            Register-ScheduledTask -TaskName $taskName -Action $action -Principal $principal -Settings $settings -Force | Out-Null

            $started = Get-Date
            Start-ScheduledTask -TaskName $taskName
            Start-Sleep -Seconds 3
            do {
                Start-Sleep -Seconds 2
                $task = Get-ScheduledTask -TaskName $taskName
                $info = Get-ScheduledTaskInfo -TaskName $taskName
                $done = ($task.State -ne 'Running' -and $task.State -ne 'Queued' -and $info.LastRunTime -ge $started.AddSeconds(-5))
            } until ($done -or ((Get-Date) - $started).TotalMinutes -gt 30)

            return [int]$info.LastTaskResult
        }
        catch {
            Write-Log "  could not start the non-admin install: $($_.Exception.Message)" WARN
            return -1
        }
        finally {
            Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
        }
    }

    # =========================================================================
    #  5. BLOATWARE
    # =========================================================================
    # Warn = shown with [!] - only remove if you don't use it.
    # Never touched: Store, Calculator, Photos, Notepad, Media Player,
    # Snipping Tool, Terminal, Xbox sign-in components.
    $BloatCatalog = @(
        @{ Name = 'News';                       Pattern = @('Microsoft.BingNews') }
        @{ Name = 'Weather';                    Pattern = @('Microsoft.BingWeather') }
        @{ Name = 'Tips';                       Pattern = @('Microsoft.Getstarted') }
        @{ Name = 'Get Help';                   Pattern = @('Microsoft.GetHelp') }
        @{ Name = 'Feedback Hub';               Pattern = @('Microsoft.WindowsFeedbackHub') }
        @{ Name = 'Maps';                       Pattern = @('Microsoft.WindowsMaps') }
        @{ Name = 'People';                     Pattern = @('Microsoft.People') }
        @{ Name = 'Solitaire Collection';       Pattern = @('Microsoft.MicrosoftSolitaireCollection') }
        @{ Name = 'Clipchamp';                  Pattern = @('Clipchamp.Clipchamp') }
        @{ Name = 'Microsoft To Do';            Pattern = @('Microsoft.Todos') }
        @{ Name = 'Power Automate';             Pattern = @('Microsoft.PowerAutomateDesktop') }
        @{ Name = 'Microsoft 365 (Office hub)'; Pattern = @('Microsoft.MicrosoftOfficeHub') }
        @{ Name = 'Movies & TV';                Pattern = @('Microsoft.ZuneVideo') }
        @{ Name = 'Cortana';                    Pattern = @('Microsoft.549981C3F5F10') }
        @{ Name = 'Mixed Reality Portal';       Pattern = @('Microsoft.MixedReality.Portal') }
        @{ Name = 'Dev Home';                   Pattern = @('Microsoft.Windows.DevHome'); Extra = 'DevHome' }
        @{ Name = 'Candy Crush / King games';   Pattern = @('king.com.*') }
        @{ Name = 'Teams (personal)';           Pattern = @('MSTeams', 'MicrosoftTeams'); Warn = $true }
        @{ Name = 'Phone Link';                 Pattern = @('Microsoft.YourPhone'); Warn = $true }
        @{ Name = 'Outlook (new)';              Pattern = @('Microsoft.OutlookForWindows'); Warn = $true; Extra = 'Outlook' }
        @{ Name = 'Copilot';                    Pattern = @('Microsoft.Copilot'); Warn = $true; Extra = 'Copilot' }
        @{ Name = 'Xbox app (needed for Game Pass)';    Pattern = @('Microsoft.GamingApp'); Warn = $true }
        @{ Name = 'Xbox Game Bar (Win+G recording)';    Pattern = @('Microsoft.XboxGamingOverlay'); Warn = $true }
        @{ Name = 'OneDrive (back up your files first)'; Type = 'OneDrive'; Warn = $true }
    )

    function Test-OneDrive {
        (Test-Path (Join-Path $env:LOCALAPPDATA 'Microsoft\OneDrive\OneDrive.exe')) -or
        (Test-Path (Join-Path $env:ProgramFiles 'Microsoft OneDrive\OneDrive.exe')) -or
        (Test-Path (Join-Path ${env:ProgramFiles(x86)} 'Microsoft OneDrive\OneDrive.exe'))
    }

    function Find-Bloat {
        $installed   = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue)
        $provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue)
        foreach ($item in $BloatCatalog) {
            if ($item.Type -eq 'OneDrive') {
                if (Test-OneDrive) { $item }
                continue
            }
            $found = $false
            foreach ($p in $item.Pattern) {
                if ($installed   | Where-Object { $_.Name -like $p })        { $found = $true }
                if ($provisioned | Where-Object { $_.DisplayName -like $p }) { $found = $true }
            }
            if ($found) { $item }
        }
    }

    function Remove-OneDrive {
        Get-Process -Name OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        & $State.Winget uninstall --id Microsoft.OneDrive --exact --silent --accept-source-agreements --disable-interactivity *> $null
        if (Test-OneDrive) {
            foreach ($s in @((Join-Path $env:SystemRoot 'System32\OneDriveSetup.exe'), (Join-Path $env:SystemRoot 'SysWOW64\OneDriveSetup.exe'))) {
                if (Test-Path $s) { Start-Process -FilePath $s -ArgumentList '/uninstall' -Wait -ErrorAction SilentlyContinue }
            }
        }
        # Stop OneDrive from setting itself up for new user accounts
        Invoke-DefaultUserHive {
            param($Root)
            Remove-ItemProperty -Path "$Root\Software\Microsoft\Windows\CurrentVersion\Run" -Name 'OneDriveSetup' -ErrorAction SilentlyContinue
        }
        Start-Sleep -Seconds 2
        return (-not (Test-OneDrive))
    }

    function Remove-BloatItem {
        param($Item)
        Write-Log "Removing $($Item.Name)" STEP

        if ($Item.Type -eq 'OneDrive') {
            if (Remove-OneDrive) { Add-Result 'Bloat' $Item.Name 'OK' 'removed' }
            else                 { Add-Result 'Bloat' $Item.Name 'FAIL' 'OneDrive is still present' }
            return
        }

        foreach ($p in $Item.Pattern) {
            # Remove for every user account on this PC
            foreach ($pkg in @(Get-AppxPackage -AllUsers -Name $p -ErrorAction SilentlyContinue)) {
                try { Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop }
                catch { Write-Log "  $($pkg.Name): $($_.Exception.Message)" WARN }
            }
            # Remove from the Windows image so new accounts don't get it
            foreach ($prov in @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like $p })) {
                try { Remove-AppxProvisionedPackage -Online -PackageName $prov.PackageName -AllUsers -ErrorAction Stop | Out-Null }
                catch { Write-Log "  $($prov.DisplayName) (image): $($_.Exception.Message)" WARN }
            }
        }

        # Stop Windows Update from silently putting these back
        switch ($Item.Extra) {
            'Outlook' { Remove-Item 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\Orchestrator\UScheduler_Oobe\OutlookUpdate' -Recurse -Force -ErrorAction SilentlyContinue }
            'DevHome' { Remove-Item 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\Orchestrator\UScheduler_Oobe\DevHomeUpdate' -Recurse -Force -ErrorAction SilentlyContinue }
            'Copilot' {
                Set-RegDword 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1
                Set-RegDword 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1
            }
        }

        # Verify
        $left = foreach ($p in $Item.Pattern) { Get-AppxPackage -AllUsers -Name $p -ErrorAction SilentlyContinue }
        if ($left) { Add-Result 'Bloat' $Item.Name 'FAIL' 'Windows would not remove it completely' }
        else       { Add-Result 'Bloat' $Item.Name 'OK' 'removed for all users' }
    }

    function Block-SponsoredApps {
        Write-Log 'Blocking sponsored app auto-installs' STEP
        $cdmNames = @('SilentInstalledAppsEnabled', 'PreInstalledAppsEnabled', 'PreInstalledAppsEverEnabled',
                      'OemPreInstalledAppsEnabled', 'SystemPaneSuggestionsEnabled', 'SubscribedContent-338388Enabled')
        try {
            Set-RegDword 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsConsumerFeatures' 1
            foreach ($n in $cdmNames) { Set-RegDword 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' $n 0 }
            Invoke-DefaultUserHive {
                param($Root)
                foreach ($n in $cdmNames) { Set-RegDword "$Root\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager" $n 0 }
            }
            Add-Result 'Bloat' 'Block sponsored app installs' 'OK' 'this user + new users'
        }
        catch { Add-Result 'Bloat' 'Block sponsored app installs' 'FAIL' $_.Exception.Message }
    }

    # =========================================================================
    #  6. POWER PLAN
    # =========================================================================
    function Set-PowerPlan {
        # Uses Windows' own built-in "High performance" plan (always the same GUID on every PC).
        param([ValidateSet('High')][string]$Plan = 'High')
        $builtIn = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
        $label   = 'Power plan: High performance'
        Write-Log 'Setting power plan: High performance (Windows built-in)' STEP

        & powercfg.exe /setactive $builtIn 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) {
            # Some PCs hide the built-in plan. Bring it back from Windows' own template,
            # reusing an earlier copy if one exists so we never pile up duplicates.
            $guid = $null
            foreach ($line in (& powercfg.exe /list)) {
                if ($line -match 'GUID:\s*([0-9a-fA-F-]{36})\s*\((.+?)\)' -and $Matches[2].Trim() -eq 'High performance') { $guid = $Matches[1]; break }
            }
            if (-not $guid) {
                $out = (& powercfg.exe -duplicatescheme $builtIn 2>&1) | Out-String
                if ($out -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') { $guid = $Matches[1] }
            }
            if ($guid) { & powercfg.exe /setactive $guid 2>&1 | Out-Null }
        }

        # Check what Windows actually has active now, instead of trusting exit codes
        $active = (& powercfg.exe /getactivescheme) | Out-String
        if ($active -match $builtIn -or $active -match 'High performance') {
            Add-Result 'Tweaks' $label 'OK' 'active now'
        }
        else {
            Add-Result 'Tweaks' $label 'FAIL' 'Windows would not switch (many laptops only allow Balanced)'
        }
    }

    # =========================================================================
    #  7. GRAPHICS DRIVERS
    # =========================================================================
    function Get-GpuInfo {
        $info = @{ Nvidia = $null; Amd = $null; Intel = $null; All = @() }
        $gpus = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue)
        $info.All = $gpus
        foreach ($g in $gpus) {
            $pnp = [string]$g.PNPDeviceID
            if     ($pnp -match 'VEN_10DE' -and -not $info.Nvidia) { $info.Nvidia = $g }
            elseif ($pnp -match 'VEN_1002' -and -not $info.Amd)    { $info.Amd    = $g }
            elseif ($pnp -match 'VEN_8086' -and -not $info.Intel)  { $info.Intel  = $g }
        }
        return $info
    }

    function Get-NvidiaInstalledVersion {
        # Windows driver version 32.0.15.6094 -> NVIDIA version 560.94
        param($Gpu)
        try {
            $digits = ([string]$Gpu.DriverVersion).Replace('.', '')
            if ($Gpu.Name -notmatch 'NVIDIA' -or $digits.Length -lt 5) { return $null }
            return $digits.Substring($digits.Length - 5).Insert(3, '.')
        }
        catch { return $null }
    }

    function Get-NvidiaPfid {
        # Matches the GPU name against NVIDIA's own product list.
        param([string]$GpuName, [bool]$IsLaptop)
        $name = ($GpuName -replace '^NVIDIA\s+', '').Trim()
        try {
            [xml]$xml = Get-WebText 'https://www.nvidia.com/Download/API/lookupValueSearch.aspx?TypeID=3'
            $hit = $xml.SelectNodes('//*[Name and Value]') |
                   Where-Object { $_.Name.Trim() -eq $GpuName.Trim() -or $_.Name.Trim() -eq $name } | Select-Object -First 1
            if ($hit) { return [string]$hit.Value.Trim() }
        }
        catch { Write-Log "NVIDIA product lookup failed: $($_.Exception.Message)" WARN }

        # Driver not installed yet (shows as 'Microsoft Basic Display Adapter') or unknown name:
        # desktop GeForce drivers are one unified package, so any recent desktop card works.
        if (-not $IsLaptop) {
            Write-Log "GPU '$name' not matched - using the generic desktop GeForce driver list" WARN
            return '933'   # GeForce RTX 3070 (desktop)
        }
        return $null
    }

    function Get-NvidiaDriverList {
        param([string]$Pfid, [bool]$Studio)
        $osId = if ([Environment]::OSVersion.Version.Build -ge 22000) { 135 } else { 57 }
        $crd  = if ($Studio) { 1 } else { 0 }
        $url  = 'https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php' +
                "?func=DriverManualLookup&pfid=$Pfid&osID=$osId&languageCode=1033&beta=0&isWHQL=1" +
                "&dltype=-1&dch=1&upCRD=$crd&qnf=0&sort1=0&numberOfResults=10"
        try {
            $json = Get-WebText $url | ConvertFrom-Json
            @($json.IDS | ForEach-Object {
                $d = $_.downloadInfo
                if ($d.DownloadURL -and $d.Version) {
                    [pscustomobject]@{
                        Version = [string]$d.Version
                        Url     = [string]$d.DownloadURL
                        Date    = [string]$d.ReleaseDateTime
                        Type    = if ($Studio) { 'Studio' } else { 'Game Ready' }
                    }
                }
            })
        }
        catch {
            Write-Log "NVIDIA driver list failed ($(if ($Studio) {'Studio'} else {'Game Ready'})): $($_.Exception.Message)" WARN
            @()
        }
    }

    function Get-7Zip {
        $paths = @((Join-Path $env:ProgramFiles '7-Zip\7z.exe'), (Join-Path ${env:ProgramFiles(x86)} '7-Zip\7z.exe'))
        foreach ($p in $paths) { if (Test-Path $p) { return $p } }
        Write-Log '7-Zip is needed to unpack the NVIDIA driver - installing it' STEP
        & $State.Winget install --id 7zip.7zip --exact --silent --source winget --accept-package-agreements --accept-source-agreements --disable-interactivity *> $null
        foreach ($p in $paths) { if (Test-Path $p) { return $p } }
        return $null
    }

    function Install-NvidiaDriver {
        param($Driver, [bool]$Clean, [bool]$Custom)
        $label = "NVIDIA $($Driver.Type) driver $($Driver.Version)"
        $dir   = Join-Path $WorkDir 'nvidia'
        $exe   = Join-Path $dir "nvidia-$($Driver.Version).exe"
        $out   = Join-Path $dir 'extracted'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Remove-Item $out -Recurse -Force -ErrorAction SilentlyContinue

        try {
            Write-Log "Downloading $label (around 700-900 MB, please wait)" STEP
            Save-WebFile $Driver.Url $exe

            if ($Custom) {
                # NVIDIA's own installer: choose Custom (Advanced) there to pick components or a clean install
                Write-Log '  Opening the NVIDIA installer - pick "Custom (Advanced)" there to choose components.' STEP
                $p = Start-Process -FilePath $exe -Wait -PassThru
                if ($p.ExitCode -eq 0 -or $p.ExitCode -eq 1) { Add-Result 'Drivers' $label 'OK' 'installed with NVIDIA installer'; $State.Reboot = $true }
                else { Add-Result 'Drivers' $label 'FAIL' "NVIDIA installer closed with exit code $($p.ExitCode)" }
                return
            }

            $7z = Get-7Zip
            if (-not $7z) { throw 'could not find or install 7-Zip to unpack the driver' }

            # Driver only: no NVIDIA App, no telemetry
            Write-Log 'Unpacking driver' STEP
            & $7z x -y -bso0 -bsp0 "-o$out" $exe 'Display.Driver' 'HDAudio' 'NVI2' 'PhysX' 'EULA.txt' 'ListDevices.txt' 'setup.cfg' 'setup.exe' | Out-Null
            $setup = Join-Path $out 'setup.exe'
            if (-not (Test-Path $setup)) { throw "unpacking failed (7-Zip exit code $LASTEXITCODE)" }

            # Remove references to files we did not unpack
            $cfg = Join-Path $out 'setup.cfg'
            (Get-Content $cfg) | Where-Object { $_ -notmatch 'EulaHtmlFile|FunctionalConsentFile|PrivacyPolicyFile' } | Set-Content $cfg

            $nvArgs = '-s -noreboot -noeula -nofinish -passive'
            if ($Clean) { $nvArgs += ' -clean' }
            Write-Log "Installing $label (screen may flicker)" STEP
            $p = Start-Process -FilePath $setup -ArgumentList $nvArgs -Wait -PassThru

            switch ($p.ExitCode) {
                0       { Add-Result 'Drivers' $label 'OK' }
                1       { Add-Result 'Drivers' $label 'OK' 'restart needed to finish'; $State.Reboot = $true }
                default { throw "silent install failed (setup exit code $($p.ExitCode))" }
            }
        }
        catch {
            Write-Log "  $($_.Exception.Message)" WARN
            if (Test-Path $exe) {
                # Plan B: run NVIDIA's own full installer so the user can finish it by hand
                Write-Log '  Opening the NVIDIA installer - choose "NVIDIA Graphics Driver" and click through it.' WARN
                $p = Start-Process -FilePath $exe -Wait -PassThru
                if ($p.ExitCode -eq 0 -or $p.ExitCode -eq 1) { Add-Result 'Drivers' $label 'OK' 'installed with NVIDIA installer'; $State.Reboot = $true }
                else { Add-Result 'Drivers' $label 'FAIL' "NVIDIA installer exit code $($p.ExitCode)" }
            }
            else {
                Add-Result 'Drivers' $label 'FAIL' $_.Exception.Message
                Start-Process 'https://www.nvidia.com/en-us/drivers/'
            }
        }
        finally {
            Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    function Install-NvidiaApp {
        $name = 'NVIDIA App'
        if (Test-InstalledByName 'NVIDIA App*') { Add-Result 'Drivers' $name 'SKIP' 'already installed'; return }
        $page = 'https://www.nvidia.com/en-us/software/nvidia-app/'
        $exe  = Join-Path $WorkDir 'NVIDIA_app_setup.exe'
        try {
            Write-Log 'Finding the latest NVIDIA App' STEP
            $m = [regex]::Match((Get-WebText $page), 'https://us\.download\.nvidia\.com/nvapp/client/[\d.]+/NVIDIA_app_v[\d.]+\.exe')
            if (-not $m.Success) { throw 'download link not found on NVIDIA site' }
            Save-WebFile $m.Value $exe
            Write-Log 'Installing NVIDIA App' STEP
            $p = Start-Process -FilePath $exe -ArgumentList '-s -noreboot -noeula' -Wait -PassThru
            if ($p.ExitCode -eq 0 -or $p.ExitCode -eq 1) { Add-Result 'Drivers' $name 'OK' }
            else { Add-Result 'Drivers' $name 'FAIL' "installer exit code $($p.ExitCode)" }
        }
        catch {
            Add-Result 'Drivers' $name 'FAIL' "$($_.Exception.Message) - opened the download page"
            Start-Process $page
        }
        finally { Remove-Item $exe -Force -ErrorAction SilentlyContinue }
    }

    function Install-AmdSoftware {
        $name = 'AMD Software: Adrenalin Edition'
        $page = 'https://www.amd.com/en/support/download/drivers.html'
        $exe  = Join-Path $WorkDir 'amd-autodetect.exe'
        try {
            Write-Log 'Finding the AMD auto-detect installer' STEP
            $m = [regex]::Match((Get-WebText $page), 'https://drivers\.amd\.com/drivers/installer/[^"''\s<>]+?\.exe')
            if (-not $m.Success) { throw 'download link not found on AMD site' }
            Save-WebFile $m.Value $exe @{ Referer = 'https://www.amd.com/' }
            Write-Log 'AMD installer opened - it detects your GPU. Finish it in its own window.' STEP
            $p = Start-Process -FilePath $exe -Wait -PassThru
            Add-Result 'Drivers' $name 'OK' "installer closed (exit code $($p.ExitCode))"
            $State.Reboot = $true
        }
        catch {
            Add-Result 'Drivers' $name 'FAIL' "$($_.Exception.Message) - opened AMD's driver page"
            Start-Process $page
        }
        finally { Remove-Item $exe -Force -ErrorAction SilentlyContinue }
    }

    function Install-GithubApp {
        # For apps that are not on winget: downloads the newest release file from GitHub and runs it.
        # apps.json: { "name": "...", "github": "owner/repo", "asset": "file-name-*.exe", "args": "--silent" }
        param([string]$Name, [string]$Repo, [string]$Asset, [string]$InstallerArgs)
        Write-Log "Installing $Name (GitHub: $Repo)" STEP

        if (Test-InstalledByName "$Name*") { Add-Result 'Apps' $Name 'SKIP' 'already installed'; return }

        $file = $null
        try {
            $rel   = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -UseBasicParsing -UserAgent $UA -ErrorAction Stop
            # (note: PowerShell variable names ignore case, so this must not be called $asset)
            $relFile = $rel.assets | Where-Object { $_.name -like $Asset } | Select-Object -First 1
            if (-not $relFile) { throw "no file matching '$Asset' in release $($rel.tag_name)" }

            $file = Join-Path $WorkDir $relFile.name
            Write-Log "  downloading $($relFile.name) from release $($rel.tag_name)"
            Save-WebFile $relFile.browser_download_url $file

            if ($InstallerArgs -and -not $State.Interactive) { $p = Start-Process -FilePath $file -ArgumentList $InstallerArgs -Wait -PassThru }
            else                { $p = Start-Process -FilePath $file -Wait -PassThru }

            if ($p.ExitCode -eq 0) { Add-Result 'Apps' $Name 'OK' "release $($rel.tag_name) from GitHub" }
            else                   { Add-Result 'Apps' $Name 'FAIL' "installer exit code $($p.ExitCode)" }
        }
        catch { Add-Result 'Apps' $Name 'FAIL' $_.Exception.Message }
        finally { if ($file) { Remove-Item $file -Force -ErrorAction SilentlyContinue } }
    }

    function Install-IntelDsa {
        Install-WingetApp -Name 'Intel Driver & Support Assistant' -Id 'Intel.IntelDriverAndSupportAssistant' -Section 'Drivers'
        $last = $Results[$Results.Count - 1]
        if ($last.Status -ne 'FAIL') {
            Write-Log 'Opening Intel DSA - click Download/Install next to your graphics driver there.' INFO
            Start-Process 'https://www.intel.com/content/www/us/en/support/detect.html'
        }
    }

    # =========================================================================
    #  7b. MICROSOFT STORE SIGN-IN CHECK
    # =========================================================================
    function Show-Choice {
        # A small light dialog with one button per choice; returns the text of the clicked button.
        # Falls back to a numbered question in the console when the window can't open.
        param([string]$Title, [string]$Message, [string[]]$Choices)
        if ($State.Gui) {
            try {
                $font   = New-Object System.Drawing.Font('Segoe UI', 9.5)
                $widths = @($Choices | ForEach-Object { [math]::Max(96, [System.Windows.Forms.TextRenderer]::MeasureText($_, $font).Width + 36) })
                $dlgW   = [math]::Max(460, ($widths | Measure-Object -Sum).Sum + 8 * ($Choices.Count - 1) + 40)
                $dlg = New-Object System.Windows.Forms.Form
                $dlg.Text = $Title
                $dlg.ClientSize = New-Object System.Drawing.Size($dlgW, 210)
                $dlg.StartPosition = 'CenterScreen'
                $dlg.FormBorderStyle = 'FixedDialog'
                $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
                $dlg.TopMost = $true
                $dlg.BackColor = [System.Drawing.Color]::White
                $dlg.Font = $font
                $msgLbl = New-Object System.Windows.Forms.Label
                $msgLbl.Location = New-Object System.Drawing.Point(20, 18)
                $msgLbl.Size = New-Object System.Drawing.Size(($dlgW - 40), 120)
                $msgLbl.Text = $Message
                $msgLbl.ForeColor = [System.Drawing.Color]::FromArgb(24, 24, 27)
                $dlg.Controls.Add($msgLbl)
                $script:oneShotChoice = $Choices[-1]
                $x = $dlgW - 20
                for ($i = $Choices.Count - 1; $i -ge 0; $i--) {
                    $w = $widths[$i]
                    $x -= $w
                    $b = New-Object System.Windows.Forms.Button
                    $b.Text = $Choices[$i]
                    $b.Location = New-Object System.Drawing.Point($x, 156)
                    $b.Size = New-Object System.Drawing.Size($w, 34)
                    $b.FlatStyle = 'Flat'
                    $b.Cursor = 'Hand'
                    if ($i -eq 0) {
                        $b.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 27); $b.ForeColor = [System.Drawing.Color]::White
                        $b.FlatAppearance.BorderSize = 0
                    }
                    else {
                        $b.BackColor = [System.Drawing.Color]::White
                        $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(229, 229, 234)
                    }
                    $b.Add_Click({ $script:oneShotChoice = $this.Text; $dlg.Close() })
                    $dlg.Controls.Add($b)
                    $x -= 8
                }
                [void]$dlg.ShowDialog()
                $dlg.Dispose()
                return $script:oneShotChoice
            }
            catch { }
        }
        Write-Host "`n$Message" -ForegroundColor Yellow
        for ($i = 0; $i -lt $Choices.Count; $i++) { Write-Host ('  {0}. {1}' -f ($i + 1), $Choices[$i]) }
        $n = 0
        do { [void][int]::TryParse((Read-Host 'Choose a number'), [ref]$n) } until ($n -ge 1 -and $n -le $Choices.Count)
        return $Choices[$n - 1]
    }

    function Request-StoreSignIn {
        # Called only when the Microsoft Store refused an install for lack of a signed-in account.
        # Returns 'retry', 'skip' (skip all Store apps) or 'quit'.
        param([string]$Name)
        Write-Log "  Microsoft Store says $Name needs a signed-in account" WARN
        $msg = "The Microsoft Store needs you to be signed in to install $Name.`n`n" +
               "Sign in and OneShot will try again, or skip the Store apps, or quit."
        switch (Show-Choice 'Microsoft Store sign-in' $msg @('Sign in and retry', 'Skip Store apps', 'Quit')) {
            'Sign in and retry' {
                Start-Process 'ms-windows-store://home'
                $done = Show-Choice 'Microsoft Store sign-in' ("The Microsoft Store is open.`n`nClick your profile picture at the top and sign in, " +
                                                              "then come back here and click 'I have signed in'.") @('I have signed in', 'Skip Store apps')
                if ($done -eq 'I have signed in') { return 'retry' }
                return 'skip'
            }
            'Skip Store apps' { return 'skip' }
            default           { return 'quit' }
        }
    }

    # =========================================================================
    #  8. PICKER - WINDOW
    # =========================================================================
    function Show-PickerWindow {
        param($Apps, $InstalledIds, $Gpu, $NvLists, $Bloat, [bool]$IsLaptop)

        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        [System.Windows.Forms.Application]::EnableVisualStyles()

        function New-Ctl {
            param([string]$Type, [int]$X, [int]$Y, [int]$W, [int]$H, [string]$Text)
            $c = New-Object "System.Windows.Forms.$Type"
            $c.Location = New-Object System.Drawing.Point($X, $Y)
            $c.Size     = New-Object System.Drawing.Size($W, $H)
            if ($PSBoundParameters.ContainsKey('Text')) { $c.Text = $Text }
            $c
        }

        # ---------------- Colours: light and minimal, one accent ----------------
        $cBg     = [System.Drawing.Color]::FromArgb(255, 255, 255)
        $cCard   = [System.Drawing.Color]::FromArgb(247, 247, 249)
        $cHover  = [System.Drawing.Color]::FromArgb(240, 240, 244)
        $cLine   = [System.Drawing.Color]::FromArgb(229, 229, 234)
        $cText   = [System.Drawing.Color]::FromArgb(24, 24, 27)
        $cMuted  = [System.Drawing.Color]::FromArgb(113, 113, 122)
        $cAccent = [System.Drawing.Color]::FromArgb(37, 99, 235)
        $cAccHi  = [System.Drawing.Color]::FromArgb(63, 63, 70)
        $cWarn   = [System.Drawing.Color]::FromArgb(194, 65, 12)
        $fUi     = New-Object System.Drawing.Font('Segoe UI', 9.5)
        $fBold   = New-Object System.Drawing.Font('Segoe UI Semibold', 10)

        $form = New-Object System.Windows.Forms.Form
        $form.Text            = "OneShot $($Config.Version)"
        $form.ClientSize      = New-Object System.Drawing.Size(560, 704)
        $form.StartPosition   = 'CenterScreen'
        $form.FormBorderStyle = 'FixedDialog'
        $form.MaximizeBox     = $false
        $form.Font            = $fUi
        $form.TopMost         = $true
        $form.BackColor       = $cBg
        $form.ForeColor       = $cText


        # ---------------- Header: name, version, one thin rule ----------------
        $lblTitle = New-Ctl 'Label' 14 12 300 34 'OneShot'
        $lblTitle.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 18)
        $lblTitle.ForeColor = $cText
        $lblTitle.Tag = 'keep'
        $form.Controls.Add($lblTitle)
        $lblSub = New-Ctl 'Label' 300 21 244 20 "v$($Config.Version)  -  $env:COMPUTERNAME"
        $lblSub.TextAlign = 'MiddleRight'
        $lblSub.ForeColor = $cMuted
        $lblSub.Tag = 'keep'
        $form.Controls.Add($lblSub)
        $rule = New-Ctl 'Panel' 0 60 560 1
        $rule.BackColor = $cLine
        $rule.Tag = 'keep'
        $form.Controls.Add($rule)

        # ---------------- Tabs: text buttons with a moving underline ----------------
        $pages   = [ordered]@{}
        $tabBtns = @{}
        $underline = New-Ctl 'Panel' 16 104 100 2
        $underline.BackColor = $cAccent
        $underline.Tag = 'keep'
        $form.Controls.Add($underline)
        $showPage = {
            param($name)
            foreach ($k in @($pages.Keys)) {
                $active = ($k -eq $name)
                $pages[$k].Visible     = $active
                $tabBtns[$k].ForeColor = $(if ($active) { $cText } else { $cMuted })
                if ($active) {
                    $underline.Left  = $tabBtns[$k].Left
                    $underline.Width = $tabBtns[$k].Width
                }
            }
        }
        function New-Page {
            param([string]$Name, [int]$X, [int]$W)
            $btn = New-Ctl 'Button' $X 70 $W 34 $Name
            $btn.Tag = $Name
            $btn.Add_Click({ & $showPage $this.Tag })
            $form.Controls.Add($btn)
            $tabBtns[$Name] = $btn
            $page = New-Ctl 'Panel' 4 114 552 534
            $form.Controls.Add($page)
            $pages[$Name] = $page
            $page
        }

        # ---------------- Apps tab: a table with Install and Custom setup per app ----------------
        $tApps = New-Page 'Apps' 16 70

        $grid = New-Ctl 'DataGridView' 12 8 528 470
        $grid.Tag = 'keep'
        $grid.AllowUserToAddRows       = $false
        $grid.AllowUserToDeleteRows    = $false
        $grid.AllowUserToResizeRows    = $false
        $grid.AllowUserToResizeColumns = $false
        $grid.RowHeadersVisible        = $false
        $grid.MultiSelect              = $false
        $grid.SelectionMode            = 'FullRowSelect'
        $grid.BorderStyle              = 'None'
        $grid.CellBorderStyle          = 'SingleHorizontal'
        $grid.GridColor                = $cLine
        $grid.BackgroundColor          = $cBg
        $grid.EnableHeadersVisualStyles = $false
        $grid.ColumnHeadersBorderStyle = 'None'
        $grid.ColumnHeadersHeightSizeMode = 'DisableResizing'
        $grid.ColumnHeadersHeight      = 30
        $grid.ColumnHeadersDefaultCellStyle.BackColor          = $cBg
        $grid.ColumnHeadersDefaultCellStyle.ForeColor          = $cMuted
        $grid.ColumnHeadersDefaultCellStyle.SelectionBackColor = $cBg
        $grid.ColumnHeadersDefaultCellStyle.Font               = $fUi
        $grid.DefaultCellStyle.BackColor          = $cBg
        $grid.DefaultCellStyle.ForeColor          = $cText
        $grid.DefaultCellStyle.SelectionBackColor = [System.Drawing.Color]::FromArgb(239, 244, 255)
        $grid.DefaultCellStyle.SelectionForeColor = $cText
        $grid.DefaultCellStyle.Font               = New-Object System.Drawing.Font('Segoe UI', 10)
        $grid.RowTemplate.Height = 36
        $grid.AutoSizeColumnsMode = 'Fill'

        $colPick = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
        $colPick.HeaderText = 'Install'; $colPick.ReadOnly = $true; $colPick.FlatStyle = 'Flat'; $colPick.AutoSizeMode = 'None'; $colPick.Width = 62
        $colName = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
        $colName.HeaderText = 'App'; $colName.ReadOnly = $true; $colName.SortMode = 'NotSortable'
        $colInfo = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
        $colInfo.HeaderText = 'Status'; $colInfo.ReadOnly = $true; $colInfo.SortMode = 'NotSortable'; $colInfo.AutoSizeMode = 'None'; $colInfo.Width = 120
        $colSetup = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
        $colSetup.HeaderText = 'Custom setup'; $colSetup.ReadOnly = $true; $colSetup.FlatStyle = 'Flat'; $colSetup.AutoSizeMode = 'None'; $colSetup.Width = 104
        foreach ($col in @($colPick, $colName, $colInfo, $colSetup)) { [void]$grid.Columns.Add($col) }

        foreach ($a in $Apps) {
            $status = ''; $statusColor = $cMuted; $hasSetup = $true
            if ($a.PSObject.Properties['github']) { $status = 'GitHub'; $statusColor = $cWarn }
            elseif ($InstalledIds.ContainsKey($a.id.ToLower())) { $status = 'Installed' }
            elseif ($a.PSObject.Properties['source'] -and $a.source -eq 'msstore') { $status = 'Store'; $statusColor = $cAccent; $hasSetup = $false }
            $r = $grid.Rows[$grid.Rows.Add($false, $a.name, $status, $false)]
            $r.Cells[2].Style.ForeColor = $statusColor
            $r.Cells[2].Style.SelectionForeColor = $statusColor
            if (-not $hasSetup) {
                # Store apps install with no setup screens, so there is nothing to customise
                $r.Cells[3].Tag = 'off'
                $r.Cells[3].ToolTipText = 'Microsoft Store apps have no setup screens'
                $r.Cells[3].Style.BackColor = $cBg
                $r.Cells[3].Style.ForeColor = $cLine
            }
        }
        $tApps.Controls.Add($grid)

        # Count of ticked apps, shown at the bottom left
        $updateCount = {
            $n = 0
            foreach ($row in $grid.Rows) { if ($row.Cells[0].Value -eq $true) { $n++ } }
            $lblHint.Text = $(if ($n -gt 0) { "$n app(s) selected" } else { 'Nothing runs until you click Start.' })
            $lblHint.ForeColor = $(if ($n -gt 0) { $cText } else { $cMuted })
        }
        # Big targets: a click anywhere on a row ticks Install; the Custom setup column ticks itself
        $toggle = {
            param([int]$RowIndex, [int]$Col)
            if ($RowIndex -lt 0) { return }
            $row = $grid.Rows[$RowIndex]
            if ($Col -eq 3) {
                if ($row.Cells[3].Tag -eq 'off') { return }
                $row.Cells[3].Value = -not ($row.Cells[3].Value -eq $true)
            }
            else { $row.Cells[0].Value = -not ($row.Cells[0].Value -eq $true) }
        }
        $grid.Add_CellClick({ param($s, $e) & $toggle $e.RowIndex $e.ColumnIndex })
        $grid.Add_KeyDown({
            param($s, $e)
            if ($e.KeyCode -eq 'Space' -and $grid.CurrentRow) { & $toggle $grid.CurrentRow.Index 0; $e.Handled = $true }
        })

        # Draw bigger, flat tick boxes (Windows' own are tiny and can't be resized)
        $boxPen   = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(161, 161, 170), 1.5)
        $offPen   = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(235, 235, 238), 1.5)
        $tickPen  = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 2.2)
        $fillDark = New-Object System.Drawing.SolidBrush($cText)
        $grid.Add_CellPainting({
            param($s, $e)
            if ($e.RowIndex -lt 0 -or ($e.ColumnIndex -ne 0 -and $e.ColumnIndex -ne 3)) { return }
            $e.PaintBackground($e.CellBounds, $true)
            $size = 18
            $x = $e.CellBounds.X + [int](($e.CellBounds.Width - $size) / 2)
            $y = $e.CellBounds.Y + [int](($e.CellBounds.Height - $size) / 2)
            $g = $e.Graphics
            $g.SmoothingMode = 'AntiAlias'
            if ($grid.Rows[$e.RowIndex].Cells[$e.ColumnIndex].Tag -eq 'off') {
                $g.DrawRectangle($offPen, $x, $y, $size, $size)
            }
            elseif ($e.Value -eq $true) {
                $g.FillRectangle($fillDark, $x, $y, $size + 1, $size + 1)
                $g.DrawLines($tickPen, [System.Drawing.Point[]]@(
                    (New-Object System.Drawing.Point(($x + 4), ($y + 9))),
                    (New-Object System.Drawing.Point(($x + 8), ($y + 13))),
                    (New-Object System.Drawing.Point(($x + 14), ($y + 5)))))
            }
            else {
                $g.DrawRectangle($boxPen, $x, $y, $size, $size)
            }
            $e.Handled = $true
        })
        $grid.Add_CellValueChanged({
            param($s, $e)
            if ($e.RowIndex -lt 0) { return }
            $row = $grid.Rows[$e.RowIndex]
            # Custom setup implies Install
            if ($e.ColumnIndex -eq 3 -and $row.Cells[3].Value -eq $true) { $row.Cells[0].Value = $true }
            if ($e.ColumnIndex -eq 0 -and $row.Cells[0].Value -ne $true) { $row.Cells[3].Value = $false }
            & $updateCount
        })

        $setAll = {
            param([bool]$On)
            foreach ($row in $grid.Rows) { $row.Cells[0].Value = $On; if (-not $On) { $row.Cells[3].Value = $false } }
            & $updateCount
        }
        $btnAll = New-Ctl 'Button' 12 488 90 32 'Select all'
        $btnAll.Add_Click({ & $setAll $true })
        $tApps.Controls.Add($btnAll)
        $btnNone = New-Ctl 'Button' 108 488 90 32 'Clear'
        $btnNone.Add_Click({ & $setAll $false })
        $tApps.Controls.Add($btnNone)
        $lblSetupHint = New-Ctl 'Label' 210 494 330 22 'Custom setup opens that app''s own installer.'
        $lblSetupHint.TextAlign = 'MiddleRight'
        $lblSetupHint.Tag = 'keep'
        $lblSetupHint.ForeColor = $cMuted
        $tApps.Controls.Add($lblSetupHint)

        # ---------------- Drivers tab ----------------
        $tDrv = New-Page 'Drivers' 102 84

        $gpuNames = ($Gpu.All | ForEach-Object { $_.Name }) -join ', '
        if (-not $gpuNames) { $gpuNames = 'none found' }
        $tDrv.Controls.Add((New-Ctl 'Label' 12 10 528 36 "Graphics found on this PC: $gpuNames"))
        $y = 52

        $cbNv = $null; $rbStudio = $null; $cmbNv = $null; $cbNvClean = $null; $cbNvApp = $null; $cbNvCustom = $null
        $cbAmd = $null; $cbIntel = $null

        if ($Gpu.Nvidia) {
            $cur = Get-NvidiaInstalledVersion $Gpu.Nvidia
            $title = "NVIDIA - $($Gpu.Nvidia.Name)"
            if ($cur) { $title += "  (current driver $cur)" }
            $grpNv = New-Ctl 'GroupBox' 12 $y 528 214 $title
            $tDrv.Controls.Add($grpNv)

            $cbNv = New-Ctl 'CheckBox' 12 24 400 22 'Install NVIDIA graphics driver'
            $grpNv.Controls.Add($cbNv)
            $rbGr = New-Ctl 'RadioButton' 32 52 110 22 'Game Ready'
            $rbGr.Checked = $true
            $grpNv.Controls.Add($rbGr)
            $rbStudio = New-Ctl 'RadioButton' 150 52 100 22 'Studio'
            $grpNv.Controls.Add($rbStudio)
            $grpNv.Controls.Add((New-Ctl 'Label' 32 84 60 20 'Version:'))
            $cmbNv = New-Ctl 'ComboBox' 95 80 395 24
            $cmbNv.DropDownStyle = 'DropDownList'
            $grpNv.Controls.Add($cmbNv)
            $cbNvClean = New-Ctl 'CheckBox' 32 112 460 22 'Clean install (removes old driver settings and profiles)'
            $grpNv.Controls.Add($cbNvClean)
            $cbNvCustom = New-Ctl 'CheckBox' 32 138 480 22 'Use NVIDIA''s own installer (choose components yourself)'
            $grpNv.Controls.Add($cbNvCustom)
            $cbNvApp = New-Ctl 'CheckBox' 12 176 480 22 'Install NVIDIA App (settings, overlay, driver update alerts)'
            $grpNv.Controls.Add($cbNvApp)

            $fillNv = {
                $cmbNv.Items.Clear()
                $list = if ($rbStudio.Checked) { $NvLists.Studio } else { $NvLists.GameReady }
                if ($list.Count -eq 0) {
                    [void]$cmbNv.Items.Add("Couldn't load versions - NVIDIA's driver page will open instead")
                }
                else {
                    for ($i = 0; $i -lt $list.Count; $i++) {
                        $t = '{0}   -   {1}' -f $list[$i].Version, $list[$i].Date
                        if ($i -eq 0) { $t += '   (latest)' }
                        [void]$cmbNv.Items.Add($t)
                    }
                }
                $cmbNv.SelectedIndex = 0
            }
            $toggleNv = {
                foreach ($c in @($rbGr, $rbStudio, $cmbNv, $cbNvCustom)) { $c.Enabled = $cbNv.Checked }
                # NVIDIA's own installer has its own "clean installation" tick
                $cbNvClean.Enabled = $cbNv.Checked -and -not $cbNvCustom.Checked
            }
            $rbStudio.Add_CheckedChanged($fillNv)
            $cbNv.Add_CheckedChanged($toggleNv)
            $cbNvCustom.Add_CheckedChanged($toggleNv)
            & $fillNv
            & $toggleNv
            $y += 224
        }

        if ($Gpu.Amd) {
            $grpAmd = New-Ctl 'GroupBox' 12 $y 528 60 "AMD - $($Gpu.Amd.Name)"
            $tDrv.Controls.Add($grpAmd)
            $cbAmd = New-Ctl 'CheckBox' 12 24 480 22 'Install AMD Software: Adrenalin (auto-detects the right driver, latest)'
            $grpAmd.Controls.Add($cbAmd)
            $y += 70
        }

        if ($Gpu.Intel) {
            $grpIntel = New-Ctl 'GroupBox' 12 $y 528 60 "Intel - $($Gpu.Intel.Name)"
            $tDrv.Controls.Add($grpIntel)
            $cbIntel = New-Ctl 'CheckBox' 12 24 480 22 'Install Intel Driver && Support Assistant (finds the latest driver)'
            $grpIntel.Controls.Add($cbIntel)
            $y += 70
        }

        if (-not ($Gpu.Nvidia -or $Gpu.Amd -or $Gpu.Intel)) {
            $tDrv.Controls.Add((New-Ctl 'Label' 12 $y 528 40 'No NVIDIA, AMD or Intel graphics found, so there is nothing to install here.'))
        }

        # ---------------- Tweaks tab ----------------
        $tTw = New-Page 'Windows tweaks' 202 140

        $grpBloat = New-Ctl 'GroupBox' 12 10 528 260 'Remove bloatware (only what was found on this PC)'
        $tTw.Controls.Add($grpBloat)
        $lstBloat = $null
        if ($Bloat.Count -gt 0) {
            $lstBloat = New-Ctl 'CheckedListBox' 12 22 480 186
            $lstBloat.CheckOnClick = $true
            foreach ($b in $Bloat) {
                $t = $b.Name
                if ($b.Warn) { $t = "[!] $t" }
                [void]$lstBloat.Items.Add($t, $false)
            }
            $grpBloat.Controls.Add($lstBloat)
            $grpBloat.Controls.Add((New-Ctl 'Label' 12 212 480 42 '[!] = only remove if you do not use it. Removed apps are removed for all users and blocked from coming back for new accounts.'))
        }
        else {
            $grpBloat.Controls.Add((New-Ctl 'Label' 12 28 480 22 'No bloatware found on this PC.'))
        }

        $grpPow = New-Ctl 'GroupBox' 12 278 528 110 'Power plan'
        $tTw.Controls.Add($grpPow)
        $rbKeep = New-Ctl 'RadioButton' 12 24 200 22 'Keep current plan'
        $rbKeep.Checked = $true
        $grpPow.Controls.Add($rbKeep)
        $rbHigh = New-Ctl 'RadioButton' 12 50 200 22 'High Performance'
        $grpPow.Controls.Add($rbHigh)
        if ($IsLaptop) {
            $warn = New-Ctl 'Label' 230 24 265 74 'Laptop detected: High Performance drains the battery faster and runs warmer. Best used while plugged in.'
            $warn.ForeColor = $cWarn
            $warn.Tag = 'keep'
            $grpPow.Controls.Add($warn)
        }

        $grpUpd = New-Ctl 'GroupBox' 12 396 528 60 'Updates'
        $tTw.Controls.Add($grpUpd)
        $cbUpd = New-Ctl 'CheckBox' 12 24 480 22 'Update all installed apps (runs last)'
        $grpUpd.Controls.Add($cbUpd)

        # ---------------- Bottom bar ----------------
        $rule2 = New-Ctl 'Panel' 0 652 560 1
        $rule2.BackColor = $cLine
        $rule2.Tag = 'keep'
        $form.Controls.Add($rule2)
        $lblHint = New-Ctl 'Label' 16 666 280 26 'Nothing runs until you click Start.'
        $lblHint.TextAlign = 'MiddleLeft'
        $lblHint.Tag = 'keep'
        $lblHint.ForeColor = $cMuted
        $form.Controls.Add($lblHint)
        $btnCancel = New-Ctl 'Button' 330 662 96 34 'Cancel'
        $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
        $form.Controls.Add($btnCancel)
        $btnStart = New-Ctl 'Button' 434 662 110 34 'Start setup'
        $btnStart.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $form.Controls.Add($btnStart)
        $form.CancelButton = $btnCancel

        # ---------------- One button style everywhere; hover steps up, press steps down ----------------
        function Set-Theme {
            param($Parent)
            foreach ($c in $Parent.Controls) {
                if ($c.Tag -ne 'keep') {
                    switch ($c.GetType().Name) {
                        'CheckedListBox' { $c.BackColor = $cCard; $c.ForeColor = $cText; $c.BorderStyle = 'None' }
                        'ComboBox'       { $c.BackColor = $cCard; $c.ForeColor = $cText; $c.FlatStyle = 'Flat' }
                        'Button'         { $c.FlatStyle = 'Flat'; $c.BackColor = $cCard; $c.ForeColor = $cText; $c.Cursor = 'Hand'
                                           $c.FlatAppearance.BorderColor = $cLine
                                           $c.FlatAppearance.MouseOverBackColor = $cHover
                                           $c.FlatAppearance.MouseDownBackColor = $cLine }
                        'GroupBox'       { $c.ForeColor = $cMuted }
                        'Panel'          { $c.BackColor = $cBg }
                        default          { $c.ForeColor = $cText }
                    }
                }
                if ($c.Controls.Count -gt 0) { Set-Theme $c }
            }
        }
        Set-Theme $form

        # Tabs: plain text, no box; the underline marks the active one
        foreach ($b in $tabBtns.Values) {
            $b.BackColor = $cBg
            $b.FlatAppearance.BorderSize = 0
            $b.FlatAppearance.MouseOverBackColor = $cBg
            $b.FlatAppearance.MouseDownBackColor = $cBg
            $b.Font = $fBold
            $b.TextAlign = 'MiddleLeft'
            $b.Padding = New-Object System.Windows.Forms.Padding(0)
        }
        # The one filled button: Start setup
        $btnStart.BackColor = $cText
        $btnStart.ForeColor = [System.Drawing.Color]::White
        $btnStart.Font = $fBold
        $btnStart.FlatAppearance.BorderSize = 0
        $btnStart.FlatAppearance.MouseOverBackColor = $cAccHi
        $btnStart.FlatAppearance.MouseDownBackColor = $cText
        & $showPage 'Apps'
        $form.Add_Shown({ $grid.ClearSelection() })

        $result = $form.ShowDialog()
        if ($result -ne [System.Windows.Forms.DialogResult]::OK) { $form.Dispose(); return $null }

        # ---------------- Collect choices ----------------
        $sel = @{
            Apps = @(); Bloat = @(); NvDriver = $null; NvOpenPage = $false; NvClean = $false; NvCustom = $false; NvApp = $false
            Amd = $false; Intel = $false; PowerPlan = 'Keep'; UpdateAll = $false; Custom = @{}
        }
        $grid.EndEdit() | Out-Null
        for ($i = 0; $i -lt $grid.Rows.Count; $i++) {
            if ($grid.Rows[$i].Cells[0].Value -eq $true) {
                $sel.Apps += $Apps[$i]
                if ($grid.Rows[$i].Cells[3].Value -eq $true) { $sel.Custom[$Apps[$i].name] = $true }
            }
        }
        if ($lstBloat) { $sel.Bloat = @($lstBloat.CheckedIndices | ForEach-Object { $Bloat[[int]$_] }) }

        if ($cbNv -and $cbNv.Checked) {
            $list = if ($rbStudio.Checked) { $NvLists.Studio } else { $NvLists.GameReady }
            if ($list.Count -gt 0 -and $cmbNv.SelectedIndex -ge 0) { $sel.NvDriver = $list[$cmbNv.SelectedIndex] }
            else { $sel.NvOpenPage = $true }
            $sel.NvCustom = $cbNvCustom.Checked
            $sel.NvClean  = $cbNvClean.Checked -and -not $sel.NvCustom
        }
        if ($cbNvApp) { $sel.NvApp = $cbNvApp.Checked }
        if ($cbAmd)   { $sel.Amd   = $cbAmd.Checked }
        if ($cbIntel) { $sel.Intel = $cbIntel.Checked }
        if ($rbHigh.Checked) { $sel.PowerPlan = 'High' }
        $sel.UpdateAll = $cbUpd.Checked

        $form.Dispose()
        return $sel
    }

    # =========================================================================
    #  9. PICKER - TEXT MENU (fallback if the window can't open)
    # =========================================================================
    function Show-PickerConsole {
        param($Apps, $Gpu, $NvLists, $Bloat)

        function Read-YesNo([string]$Question) { (Read-Host "$Question (y/N)") -match '^(y|yes)$' }

        $sel = @{
            Apps = @(); Bloat = @(); NvDriver = $null; NvOpenPage = $false; NvClean = $false; NvCustom = $false; NvApp = $false
            Amd = $false; Intel = $false; PowerPlan = 'Keep'; UpdateAll = $false; Custom = @{}
        }

        Write-Host "`n--- APPS ---" -ForegroundColor Cyan
        for ($i = 0; $i -lt $Apps.Count; $i++) { Write-Host ('  {0,2}. {1}' -f ($i + 1), $Apps[$i].name) }
        $idx = ConvertTo-IndexList (Read-Host 'Apps to install (e.g. 1,3,5-7 / A = all / Enter = none)') $Apps.Count
        $sel.Apps = @($idx | ForEach-Object { $Apps[$_] })

        Write-Host "`n--- DRIVERS ---" -ForegroundColor Cyan
        if ($Gpu.Nvidia) {
            if (Read-YesNo "Install latest NVIDIA Game Ready driver for $($Gpu.Nvidia.Name)?") {
                if ($NvLists.GameReady.Count -gt 0) { $sel.NvDriver = $NvLists.GameReady[0] } else { $sel.NvOpenPage = $true }
                $sel.NvCustom = Read-YesNo 'Use NVIDIA''s own installer (choose components yourself)?'
                if (-not $sel.NvCustom) { $sel.NvClean = Read-YesNo 'Clean install?' }
            }
            $sel.NvApp = Read-YesNo 'Install NVIDIA App?'
        }
        if ($Gpu.Amd)   { $sel.Amd   = Read-YesNo "Install AMD Adrenalin for $($Gpu.Amd.Name)?" }
        if ($Gpu.Intel) { $sel.Intel = Read-YesNo "Install Intel Driver & Support Assistant for $($Gpu.Intel.Name)?" }

        Write-Host "`n--- BLOATWARE ---" -ForegroundColor Cyan
        if ($Bloat.Count -gt 0) {
            for ($i = 0; $i -lt $Bloat.Count; $i++) {
                $t = $Bloat[$i].Name
                if ($Bloat[$i].Warn) { $t = "[!] $t" }
                Write-Host ('  {0,2}. {1}' -f ($i + 1), $t)
            }
            $idx = ConvertTo-IndexList (Read-Host 'Bloatware to remove (e.g. 1,2 / Enter = none)') $Bloat.Count
            $sel.Bloat = @($idx | ForEach-Object { $Bloat[$_] })
        }
        else { Write-Host '  No bloatware found.' }

        Write-Host "`n--- POWER PLAN ---" -ForegroundColor Cyan
        switch (Read-Host '0 = keep current, 1 = High Performance') {
            '1' { $sel.PowerPlan = 'High' }
        }

        $sel.UpdateAll = Read-YesNo "`nUpdate all installed apps at the end?"
        if ($sel.Apps.Count -gt 0) {
            $idx = ConvertTo-IndexList (Read-Host 'Which of those should open their own setup screens? (numbers from the app list / Enter = none)') $Apps.Count
            foreach ($x in $idx) { $sel.Custom[$Apps[$x].name] = $true }
        }
        return $sel
    }

    # =========================================================================
    #  10. MAIN
    # =========================================================================
    # Black background instead of Windows PowerShell's default blue (Clear-Host repaints the window)
    try { $Host.UI.RawUI.BackgroundColor = 'Black'; $Host.UI.RawUI.ForegroundColor = 'Gray' } catch { }
    Clear-Host
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue

    # neofetch-style banner: logo on the left, this PC's info on the right.
    # Kept under 72 columns so it never wraps in a small window.
    $logo = @(
        '       .-~~~~~~~-.      '
        '     .`  .-~~~-.  `.    '
        '    /   /  .-.  \   \   '
        '   |   |  ( @ )  |   |  '
        '    \   \  `-`  /   /   '
        '     `.  `-~~~-`  .`    '
        '       `-.......-`      '
        '                        '
        '                        '
    )
    $cpu  = (Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1).Name
    $gpus = (Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }) -join ', '
    $ram  = (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).TotalPhysicalMemory
    $up   = if ($os) { (Get-Date) - $os.LastBootUpTime } else { $null }
    # the leading commas keep each label/value pair together (PowerShell would flatten them otherwise)
    $info = @(
        ,@('',       "OneShot v$($Config.Version)")
        ,@('',       '-----------------')
        ,@('User',   "$env:USERNAME @ $env:COMPUTERNAME")
        ,@('OS',     "$($os.Caption -replace '^Microsoft ', '') ($($os.BuildNumber))")
        ,@('CPU',    ([string]$cpu).Trim())
        ,@('GPU',    $gpus)
        ,@('RAM',    $(if ($ram) { '{0} GB' -f [math]::Round($ram / 1GB) } else { '' }))
        ,@('Uptime', $(if ($up) { '{0}h {1}m' -f [int][math]::Floor($up.TotalHours), $up.Minutes } else { '' }))
        ,@('',       'one command, fresh PC ready')
    )
    $title = @(
        ' _____   __  __  ____    ____    __  __  _____   ______'
        '/\  __`\/\ \/\ \/\  _`\ /\  _`\ /\ \/\ \/\  __`\/\__  _\'
        '\ \ \/\ \ \ `\\ \ \ \L\_\ \,\L\_\ \ \_\ \ \ \/\ \/_/\ \/'
        ' \ \ \ \ \ \ , ` \ \  _\L\/_\__ \\ \  _  \ \ \ \ \ \ \ \'
        '  \ \ \_\ \ \ \`\ \ \ \L\ \/\ \L\ \ \ \ \ \ \ \_\ \ \ \ \'
        '   \ \_____\ \_\ \_\ \____/\ `\____\ \_\ \_\ \_____\ \ \_\'
        '    \/_____/\/_/\/_/\/___/  \/_____/\/_/\/_/\/_____/  \/_/'
    )
    # Rainbow gradient across the big title: each colour paints one vertical band of letters.
    $rainbow = @('Red', 'DarkYellow', 'Yellow', 'Green', 'Cyan', 'Blue', 'Magenta')
    $titleW  = ($title | Measure-Object -Property Length -Maximum).Maximum
    $band    = [math]::Ceiling($titleW / $rainbow.Count)
    Write-Host ''
    foreach ($row in $title) {
        Write-Host '  ' -NoNewline
        for ($c = 0; $c -lt $rainbow.Count; $c++) {
            $start = $c * $band
            if ($start -ge $row.Length) { break }
            Write-Host $row.Substring($start, [math]::Min($band, $row.Length - $start)) -NoNewline -ForegroundColor $rainbow[$c]
        }
        Write-Host ''
    }
    Write-Host ''
    for ($i = 0; $i -lt $logo.Count; $i++) {
        Write-Host ('  ' + $logo[$i]) -NoNewline -ForegroundColor Cyan
        $label, $value = $info[$i]
        if ($label) {
            Write-Host ('{0,-7}' -f $label) -NoNewline -ForegroundColor Yellow
            Write-Host ': ' -NoNewline -ForegroundColor DarkGray
            if ($value.Length -gt 37) { $value = $value.Substring(0, 34) + '...' }
            Write-Host $value
        }
        elseif ($i -eq 0) { Write-Host $value -ForegroundColor White }
        else              { Write-Host $value -ForegroundColor DarkGray }
    }
    Write-Host ''
    Write-Log "OneShot $($Config.Version) on $($os.Caption) (build $($os.BuildNumber)) as $env:USERNAME"
    Write-Log "Log file: $LogFile"

    # --- winget ---
    $State.Winget = Initialize-Winget
    if (-not $State.Winget) {
        Write-Log 'winget is not available. Install or update "App Installer" from the Microsoft Store, then run OneShot again.' FAIL
        Start-Process 'ms-windows-store://pdp/?ProductId=9NBLGGH4NNS1'
        return
    }
    Write-Log "Using winget: $($State.Winget)"

    # --- app list ---
    try {
        $localJson = $null
        if ($SelfPath) { $localJson = Join-Path (Split-Path $SelfPath -Parent) 'apps.json' }
        if ($localJson -and (Test-Path $localJson)) {
            $raw = Get-Content $localJson -Raw
            Write-Log "App list: $localJson"
        }
        else {
            $raw = Get-WebText $Config.AppsUrl
            Write-Log "App list: $($Config.AppsUrl)"
        }
        $Apps = @(($raw | ConvertFrom-Json).apps |
                  Where-Object { $_.name -and ($_.id -or ($_.PSObject.Properties['github'] -and $_.asset)) } |
                  Sort-Object name)
    }
    catch {
        Write-Log "Could not load the app list: $($_.Exception.Message)" FAIL
        return
    }

    # --- scan the PC ---
    Write-Log 'Scanning this PC - this can take up to a minute the first time' STEP
    $exportFile = Join-Path $WorkDir "export-$PID.json"
    $exportJob  = Start-Job -ScriptBlock {
        param($W, $Out)
        & $W export -o $Out --accept-source-agreements --disable-interactivity *> $null
    } -ArgumentList $State.Winget, $exportFile
    Write-Log '  checking graphics card'
    $Gpu          = Get-GpuInfo
    $IsLaptop     = @(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue).Count -gt 0
    Write-Log '  looking for bloatware'
    $Bloat        = @(Find-Bloat)
    $NvLists      = @{ GameReady = @(); Studio = @() }
    if ($Gpu.Nvidia) {
        Write-Log 'Getting NVIDIA driver versions' STEP
        $pfid = Get-NvidiaPfid -GpuName $Gpu.Nvidia.Name -IsLaptop $IsLaptop
        if ($pfid) {
            $NvLists.GameReady = @(Get-NvidiaDriverList -Pfid $pfid -Studio $false)
            $NvLists.Studio    = @(Get-NvidiaDriverList -Pfid $pfid -Studio $true)
        }
    }
    Write-Log '  checking which apps are already installed'
    Wait-Job $exportJob -Timeout 180 | Out-Null
    Remove-Job $exportJob -Force -ErrorAction SilentlyContinue
    $InstalledIds       = Get-InstalledWingetIds -Tmp $exportFile
    $State.InstalledIds = $InstalledIds
    Write-Log ("Found: {0} apps in list, {1} bloatware item(s), GPU(s): {2}" -f $Apps.Count, $Bloat.Count, (($Gpu.All | ForEach-Object { $_.Name }) -join ', '))

    # --- picker ---
    $Sel = $null
    $guiOk = $true
    try {
        Write-Log 'Opening the OneShot window...' STEP
        $Sel = Show-PickerWindow -Apps $Apps -InstalledIds $InstalledIds -Gpu $Gpu -NvLists $NvLists -Bloat $Bloat -IsLaptop $IsLaptop
        if (-not $Sel) { Write-Log 'Cancelled - nothing was changed.' WARN; return }
    }
    catch {
        $guiOk = $false
        $State.Gui = $false
        Write-Log "Window could not open ($($_.Exception.Message)) - using text menu" WARN
        $Sel = Show-PickerConsole -Apps $Apps -Gpu $Gpu -NvLists $NvLists -Bloat $Bloat
    }

    $anything = $Sel.Apps.Count + $Sel.Bloat.Count
    if ($Sel.NvDriver -or $Sel.NvOpenPage -or $Sel.NvApp -or $Sel.Amd -or $Sel.Intel -or $Sel.UpdateAll -or $Sel.PowerPlan -ne 'Keep') { $anything++ }
    if ($anything -eq 0) { Write-Log 'Nothing selected - nothing was changed.' WARN; return }

    # --- run, in a fixed order ---
    # 1) bloatware
    if ($Sel.Bloat.Count -gt 0) {
        Write-Host "`n=== Removing bloatware ===" -ForegroundColor Cyan
        foreach ($b in $Sel.Bloat) { Remove-BloatItem $b }
        Block-SponsoredApps
    }

    # 2) power plan
    if ($Sel.PowerPlan -ne 'Keep') {
        Write-Host "`n=== Power plan ===" -ForegroundColor Cyan
        Set-PowerPlan $Sel.PowerPlan
    }

    # 3) apps - Microsoft Store apps always go last
    $isStore = { param($x) $x.PSObject.Properties['source'] -and $x.source -eq 'msstore' }
    $Sel.Apps = @(@($Sel.Apps | Where-Object { -not (& $isStore $_) }) + @($Sel.Apps | Where-Object { & $isStore $_ }))
    if ($Sel.Apps.Count -gt 0) {
        Write-Host "`n=== Installing $($Sel.Apps.Count) app(s) ===" -ForegroundColor Cyan
        $appNo = 0
        foreach ($a in $Sel.Apps) {
            $appNo++
            if ($State.Quit) { Write-Log 'Stopped by you - nothing else will be installed.' WARN; break }
            if ($State.StoreSkip -and (& $isStore $a)) { Add-Result 'Apps' $a.name 'SKIP' 'Microsoft Store apps skipped (not signed in)'; continue }
            $filled = [int][math]::Floor(20 * ($appNo - 1) / $Sel.Apps.Count)
            Write-Host ("`n  [{0,2}/{1}] " -f $appNo, $Sel.Apps.Count) -NoNewline -ForegroundColor Magenta
            Write-Host ('#' * $filled) -NoNewline -ForegroundColor Green
            Write-Host ('-' * (20 - $filled)) -NoNewline -ForegroundColor DarkGray
            Write-Host "  $($a.name)" -ForegroundColor White
            $timer = [Diagnostics.Stopwatch]::StartNew()
            $State.Interactive = [bool]$Sel.Custom[$a.name]
            $scope = $null
            if ($a.PSObject.Properties['scope']) { $scope = [string]$a.scope }
            $asUser = $false
            if ($a.PSObject.Properties['runAsUser']) { $asUser = [bool]$a.runAsUser }
            if ($a.PSObject.Properties['github']) {
                $instArgs = $null
                if ($a.PSObject.Properties['args']) { $instArgs = [string]$a.args }
                Install-GithubApp -Name $a.name -Repo $a.github -Asset $a.asset -InstallerArgs $instArgs
            }
            else {
                $source = 'winget'
                if ($a.PSObject.Properties['source']) { $source = [string]$a.source }
                Install-WingetApp -Name $a.name -Id $a.id -Scope $scope -RunAsUser $asUser -Source $source
            }
            Write-Log ("  took {0:N0}s" -f $timer.Elapsed.TotalSeconds)
        }
    }

    # 4) graphics drivers
    if (-not $State.Quit -and ($Sel.NvDriver -or $Sel.NvOpenPage -or $Sel.NvApp -or $Sel.Amd -or $Sel.Intel)) {
        Write-Host "`n=== Graphics drivers ===" -ForegroundColor Cyan
        if ($Sel.NvDriver) { Install-NvidiaDriver -Driver $Sel.NvDriver -Clean $Sel.NvClean -Custom $Sel.NvCustom }
        elseif ($Sel.NvOpenPage) {
            Add-Result 'Drivers' 'NVIDIA driver' 'FAIL' "version list unavailable - opened NVIDIA's driver page"
            Start-Process 'https://www.nvidia.com/en-us/drivers/'
        }
        if ($Sel.NvApp) { Install-NvidiaApp }
        if ($Sel.Amd)   { Install-AmdSoftware }
        if ($Sel.Intel) { Install-IntelDsa }
    }

    # 5) update everything (last)
    if ($Sel.UpdateAll -and -not $State.Quit) {
        Write-Host "`n=== Updating all apps ===" -ForegroundColor Cyan
        Write-Log 'Running winget upgrade --all' STEP
        & $State.Winget upgrade --all --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
        if ($LASTEXITCODE -eq 0) { Add-Result 'Updates' 'Update all apps' 'OK' }
        else { Add-Result 'Updates' 'Update all apps' 'FAIL' ('some updates failed (exit code 0x{0:X8})' -f $LASTEXITCODE) }
    }

    # --- summary ---
    $ok   = @($Results | Where-Object Status -eq 'OK').Count
    $skip = @($Results | Where-Object Status -eq 'SKIP').Count
    $fail = @($Results | Where-Object Status -eq 'FAIL').Count

    Write-Host "`n=== Summary ===" -ForegroundColor Cyan
    $table = $Results | Format-Table Section, Name, Status, Detail -AutoSize | Out-String -Width 200
    Write-Host $table
    Add-Content -Path $LogFile -Value $table -ErrorAction SilentlyContinue
    Write-Log "Done: $ok OK, $skip skipped, $fail failed. Log: $LogFile"
    Remove-Item $WorkDir -Recurse -Force -ErrorAction SilentlyContinue

    # --- restart prompt ---
    $msg = "OneShot is done.`n`n$ok done, $skip skipped, $fail failed.`n"
    if ($State.Reboot) { $msg += "`nA restart is needed to finish some installs.`n" }
    $msg += "`nRestart the PC now?"

    $restart = $false
    if ($guiOk) {
        try {
            $answer = [System.Windows.Forms.MessageBox]::Show($msg, 'OneShot', 'YesNo', 'Question')
            $restart = ($answer -eq 'Yes')
        }
        catch { $guiOk = $false }
    }
    if (-not $guiOk) {
        Write-Host $msg -ForegroundColor Yellow
        $restart = (Read-Host 'Restart now? (y/N)') -match '^(y|yes)$'
    }

    if ($restart) {
        Write-Log 'Restarting in 10 seconds... (run "shutdown /a" to cancel)' WARN
        & shutdown.exe /r /t 10 /c 'OneShot finished - restarting'
    }
    else {
        Write-Log 'OK - remember to restart later if something needs it.'
    }

} $PSCommandPath