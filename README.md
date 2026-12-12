# Windows Network Residue Fix

<p align="center">
  <a href="README.md">English</a> &bull; <a href="README_zh.md">简体中文</a>
</p>

[![CI](https://github.com/aph2gu/windows-network-residue-fix/actions/workflows/ci.yml/badge.svg)](https://github.com/aph2gu/windows-network-residue-fix/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Windows%2010%2F11-blue.svg)]()
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-blue.svg)]()

Diagnose and clean network interception left behind by VPNs, game accelerators, proxies and other network tools on Windows. **Useful when your network breaks after uninstalling a VPN, or when only some sites fail while everything else works.**

## Demo

![Example output](image/example.png)

*Example run: the four-layer diagnosis flags third-party kernel network drivers before any change is made.*

## Symptoms (start here)

If any of these sound familiar, this tool is for you:

- **Intermittent disconnects while you are not using a VPN/accelerator.** Starting and stopping the tool once brings the network back.
- **A whole site fails (Steam / Twitch / GitHub / Google Fonts) while other sites work fine.** Usually a leftover `127.0.0.1` block in `hosts` written by a VPN you uninstalled.
- **Network dies after sleep / wake.** NIC power management → NDIS power-transition failure, often on Wi-Fi Direct virtual adapters.
- **No program can resolve DNS.** A hijacked Winsock LSP / DNS residue.

The common thread: **software you uninstalled (or that exited abnormally) left an interception layer behind in the kernel** — a WFP callout, an NDIS filter, a Winsock LSP, or a hosts entry. It is not your ISP or your router.

> Core rule: **If toggling the VPN/accelerator once restores connectivity, the residue is in kernel mode.** User-mode residue (system proxy, caches) is not fixed by restarting the client software.

## Quick Start

```powershell
git clone https://github.com/aph2gu/windows-network-residue-fix.git
cd windows-network-residue-fix

# 1) Diagnose (read-only, changes nothing)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\diag-windows-network.ps1
#    export a report:
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\diag-windows-network.ps1 -Signers -ReportPath .\diag.txt

# 2) Preview what cleanup would do (still changes nothing)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\cleanup-network-residue.ps1 -RemediationPlan

# 3) Clean up (asks for UAC; per-driver prompts K/D/R/S)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\cleanup-network-residue.ps1 -CleanupDrivers -RestorePoint
```

`cleanup-network-residue.ps1` runs in explicit modes and **defaults to scan-only**:

| Mode | What it does |
|---|---|
| `-Diagnose` (default) | Read-only scan. Add `-ReportPath <file>` to export. |
| `-RemediationPlan` | Show the plan, make no changes. |
| `-CleanupDrivers` | Interactive cleanup of kernel **network** drivers only (`K` keep-demand / `D` disable / `R` delete / `S` skip). |
| `-CleanupWinsock` | Back up the Winsock catalog, then `netsh winsock reset`. |
| `-CleanupHosts` | Back up `hosts`, remove `127.0.0.1` blocks, flush DNS. |
| `-All` | Drivers + Winsock + hosts. |

Log: `%TEMP%\cleanup-network-residue.log`.

### Run from WSL with elevation

```bash
powershell.exe -NoProfile -Command "Start-Process -FilePath 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','C:\path\cleanup-network-residue.ps1','-CleanupDrivers' -Verb RunAs -Wait"
```

Child-process stdout is not returned through this path. The script writes its own log file; read that after execution.

## Example diagnostic output

```text
##### ADAPTERS
20   WLAN   MediaTek Wi-Fi 6 MT7921 Wireless LAN Card   Up   2C-98-11-02-0F-E3
49   vEthernet (FSE HostVnic)   Hyper-V Virtual Ethernet Container Adapter   Up

##### THIRD-PARTY KERNEL DRIVERS (ImagePath outside system dirs)
  SangforTcpDrv_7,5,0,1   Start=Demand   now=Stopped   [network]  class=NameHeuristic
      path=\??\C:\Program Files (x86)\Sangfor\SSL\TcpDriver2\SangforTcpDrv.sys

##### HOSTS (blocked 127.0.0.1 entries)
  blocked-to-127.0.0.1 entries: 0
```

