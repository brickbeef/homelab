# Windows laptop bootstrap for the homelab (Windows PowerShell 5.1 compatible).
#
# Installs or verifies, in order: WSL2 + Ubuntu, Tailscale for Windows, Ollama for Windows
# (native, uses the NVIDIA GPU), windows_exporter and nvidia_gpu_exporter as Windows services,
# and firewall rules that only let localhost, WSL and the tailnet reach the exporter ports.
# The Docker and observability parts run inside WSL2 Ubuntu: see docs/windows-host.md.
#
# Idempotent: re-running skips what is already installed. Nothing secret is written here.
#
# By default it sets networkingMode=mirrored in %USERPROFILE%\.wslconfig (Windows 11 22H2 or newer),
# so WSL and Windows share localhost. Pass -NatNetworking to leave WSL networking alone.
# It also caps WSL memory at 2 GB (memory=2GB under [wsl2]) and sets autoMemoryReclaim=gradual under
# [experimental], so WSL gives cached memory back to Windows when idle. Existing values are left alone.
#
# Guided mode (-Guided) explains each phase in plain English and asks before running it. The full
# walkthrough, including the steps inside WSL2 Ubuntu, is windows\GUIDED-SETUP.txt.

[CmdletBinding()]
param(
    # Kept for compatibility: mirrored networking is now the default.
    [switch]$MirroredNetworking,
    # Do not change %USERPROFILE%\.wslconfig (keep WSL NAT networking).
    [switch]$NatNetworking,
    # Skip the Tailscale, Ollama, windows_exporter or GPU exporter steps.
    [switch]$SkipWsl,
    [switch]$SkipTailscale,
    [switch]$SkipOllama,
    [switch]$SkipExporters,
    # Do not touch the Windows firewall.
    [switch]$SkipFirewall,
    # Guided mode: explain each phase and ask before running it ([Enter] run, [S] skip, [Q] quit).
    # setup.cmd option 2 passes this. Without it, setup runs unattended as before.
    [switch]$Guided
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# Pinned downloads. Checksums come from the projects' published checksum files.
$WindowsExporterVersion = '0.32.2'
$WindowsExporterSha256 = '03978be4ba62fcc3577e8c30e7dedc6f97fdae0dc2d65cd09aba5b1db8b26719'
$GpuExporterVersion = '2.2.0'
$GpuExporterSha256 = '1c335dea1468b0bd67e5d0bdd19fe255c4d8268d2770e301d2592578bf7d489b'

$WindowsExporterPort = 9182
$GpuExporterPort = 9835
$OllamaPort = 11434

$script:SetupLog = Join-Path $env:LOCALAPPDATA 'homelab\setup.log'
$logDir = Split-Path -Parent $script:SetupLog
if (-not (Test-Path -LiteralPath $logDir)) {
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
}
try { Start-Transcript -Path $script:SetupLog -Append | Out-Null } catch {
    Write-Host "Could not write the setup log: $script:SetupLog"
}

function Write-SetupFailure {
    param($ErrorRecord)
    $line = 0
    if ($null -ne $ErrorRecord.InvocationInfo -and $ErrorRecord.InvocationInfo.ScriptLineNumber) {
        $line = $ErrorRecord.InvocationInfo.ScriptLineNumber
    }
    Write-Host ''
    Write-Host "Setup failed at line $line."
    if ($null -ne $ErrorRecord.InvocationInfo -and $ErrorRecord.InvocationInfo.PositionMessage) {
        Write-Host $ErrorRecord.InvocationInfo.PositionMessage
    }
    Write-Host $ErrorRecord.Exception.ToString()
    if ($ErrorRecord.ScriptStackTrace) { Write-Host $ErrorRecord.ScriptStackTrace }
    Write-Host "Log: $script:SetupLog"
}

# Windows PowerShell 5.1 strict mode throws on $obj.PSObject.Properties.Name when the member
# collection is empty. The indexer is null-safe.
function Get-SetupPropertyValue {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $member = $Object.PSObject.Properties[$Name]
    if ($null -eq $member) { return $null }
    return $member.Value
}

# Set by Confirm-GuidedStep when the user chooses [Q] in guided mode.
$script:GuidedQuit = $false

function Read-GuidedAnswer {
    # Split out so tests can replace it. Returns $null when there is no console input.
    try {
        return Read-Host '  [Enter] Run step  |  [S] Skip  |  [Q] Quit'
    } catch {
        return $null
    }
}

function Confirm-GuidedStep {
    # Returns $true to run the step, $false to skip it. Without -Guided it returns $true silently.
    # [Q] sets $script:GuidedQuit and returns $false; the caller then stops before the next phase.
    param(
        [Parameter(Mandatory = $true)][string]$Title,
        [string[]]$Summary = @()
    )
    if (-not $Guided) { return $true }
    if ($script:GuidedQuit) { return $false }
    Write-Host ''
    Write-Host ('-' * 72)
    Write-Host "  $Title"
    Write-Host ('-' * 72)
    foreach ($line in $Summary) { Write-Host "  $line" }
    Write-Host ''
    while ($true) {
        $answer = Read-GuidedAnswer
        if ($null -eq $answer) {
            Write-Host '  No input available; stopping guided setup.'
            $script:GuidedQuit = $true
            return $false
        }
        switch ($answer.Trim().ToUpperInvariant()) {
            '' { return $true }
            'S' { Write-Host "  Skipped: $Title"; return $false }
            'Q' {
                Write-Host '  Quit. Later steps were not run.'
                $script:GuidedQuit = $true
                return $false
            }
            default { Write-Host '  Please press Enter, or type S or Q.' }
        }
    }
}

function Write-Step {
    param([string]$Message)
    Write-Host ''
    Write-Host "== $Message"
}

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-CommandExists {
    param([string]$Name)
    return $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
}

function Invoke-Winget {
    param(
        [string]$Id,
        # Tailscale installs for all users (machine). Ollama's installer is per user, so it is installed
        # without --scope; forcing machine scope makes winget fail with "No applicable installer".
        [ValidateSet('machine', 'user', 'default')]
        [string]$Scope = 'machine'
    )
    $wingetArgs = @('install', '--id', $Id, '--exact', '--silent', '--accept-package-agreements', '--accept-source-agreements')
    if ($Scope -ne 'default') {
        $wingetArgs += @('--scope', $Scope)
    }
    Write-Host "winget install $Id"
    & winget.exe @wingetArgs
    $code = $LASTEXITCODE
    # 0 = installed. -1978335189 (0x8A15002B) = already installed and no upgrade available.
    if ($code -ne 0 -and $code -ne -1978335189) {
        Write-Host "winget returned exit code $code for $Id. Continuing; the check after this will tell if it worked."
    }
}

function Get-Download {
    param([string]$Url, [string]$OutFile, [string]$Sha256)
    if (Test-Path -LiteralPath $OutFile) {
        $have = (Get-FileHash -LiteralPath $OutFile -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($have -eq $Sha256) {
            Write-Host "Already downloaded and verified: $(Split-Path -Leaf $OutFile)"
            return
        }
        Remove-Item -LiteralPath $OutFile -Force
    }
    Write-Host "Downloading $Url"
    Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing
    $got = (Get-FileHash -LiteralPath $OutFile -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($got -ne $Sha256) {
        Remove-Item -LiteralPath $OutFile -Force
        throw "Checksum mismatch for $(Split-Path -Leaf $OutFile). Expected $Sha256, got $got."
    }
}

function Get-ServiceOrNull {
    param([string]$Name)
    return Get-Service -Name $Name -ErrorAction SilentlyContinue
}

function Get-TailscaleSubnet {
    # Tailscale's IPv4 range, written the way Windows Firewall wants it.
    return '100.64.0.0/255.192.0.0'
}

function Get-WslSubnets {
    $ranges = New-Object System.Collections.Generic.List[string]
    $adapters = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.InterfaceAlias -like '*WSL*' })
    foreach ($a in $adapters) {
        $prefix = [int]$a.PrefixLength
        $bytes = ([Net.IPAddress]$a.IPAddress).GetAddressBytes()
        $maskBytes = New-Object byte[] 4
        for ($i = 0; $i -lt 4; $i++) {
            $bits = [Math]::Min(8, [Math]::Max(0, $prefix - ($i * 8)))
            $maskBytes[$i] = [byte](256 - [Math]::Pow(2, 8 - $bits))
            if ($bits -eq 0) { $maskBytes[$i] = 0 }
        }
        $netBytes = New-Object byte[] 4
        for ($i = 0; $i -lt 4; $i++) { $netBytes[$i] = $bytes[$i] -band $maskBytes[$i] }
        $cidr = ('{0}/{1}' -f ([Net.IPAddress]::new($netBytes)).ToString(), ([Net.IPAddress]::new($maskBytes)).ToString())
        if (-not $ranges.Contains($cidr)) { $ranges.Add($cidr) }
    }
    return $ranges.ToArray()
}

function Backup-WslConfigOnce {
    param([string]$Path)
    # Keep the first backup only, so a second change in the same run does not overwrite the original.
    $backup = "$Path.homelab-backup"
    if ((Test-Path -LiteralPath $Path) -and -not (Test-Path -LiteralPath $backup)) {
        Copy-Item -LiteralPath $Path -Destination $backup -Force
        Write-Host "Backed up .wslconfig to $backup"
    } elseif (Test-Path -LiteralPath $backup) {
        Write-Host "Backup $backup already exists; keeping it."
    }
}

function Add-WslConfigSetting {
    # Adds "Key=Value" under [Section] unless Key is already set anywhere in the file (then the existing value stays).
    param([string]$Text, [string]$Section, [string]$Key, [string]$Value)
    $keyMatch = [regex]::Match($Text, "(?im)^\s*$([regex]::Escape($Key))\s*=\s*(\S*)")
    if ($keyMatch.Success) {
        Write-Host "$Key=$($keyMatch.Groups[1].Value) is already set in .wslconfig. Leaving it unchanged."
        return $Text
    }
    $line = "$Key=$Value"
    if ($Text -match "(?im)^\s*\[$([regex]::Escape($Section))\]") {
        $Text = [regex]::Replace($Text, "(?im)^(\s*\[$([regex]::Escape($Section))\]\s*)$", "`$1`r`n$line", 1)
    } else {
        $Text = $Text.TrimEnd() + "`r`n`r`n[$Section]`r`n$line`r`n"
    }
    Write-Host "Set $line under [$Section] in .wslconfig. Run `"wsl --shutdown`" to apply it."
    return $Text
}

function Set-HomelabFirewallRule {
    param([string]$Name, [int]$Port, [string[]]$RemoteAddresses)
    $existing = Get-NetFirewallRule -DisplayName $Name -ErrorAction SilentlyContinue
    if ($null -ne $existing) {
        # Refresh the allowed sources in case the WSL subnet changed after a reboot.
        Set-NetFirewallRule -DisplayName $Name -RemoteAddress $RemoteAddresses | Out-Null
        Write-Host "Firewall rule already present, sources refreshed: $Name"
        return
    }
    New-NetFirewallRule -DisplayName $Name -Direction Inbound -Action Allow -Protocol TCP `
        -LocalPort $Port -RemoteAddress $RemoteAddresses -Profile Any | Out-Null
    Write-Host "Firewall rule added: $Name (TCP $Port from $($RemoteAddresses -join ', '))"
}

try {
    if (-not (Test-IsAdmin)) {
        Write-Host 'This setup needs Administrator. Right-click setup.cmd and choose "Run as administrator".'
        exit 1
    }

    $downloadDir = Join-Path $env:LOCALAPPDATA 'homelab\downloads'
    if (-not (Test-Path -LiteralPath $downloadDir)) {
        New-Item -ItemType Directory -Force -Path $downloadDir | Out-Null
    }
    $rebootNeeded = $false

    # ---------------------------------------------------------------- winget
    Write-Step 'Checking winget'
    $hasWinget = Test-CommandExists 'winget.exe'
    if ($hasWinget) {
        Write-Host 'winget is available.'
    } else {
        Write-Host 'winget was not found. Tailscale and Ollama will be skipped; install "App Installer" from the Microsoft Store, then run setup again.'
        Write-Host 'WSL and the exporters are installed without winget.'
    }

    if (Confirm-GuidedStep -Title 'Phase 1 of 6: WSL2 Ubuntu and .wslconfig' -Summary @(
        'WSL2 runs Ubuntu Linux inside Windows. The monitoring stack (Docker,',
        'Prometheus, Grafana, Loki) runs there, because those tools are built for Linux.',
        'This step installs WSL2 and Ubuntu if needed, then sets three .wslconfig options:',
        '  networkingMode=mirrored   WSL shares localhost with Windows (Windows 11 22H2+)',
        '  memory=2GB                WSL uses at most 2 GB of RAM, leaving room for games',
        '  autoMemoryReclaim=gradual WSL gives cached memory back to Windows when idle',
        'Changes to .wslconfig apply after "wsl --shutdown".'
    )) {
        # ---------------------------------------------------------------- WSL2
        if (-not $SkipWsl) {
            Write-Step 'WSL2 and Ubuntu'
            $distros = @()
            if (Test-CommandExists 'wsl.exe') {
                $raw = & wsl.exe --list --quiet 2>$null
                # wsl.exe prints UTF-16; strip the NUL characters so the names compare cleanly.
                $distros = @($raw | ForEach-Object { ($_ -replace "`0", '').Trim() } | Where-Object { $_ -ne '' })
            }
            $hasUbuntu = @($distros | Where-Object { $_ -like 'Ubuntu*' }).Count -gt 0
            if ($hasUbuntu) {
                Write-Host "Ubuntu is installed in WSL: $($distros -join ', ')"
            } else {
                Write-Host 'Installing WSL2 with Ubuntu. This can take a few minutes.'
                & wsl.exe --install -d Ubuntu --no-launch
                if ($LASTEXITCODE -ne 0) {
                    Write-Host "wsl --install returned $LASTEXITCODE. If Windows asks for a restart, restart and run setup again."
                }
                $rebootNeeded = $true
                Write-Host 'After a restart, open Ubuntu from the Start menu once to create your Linux user.'
            }

            if ($MirroredNetworking) {
                Write-Verbose '-MirroredNetworking is the default now; nothing extra to do.'
            }
            if ($NatNetworking) {
                Write-Host 'Skipping mirrored networking (-NatNetworking). WSL keeps its current networking mode.'
            } else {
                # Windows 11 is version 10.0.22000 or newer; mirrored networking needs 22H2 (build 22621) or newer.
                $build = [Environment]::OSVersion.Version.Build
                if ($build -lt 22621) {
                    Write-Host "Windows build $build is older than Windows 11 22H2 (22621). Leaving WSL networking as it is (NAT)."
                } else {
                    $wslConfig = Join-Path $env:USERPROFILE '.wslconfig'
                    $text = ''
                    if (Test-Path -LiteralPath $wslConfig) { $text = [string](Get-Content -LiteralPath $wslConfig -Raw) }
                    $modeMatch = [regex]::Match($text, '(?im)^\s*networkingMode\s*=\s*(\S+)')
                    if ($modeMatch.Success -and $modeMatch.Groups[1].Value -eq 'mirrored') {
                        Write-Host 'Mirrored networking is already set in .wslconfig.'
                    } elseif ($modeMatch.Success) {
                        Write-Host "networkingMode=$($modeMatch.Groups[1].Value) is already set in .wslconfig. Leaving it unchanged."
                    } else {
                        Backup-WslConfigOnce -Path $wslConfig
                        if ($text -match '(?im)^\s*\[wsl2\]') {
                            $text = [regex]::Replace($text, '(?im)^(\s*\[wsl2\]\s*)$', "`$1`r`nnetworkingMode=mirrored", 1)
                        } else {
                            $text = $text.TrimEnd() + "`r`n`r`n[wsl2]`r`nnetworkingMode=mirrored`r`n"
                        }
                        Set-Content -LiteralPath $wslConfig -Value $text -Encoding ASCII
                        Write-Host 'Set networkingMode=mirrored in .wslconfig. Run "wsl --shutdown" to apply it.'
                    }
                }
            }

            # Gaming laptop: keep WSL from taking memory that games and Windows want.
            Write-Step 'WSL memory limit (gaming laptop)'
            $wslConfig = Join-Path $env:USERPROFILE '.wslconfig'
            $before = ''
            if (Test-Path -LiteralPath $wslConfig) { $before = [string](Get-Content -LiteralPath $wslConfig -Raw) }
            $after = Add-WslConfigSetting -Text $before -Section 'wsl2' -Key 'memory' -Value '2GB'
            $after = Add-WslConfigSetting -Text $after -Section 'experimental' -Key 'autoMemoryReclaim' -Value 'gradual'
            if ($after -ne $before) {
                Backup-WslConfigOnce -Path $wslConfig
                Set-Content -LiteralPath $wslConfig -Value $after -Encoding ASCII
            }
        }
    }

    if (Confirm-GuidedStep -Title 'Phase 2 of 6: Tailscale (private network)' -Summary @(
        'Tailscale connects your own devices in a private, WireGuard-encrypted network.',
        'You can open Grafana or join game servers from your phone or another PC',
        'without exposing anything to the public internet.',
        'This step installs Tailscale if needed. You sign in yourself from the tray icon.'
    )) {
        # ---------------------------------------------------------------- Tailscale
        if (-not $SkipTailscale) {
            Write-Step 'Tailscale for Windows'
            if (Test-CommandExists 'tailscale.exe') {
                Write-Host 'Tailscale is installed.'
            } elseif ($hasWinget) {
                Invoke-Winget 'Tailscale.Tailscale'
            } else {
                Write-Host 'Skipped: winget is missing. Get Tailscale from https://tailscale.com/download/windows'
            }
            if (Test-CommandExists 'tailscale.exe') {
                $state = ''
                try {
                    $json = & tailscale.exe status --json 2>$null | Out-String
                    $parsed = $json | ConvertFrom-Json
                    $state = [string](Get-SetupPropertyValue $parsed 'BackendState')
                } catch { $state = '' }
                if ($state -eq 'Running') {
                    Write-Host 'Tailscale is connected.'
                } else {
                    Write-Host 'Tailscale is not logged in yet. Open the Tailscale tray icon and sign in (setup does not handle your login).'
                }
            }
        }
    }

    if (Confirm-GuidedStep -Title 'Phase 3 of 6: Ollama on Windows (local AI model)' -Summary @(
        'Ollama runs AI models locally. It runs natively on Windows so it can use the',
        'RTX 4060 directly through the NVIDIA driver.',
        'This step installs Ollama if needed and sets OLLAMA_HOST=0.0.0.0:11434 so WSL',
        'can reach it. Afterwards: ollama pull qwen2.5:7b, then build homelab-assistant',
        'from ollama\Modelfile.homelab-assistant (see docs\ollama-model.md).'
    )) {
        # ---------------------------------------------------------------- Ollama
        if (-not $SkipOllama) {
            Write-Step 'Ollama for Windows (native, uses the NVIDIA GPU)'
            $ollamaExe = Join-Path $env:LOCALAPPDATA 'Programs\Ollama\ollama.exe'
            if ((Test-CommandExists 'ollama.exe') -or (Test-Path -LiteralPath $ollamaExe)) {
                Write-Host 'Ollama is installed.'
            } elseif ($hasWinget) {
                Invoke-Winget 'Ollama.Ollama' -Scope default
            } else {
                Write-Host 'Skipped: winget is missing. Get Ollama from https://ollama.com/download/windows'
            }
            # Let WSL reach Ollama when WSL networking is NAT. The firewall rule below limits who can connect.
            $currentHost = [Environment]::GetEnvironmentVariable('OLLAMA_HOST', 'User')
            if ($currentHost -ne "0.0.0.0:$OllamaPort") {
                [Environment]::SetEnvironmentVariable('OLLAMA_HOST', "0.0.0.0:$OllamaPort", 'User')
                Write-Host "Set OLLAMA_HOST=0.0.0.0:$OllamaPort for your user. Quit Ollama from the tray and start it again."
            } else {
                Write-Host 'OLLAMA_HOST is already set.'
            }
            if (Test-CommandExists 'nvidia-smi.exe') {
                Write-Host 'NVIDIA driver found (nvidia-smi).'
            } else {
                Write-Host 'nvidia-smi was not found. Ollama will run on the CPU until the NVIDIA driver is installed.'
            }
        }
    }

    if (Confirm-GuidedStep -Title 'Phase 4 of 6: windows_exporter (Windows metrics)' -Summary @(
        'An exporter publishes numbers about the machine in a format Prometheus reads.',
        'windows_exporter runs as a Windows service on port 9182 and reports CPU, memory,',
        'disks, network, services and processes (including the game servers).',
        'As a service, it starts again by itself after every reboot.',
        'The download is checked against its published SHA256 checksum.'
    )) {
        # ---------------------------------------------------------------- exporters
        if (-not $SkipExporters) {
            Write-Step 'windows_exporter (Prometheus metrics for Windows)'
            if ($null -ne (Get-ServiceOrNull 'windows_exporter')) {
                Write-Host 'windows_exporter service already exists.'
            } else {
                $msi = Join-Path $downloadDir "windows_exporter-$WindowsExporterVersion-amd64.msi"
                $url = "https://github.com/prometheus-community/windows_exporter/releases/download/v$WindowsExporterVersion/windows_exporter-$WindowsExporterVersion-amd64.msi"
                Get-Download -Url $url -OutFile $msi -Sha256 $WindowsExporterSha256
                $collectors = 'cpu,memory,logical_disk,net,os,system,service,process'
                $p = Start-Process -FilePath 'msiexec.exe' -Wait -PassThru -ArgumentList @(
                    '/i', "`"$msi`"", '/qn', '/norestart',
                    "ENABLED_COLLECTORS=$collectors", "LISTEN_PORT=$WindowsExporterPort")
                if ($p.ExitCode -ne 0) { throw "windows_exporter installer failed with exit code $($p.ExitCode)." }
                Write-Host 'windows_exporter installed.'
            }
    }
    }

    if (Confirm-GuidedStep -Title 'Phase 5 of 6: nvidia_gpu_exporter (GPU metrics)' -Summary @(
        'nvidia_gpu_exporter runs as a Windows service on port 9835 and reports GPU',
        'usage, VRAM, temperature and power for the RTX 4060, read from the NVIDIA driver.',
        'The download is checked against its published SHA256 checksum.'
    )) {
        if (-not $SkipExporters) {
            Write-Step 'nvidia_gpu_exporter (GPU utilization, VRAM, temperature)'
            if ($null -ne (Get-ServiceOrNull 'nvidia_gpu_exporter')) {
                Write-Host 'nvidia_gpu_exporter service already exists.'
            } else {
                $zip = Join-Path $downloadDir "nvidia_gpu_exporter_$GpuExporterVersion`_windows_x86_64.zip"
                $url = "https://github.com/utkuozdemir/nvidia_gpu_exporter/releases/download/v$GpuExporterVersion/nvidia_gpu_exporter_$GpuExporterVersion`_windows_x86_64.zip"
                Get-Download -Url $url -OutFile $zip -Sha256 $GpuExporterSha256
                $dest = Join-Path $env:ProgramFiles 'nvidia_gpu_exporter'
                Expand-Archive -LiteralPath $zip -DestinationPath $dest -Force
                $exe = Get-ChildItem -LiteralPath $dest -Filter 'nvidia_gpu_exporter.exe' -Recurse | Select-Object -First 1
                if ($null -eq $exe) { throw 'nvidia_gpu_exporter.exe was not found in the downloaded archive.' }
                & $exe.FullName install
                Start-Service -Name 'nvidia_gpu_exporter'
                Write-Host 'nvidia_gpu_exporter installed and started.'
            }
        }
    }

    if (Confirm-GuidedStep -Title 'Phase 6 of 6: Windows Firewall rules' -Summary @(
        'Adds three inbound rules named "homelab ..." for TCP 9182 (windows_exporter),',
        '9835 (GPU exporter) and 11434 (Ollama).',
        'They allow only localhost (127.0.0.1), the WSL subnet and the Tailscale range',
        '(100.64.0.0/10), so other machines on a public or shared network cannot connect.',
        'Game server ports are handled by the Tinkering setup.cmd scripts.'
    )) {
        # ---------------------------------------------------------------- firewall
        if (-not $SkipFirewall) {
            Write-Step 'Firewall (only localhost, WSL and the tailnet)'
            $sources = New-Object System.Collections.Generic.List[string]
            $sources.Add('127.0.0.1')
            foreach ($s in (Get-WslSubnets)) { $sources.Add($s) }
            $sources.Add((Get-TailscaleSubnet))
            $src = $sources.ToArray()
            Set-HomelabFirewallRule -Name 'homelab windows_exporter' -Port $WindowsExporterPort -RemoteAddresses $src
            Set-HomelabFirewallRule -Name 'homelab gpu exporter' -Port $GpuExporterPort -RemoteAddresses $src
            Set-HomelabFirewallRule -Name 'homelab Ollama' -Port $OllamaPort -RemoteAddresses $src
            Write-Host 'Game server ports are handled by the Tinkering setup.cmd scripts, not here.'
        }
    }

    if ($script:GuidedQuit) {
        Write-Step 'Guided setup stopped'
        Write-Host 'Steps you ran are kept. Run setup again to continue; finished steps are skipped.'
        Write-Host 'The walkthrough for the rest, including WSL2 Ubuntu: windows\GUIDED-SETUP.txt'
        exit 0
    }

    Write-Step 'Next steps'
    Write-Host '1. If WSL or Ubuntu was just installed, restart Windows, open Ubuntu once and create your Linux user.'
    Write-Host '   If .wslconfig was changed (mirrored networking, memory limit), run "wsl --shutdown" once so it takes effect.'
    Write-Host '2. In Ubuntu, clone this repo and run: make up-local'
    Write-Host '3. Default model: ollama pull qwen2.5:7b, then build the assistant: docs\ollama-model.md'
    Write-Host '4. After a reboot, start the monitoring stack: docs\laptop-power.md'
    Write-Host '5. Details and troubleshooting: docs\windows-host.md'
    if ($Guided) {
        Write-Host ''
        Write-Host 'Guided setup: phases 1 to 6 above are the Windows side. Phase 6 of the walkthrough (inside WSL2 Ubuntu:'
        Write-Host 'optional .env alerts, make up-local, checking targets) and Phase 7 (daily use) are in'
        Write-Host 'windows\GUIDED-SETUP.txt.'
    }
    if ($rebootNeeded) { Write-Host 'A restart may be required to finish enabling WSL.' }
    exit 0
} catch {
    Write-SetupFailure $_
    exit 1
} finally {
    try { Stop-Transcript | Out-Null } catch { Write-Verbose $_.Exception.Message }
}