See `docs/example-diagnostic-output.txt` for a fuller sample.

## The Four Layers

### 1. Kernel network drivers (main battlefield)

Look for services whose `ImagePath` is not in system directories. `Start` values: `0` Boot, `1` System, `2` Auto, `3` Demand, `4` Disabled.

The cleanup script goes further than "any third-party driver": it classifies each candidate as network-related using **four signals** (NDIS adapter binding, NDIS `Linkage` key, PnP device class `NET`, name heuristic). Drivers of unknown class are listed but **never touched automatically**, which keeps antivirus / virtualization / storage drivers out of the crosshair.

### 2. Winsock LSP
`netsh winsock show catalog` — any provider path other than `mswsock.dll` is worth a look. Reset with `netsh winsock reset` (reboot required).

### 3. hosts file
Read the comment lines (the generator's signature is usually in the header). Remove `127.0.0.1` mappings written by VPN/accelerator/proxy tools, then `ipconfig /flushdns`.

### 4. NIC power management
Fix NDIS power-transition failures with `powercfg`, disable "Allow the computer to turn off this device to save power" (registry `PnPCapabilities = 24`), and disable virtual adapters that repeatedly log NDIS power errors. See `scripts/diag-windows-network.ps1` and `SKILL.md` for the exact commands.

## Safety, backup and rollback

- **Default is read-only.** Nothing changes unless you pass a `-Cleanup*` switch.
- **`-WhatIf`** is honored everywhere and wins over any cleanup switch.
- **`-RestorePoint`** creates a Windows restore point before driver cleanup.
- Before each change, the original service registry key is exported to `.reg` and recorded in a JSON manifest under `%ProgramData%\windows-network-residue-fix\backup\<timestamp>\`, and a matching **`rollback-<timestamp>.ps1`** is generated that re-imports the keys and restores `Start` values.
- Actions on drivers outside the built-in whitelist require a typed confirmation (bypass with `-Force` for unattended use).

## FAQ

**Will this delete my antivirus / VM / storage drivers?** No. Only drivers classified as *network* are proposed, and unknown-class drivers are only listed. Anything in the whitelist (火绒, Hyper-V/WSL, ToDesk, Npcap) is skipped.

**I still use the VPN. Will cleanup break it?** Choose `K` (keep, demand-start): the client reloads its driver on launch, so the feature keeps working while it is no longer resident 24/7.

**Why does `Get-Service` still say `Running` after I disable a driver?** Changing `Start` does not unload a loaded kernel driver. Use `sc stop` (many WFP/NDIS filters unload immediately) or reboot. The script does this for you.

**Does it need a reboot?** `netsh winsock reset` and some drivers do. The script tells you when.

**Is it safe to run as a normal user?** Diagnose/RemediationPlan, yes. Cleanup needs administrator rights and will request UAC.

## Repository layout

```text
.
├── SKILL.md                     # agent-facing instructions
├── README.md / README_zh.md
├── image/example.png            # demo screenshot
├── LICENSE                      # MIT
├── CHANGELOG.md  CONTRIBUTING.md  SECURITY.md
├── scripts/
│   ├── diag-windows-network.ps1
│   ├── cleanup-network-residue.ps1
│   └── release-accel-drivers.bat   # deprecated launcher -> cleanup script
├── tests/                       # Pester unit tests
├── fixtures/                    # mock service catalog + hosts sample (no real drivers)
├── docs/                        # example diagnostic output
└── .github/workflows/ci.yml     # PSScriptAnalyzer + Pester + syntax check
```

## Using as an agent skill

This repository is also an agent skill. `SKILL.md` contains the agent-facing instructions.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Please also read [SECURITY.md](SECURITY.md) before reporting anything sensitive.

## License

[MIT](LICENSE) © aph2gu
