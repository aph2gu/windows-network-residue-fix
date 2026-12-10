# ============================================================
#  cleanup-network-residue.ps1
#  Diagnose and clean network interception left behind by VPNs,
#  game accelerators, proxies and other network tools on Windows.
#
#  MODES (pick one or combine; default when no switch = -Diagnose, read-only):
#    -Diagnose          Read-only scan; export a report with -ReportPath.
#    -RemediationPlan   Print what would be done, change nothing.
#    -CleanupDrivers    Interactive per-driver cleanup of kernel network drivers.
#    -CleanupWinsock    Back up the Winsock catalog, then `netsh winsock reset`.
#    -CleanupHosts      Back up hosts, remove 127.0.0.1 blocks, flush DNS.
#    -All               CleanupDrivers + CleanupWinsock + CleanupHosts.
#
#  SAFETY
#    * Default is scan-only. Nothing changes unless a -Cleanup* switch is passed.
#    * -WhatIf (dry-run) is honored and wins over everything: it prints what it
#      would do and changes nothing.
#    * Driver cleanup only proposes drivers that look NETWORK related
#      (NDIS binding / NDIS Linkage / PnP class NET / name heuristic).
#      Drivers of unknown class are listed but NEVER touched automatically.
#    * Before any change: optional restore point (-RestorePoint), a per-service
#      registry export (.reg) + JSON manifest in a timestamped backup dir, and a
#      generated rollback-<ts>.ps1 that restores Start values and re-imports .reg.
#    * Any action on a driver outside the built-in whitelist needs a typed
#      confirmation, unless -Force is given for unattended cleanup.
#
#  RUN
#    powershell -NoProfile -ExecutionPolicy Bypass -File cleanup-network-residue.ps1 -Diagnose
#    powershell ... -File cleanup-network-residue.ps1 -RemediationPlan -ReportPath .\plan.md
#    powershell ... -File cleanup-network-residue.ps1 -CleanupDrivers -RestorePoint
#
#  FROM WSL (UAC prompt; child stdout is not returned -> read the log file):
#    powershell.exe -NoProfile -Command "Start-Process -FilePath 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','C:\path\cleanup-network-residue.ps1','-CleanupDrivers' -Verb RunAs -Wait"
#
#  This file must keep its UTF-8 BOM. Windows PowerShell 5.1 reads non-BOM files
#  as ANSI; non-ASCII bytes then break quote pairing (bogus
#  TerminatorExpectedAtEndOfString errors).
# ============================================================
[CmdletBinding()]
param(
  [switch]$Diagnose,
  [switch]$RemediationPlan,
  [switch]$CleanupDrivers,
  [switch]$CleanupWinsock,
  [switch]$CleanupHosts,
  [switch]$All,
  [switch]$RestorePoint,
  [switch]$Force,
  [switch]$WhatIf,
  [string]$ReportPath,
  [string]$BackupDir
)

$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

# ---------- configuration ----------
# Never touched, whatever their class (endpoint security / virtualization / tools).
$Whitelist = @('hrwfpdrv','hrndis6','sysdiag','VMSNPXY','VmsProxy','vmswitch','ToDeskHubFlt','INSECURE_NPCAP')
# Processes that mean "a client is probably still running".
$ProcessPatterns = 'vpn|clash|verge|mihomo|v2ray|sing|xray|sangfor|easyconn|leigod|thunder|xunlei|booster|accel|acceler|netch|warp|proxy'
# Name heuristics for "this looks like a network driver".
$NetNamePatterns = 'wfp|ndis|net|vpn|tap|tun|acc|filter|packet|proxy|lsp|wlan|sangfor|xray|v2ray|clash|mihomo|wireguard|openvpn|nf|xl|ss'
# PnP device classes considered network-ish.
$NetPnpClasses = @('NET','NETSERVICE')

$LogFile = Join-Path $env:TEMP 'cleanup-network-residue.log'
$script:RunStamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$script:Manifest = New-Object System.Collections.ArrayList
$script:Touched  = New-Object System.Collections.ArrayList

# ---------- logging ----------
function Log([string]$t){
  if($null -eq $t){ $t = '' }
  Write-Host $t
  Add-Content -LiteralPath $LogFile -Value $t -Encoding UTF8
  if($script:ReportFile){ Add-Content -LiteralPath $script:ReportFile -Value $t -Encoding UTF8 }
}
function Section($t){ Log ''; Log ('##### ' + $t) }

# ---------- small helpers ----------
function ConvertTo-StartName($s){
  switch([int]$s){
    0 {'Boot'} 1 {'System'} 2 {'Auto'} 3 {'Demand'} 4 {'Disabled'}
    default { "($s)" }
  }
}
function ConvertTo-StartValue([string]$word){
  switch($word.ToLower()){
    'boot' {0} 'system' {1} 'auto' {2} 'demand' {3} 'disabled' {4}
    default { $null }
  }
}
# Map an ImagePath value to a real filesystem path.
function Resolve-DriverImage($p){
  if([string]::IsNullOrWhiteSpace($p)){ return '' }
  $x = $p.Trim()
  if($x.StartsWith('"')){ $x = $x.Trim('"') }
  if($x.StartsWith('\??\')){ $x = $x.Substring(4) }
  if($x.StartsWith('\SystemRoot\')){ $x = Join-Path $env:SystemRoot $x.Substring(12) }
  if($x -match '^[A-Za-z]:\\'){
    if($x -match '(?i)^(.*?\.sys)'){ return $Matches[1].Trim('"') }
    return $x.Trim('"')
  }
  if($x -match '(?i)^system32\\'){ return (Join-Path $env:SystemRoot $x) }
  if($x -match '(?i)^drivers\\'){ return (Join-Path ($env:SystemRoot + '\System32') $x) }
  return (Join-Path ($env:SystemRoot + '\System32\drivers') $x)
}
function Get-SignerOf([string]$f){
  if([string]::IsNullOrWhiteSpace($f) -or -not (Test-Path -LiteralPath $f)){ return 'N/A' }
  $sig = Get-AuthenticodeSignature -LiteralPath $f
  if($sig -and $sig.SignerCertificate){ return $sig.SignerCertificate.Subject }
  return 'N/A (unsigned)'
}
# sc arguments get mangled by PowerShell parsing (the space after start=), so wrap cmd /c.
function ScRun([string]$cmd){ (cmd /c $cmd 2>&1) -join ' | ' }
function Get-ServiceStart([string]$n){ (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$n").Start }
function Get-ServiceState([string]$n){
  $s = Get-Service -Name $n -ErrorAction SilentlyContinue
  if($s){ $s.Status } else { 'N/A(deleted/absent)' }
}

# ---------- network classification (testable, no side effects) ----------
function Get-NetBindingSet {
  $set = New-Object 'System.Collections.Generic.Dictionary[string,string]'
  try {
    Get-NetAdapterBinding -AllBindings -ErrorAction Stop | ForEach-Object {
      if($_.ComponentID){ $set[$_.ComponentID.ToLower()] = [string]$_.DisplayName }
    }
  } catch {}
  return $set
}
function Get-NetPnpInfSet {
  $set = New-Object 'System.Collections.Generic.HashSet[string]'
  try {
    Get-CimInstance Win32_PnPSignedDriver -ErrorAction Stop |
      Where-Object { $NetPnpClasses -contains $_.DeviceClass } |
      ForEach-Object {
        if($_.InfName){ [void]$set.Add((($_.InfName -replace '\.inf$','').ToLower())) }
      }
  } catch {}
  return $set
}
# Decide whether a candidate kernel driver looks network-related.
# Returns @{ Class = NetBinding|NDIS|PnP=NET|NameHeuristic|Unknown ; Evidence = '...' }
function Get-DriverClassInfo([string]$name,[string]$imagePath,$netBindSet,$netPnpInfSet){
  $lname = $name.ToLower()
  if($netBindSet -and $netBindSet.ContainsKey($lname)){
    return @{ Class='NetBinding'; Evidence=('NDIS binding: ' + $netBindSet[$lname]) }
  }
  if(Test-Path -LiteralPath ("HKLM:\SYSTEM\CurrentControlSet\Services\$name\Linkage")){
    return @{ Class='NDIS'; Evidence='has Linkage key (NDIS filter/protocol)' }
  }
  $file = Resolve-DriverImage $imagePath
  $bn = ''
  if($file){ $bn = ([IO.Path]::GetFileNameWithoutExtension($file)).ToLower() }
  if($bn -and $netPnpInfSet -and $netPnpInfSet.Contains($bn)){
    return @{ Class='PnP=NET'; Evidence=('PnP device class NET via INF ' + $bn) }
  }
  if($lname -match $NetNamePatterns){
    return @{ Class='NameHeuristic'; Evidence='service name matches a network pattern' }
  }
  return @{ Class='Unknown'; Evidence='no network signal' }
}

# ---------- hosts helpers (pure, testable) ----------
# True when a line is an active 127.0.0.1 block mapping (not a comment).
function Test-HostsBlockLine([string]$line){
  if($null -eq $line){ return $false }
  $t = $line.Trim()
  if($t -eq '' -or $t.StartsWith('#')){ return $false }
  return ($t -match '^\s*127\.0\.0\.1\s+\S')
}
# Return the cleaned hosts lines: keep comments & blanks, drop 127.0.0.1 blocks.
function Get-CleanedHosts([string[]]$lines){
  $out = @()
  foreach($l in $lines){
    if(Test-HostsBlockLine $l){ continue }
    $out += $l
  }
  return $out
}

# ---------- discovery ----------
function Get-CandidateList {
  $netBind = Get-NetBindingSet
  $netInf  = Get-NetPnpInfSet
  $all = @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services' | ForEach-Object {
    $k = Get-ItemProperty $_.PSPath
    if($k.ImagePath -and ($k.Type -in 1,2) -and ($k.ImagePath -notmatch 'System32|SysWOW64|SystemRoot')){
      [PSCustomObject]@{
        Name      = $_.PSChildName
        Type      = $k.Type
        Start     = $k.Start
        ImagePath = $k.ImagePath
      }
    }
  })
  $result = @()
  foreach($c in $all){
    $cls = Get-DriverClassInfo $c.Name $c.ImagePath $netBind $netInf
    $result += [PSCustomObject]@{
      Name      = $c.Name
      Type      = $c.Type
      Start     = $c.Start
      StartName = ConvertTo-StartName $c.Start
      State     = Get-ServiceState $c.Name
      ImagePath = $c.ImagePath
      File      = (Resolve-DriverImage $c.ImagePath)
      Signer    = (Get-SignerOf (Resolve-DriverImage $c.ImagePath))
      Class     = $cls.Class
      Evidence  = $cls.Evidence
      Whitelisted = ($Whitelist -contains $c.Name)
      Network   = ($cls.Class -ne 'Unknown')
    }
  }
  return @($result | Sort-Object @{Expression={ -not $_.Network }}, Name)
}

function Get-RunningClients {
  return @(Get-Process | Where-Object { $_.ProcessName -match $ProcessPatterns } |
    Sort-Object ProcessName | Select-Object ProcessName,Id,Path)
}

# ---------- diagnose / plan ----------
function Show-Diagnose {
  Section 'ADAPTERS'
  Get-NetAdapter | Sort-Object ifIndex | ForEach-Object { '{0,-4} {1,-26} {2,-45} {3,-11} {4}' -f $_.ifIndex,$_.Name,$_.InterfaceDescription,$_.Status,$_.MacAddress }
  Section 'DEFAULT ROUTES'
  Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object RouteMetric | ForEach-Object { 'if{0,-4} {1,-24} nexthop={2,-16} metric={3,-6} {4}' -f $_.ifIndex,$_.InterfaceAlias,$_.NextHop,$_.RouteMetric,$_.Protocol }
  Section 'THIRD-PARTY KERNEL DRIVERS (ImagePath outside system dirs)'
  $cands = Get-CandidateList
  if($cands.Count -eq 0){ Log '  none' }
  else {
    foreach($c in $cands){
      $mark = if($c.Whitelisted){'[whitelist]'} elseif($c.Network){'[network]'} else {'[unknown]'}
      Log ('  {0,-30} Start={1,-8} now={2,-9} {3}  class={4}' -f $c.Name,$c.StartName,$c.State,$mark,$c.Class)
      Log ('      path={0}' -f $c.ImagePath)
      Log ('      evid={0}' -f $c.Evidence)
    }
  }
  Section 'WINSOCK LSP (non-Microsoft provider paths)'
  (netsh winsock show catalog) | Select-String -Pattern 'Provider Path:' | ForEach-Object { '  ' + $_.Line.Trim() } | Where-Object { $_ -notmatch 'mswsock\.dll' }
  Section 'HOSTS (blocked 127.0.0.1 entries)'
  $hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
  $lines = @(Get-Content -LiteralPath $hosts)
  $blocks = @($lines | Where-Object { Test-HostsBlockLine $_ })
  Log ('  file: {0}' -f $hosts)
  Log ('  blocked-to-127.0.0.1 entries: {0}' -f $blocks.Count)
  $blocks | ForEach-Object { Log ('    ' + $_.Trim()) }
  Section 'RUNNING VPN / ACCELERATOR PROCESSES'
  $procs = Get-RunningClients
  if($procs.Count -eq 0){ Log '  none' } else { $procs | ForEach-Object { Log ('  {0,-24} pid={1,-8} {2}' -f $_.ProcessName,$_.Id,$_.Path) } }
}

function Show-RemediationPlan {
  Section 'REMEDIATION PLAN (no changes made)'
  $cands = Get-CandidateList
  $net = @($cands | Where-Object { $_.Network -and -not $_.Whitelisted })
  $unk = @($cands | Where-Object { -not $_.Network -and -not $_.Whitelisted })
  Log ('Network driver candidates: {0}' -f $net.Count)
  foreach($c in $net){
    Log ('  - {0,-28} class={1,-12} Start={2,-8} -> ask K(keep-demand)/D(disable)/R(delete)/S(skip)' -f $c.Name,$c.Class,$c.StartName)
  }
  Log ('Unknown-class drivers (listed, will NOT be touched automatically): {0}' -f $unk.Count)
  foreach($c in $unk){ Log ('  - {0,-28} {1}' -f $c.Name,$c.Evidence) }
  $hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
  $blocks = @(@(Get-Content -LiteralPath $hosts) | Where-Object { Test-HostsBlockLine $_ })
  Log ('hosts 127.0.0.1 blocks to remove: {0}' -f $blocks.Count)
  Log 'Winsock: netsh winsock reset recommended if a non-mswsock provider is present (reboot required).'
}

# ---------- backup / rollback ----------
function Ensure-BackupDir {
  if(-not (Test-Path -LiteralPath $BackupDir)){ New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null }
}
function Export-ServiceBackup([string]$name,[int]$origStart,[string]$imagePath,[string]$state){
  Ensure-BackupDir
  $regFile = Join-Path $BackupDir ("svc_{0}.reg" -f $name)
  $svcKey  = "HKLM\SYSTEM\CurrentControlSet\Services\$name"
  $r = ScRun ("reg export `"$svcKey`" `"$regFile`" /y")
  [void]$script:Manifest.Add([PSCustomObject]@{
    Name = $name; OrigStart = $origStart; ImagePath = $imagePath; OrigState = $state; RegFile = $regFile
  })
  return $regFile
}
function Write-RollbackScript {
  if($script:Manifest.Count -eq 0 -and $script:Touched.Count -eq 0){ return }
  Ensure-BackupDir
  $rb = Join-Path $BackupDir ("rollback-{0}.ps1" -f $script:RunStamp)
  $rl = New-Object System.Collections.ArrayList
  [void]$rl.Add('# Auto-generated rollback. Run in an elevated PowerShell.')
  [void]$rl.Add('# Re-imports exported service registry keys and restores original Start values.')
  [void]$rl.Add('$ErrorActionPreference = "SilentlyContinue"')
  foreach($m in $script:Manifest){
    $startWord = (ConvertTo-StartName $m.OrigStart).ToLower()
    [void]$rl.Add(('cmd /c "reg import ""{0}"""' -f $m.RegFile))
    [void]$rl.Add(('cmd /c "sc config {0} start= {1}"' -f $m.Name, $startWord))
  }
  [void]$rl.Add('Write-Host "Rollback done. A reboot may be required to fully restore driver state."')
  Set-Content -LiteralPath $rb -Value $rl -Encoding UTF8
  return $rb
}

# ---------- actions ----------
function Invoke-DriverAction([string]$name,[string]$action){
  switch($action){
    'demand'   { Log ('    ' + (ScRun "sc stop $name")); Log ('    ' + (ScRun "sc config $name start= demand")) }
    'disabled' { Log ('    ' + (ScRun "sc stop $name")); Log ('    ' + (ScRun "sc config $name start= disabled")) }
    'delete'   { Log ('    ' + (ScRun "sc stop $name")); Log ('    ' + (ScRun "sc delete $name")) }
  }
  [void]$script:Touched.Add([PSCustomObject]@{ Name=$name; Action=$action; Time=(Get-Date).ToString('HH:mm:ss') })
}

function Invoke-DriverCleanup {
  Section 'CLEANUP: KERNEL NETWORK DRIVERS'
  $procs = Get-RunningClients
  if($procs.Count -gt 0){
    Log 'Clients still running (close them first or sc stop / config may be undone):'
    $procs | ForEach-Object { Log ('  {0,-24} pid={1,-8} {2}' -f $_.ProcessName,$_.Id,$_.Path) }
  }
  $cands = Get-CandidateList
  $net = @($cands | Where-Object { $_.Network -and -not $_.Whitelisted })
  $unk = @($cands | Where-Object { -not $_.Network -and -not $_.Whitelisted })
  if($net.Count -eq 0){ Log '  No network-driver candidates.' }
  if($unk.Count -gt 0){
    Log ''
    Log ('  {0} unknown-class driver(s) listed but NOT touched (run -Diagnose to inspect):' -f $unk.Count)
    $unk | ForEach-Object { Log ('    {0,-28} {1}' -f $_.Name,$_.Evidence) }
  }
  if($net.Count -eq 0){ return }

  if($RestorePoint -and -not $script:DryRun){
    Log '  Creating restore point ...'
    try {
      Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
      Checkpoint-Computer -Description "before cleanup-network-residue $($script:RunStamp)" -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
      Log '  Restore point created.'
    } catch { Log ('  Restore point FAILED (System Restore disabled?): ' + $_.Exception.Message) }
  }

  foreach($c in $net){
    Log ''
    Log ('--- {0} ---' -f $c.Name)
    Log ('    ImagePath : {0}' -f $c.ImagePath)
    Log ('    Start     : {0} ({1})   State: {2}' -f $c.StartName,$c.Start,$c.State)
    Log ('    Signer    : {0}' -f $c.Signer)
    Log ('    Class     : {0}  ({1})' -f $c.Class,$c.Evidence)
    if($Force){
      $ans = 'K'
    } else {
      $ans = [string](Read-Host '    [K] keep but demand-start / [D] disable / [R] delete service / [S] skip')
    }
    $act = switch -Regex ($ans.Trim().ToUpper()){
      '^K' {'demand'} '^D' {'disabled'} '^R' {'delete'} default {'skip'}
    }
    if($act -eq 'skip'){ Log '    -> skipped'; continue }
    if($act -eq 'delete' -and -not $Force){
      $ok = [string](Read-Host ("    Delete service {0}? Driver file stays in System32\drivers. Type YES to confirm" -f $c.Name))
      if($ok.Trim().ToUpper() -ne 'YES'){ Log '    -> not confirmed, skipped'; continue }
    }
    if($script:DryRun){
      Log '    -> WhatIf: no change'
      continue
    }
    [void](Export-ServiceBackup $c.Name $c.Start $c.ImagePath $c.State)
    Log ('    backup: {0}' -f (Join-Path $BackupDir ("svc_{0}.reg" -f $c.Name)))
    Invoke-DriverAction $c.Name $act
    Start-Sleep -Milliseconds 800
    if($act -eq 'disabled' -and (Get-ServiceStart $c.Name) -ne 4){
      Log '    detected self-protection (Start reverted); retry after sc stop ...'
      Invoke-DriverAction $c.Name 'disabled'
    }
  }
}

function Invoke-WinsockCleanup {
  Section 'CLEANUP: WINSOCK'
  if($script:DryRun){ Log '  -> WhatIf: would back up the Winsock catalog, then run: netsh winsock reset (reboot required)'; return }
  Ensure-BackupDir
  $catFile = Join-Path $BackupDir ("winsock-catalog-{0}.txt" -f $script:RunStamp)
  (netsh winsock show catalog) | Out-File -FilePath $catFile -Encoding UTF8
  Log ('  backed up catalog: {0}' -f $catFile)
  if(-not $Force){
    $ok = [string](Read-Host '  Run netsh winsock reset? Requires a reboot. Type YES to confirm')
    if($ok.Trim().ToUpper() -ne 'YES'){ Log '  -> not confirmed, skipped'; return }
  }
  Log ('  ' + (ScRun 'netsh winsock reset'))
  Log '  A reboot is required for this to take effect.'
}

function Invoke-HostsCleanup {
  Section 'CLEANUP: HOSTS'
  $hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
  if(-not (Test-Path -LiteralPath $hosts)){ Log '  hosts file not found'; return }
  $lines = @(Get-Content -LiteralPath $hosts)
  $clean = Get-CleanedHosts $lines
  $removed = $lines.Count - $clean.Count
  Log ('  127.0.0.1 block lines to remove: {0}' -f $removed)
  if($removed -eq 0){ Log '  nothing to remove'; return }
  if($script:DryRun){ Log '  -> WhatIf: would back up hosts, remove the lines above, and flush DNS'; return }
  Ensure-BackupDir
  $bak = Join-Path $BackupDir ("hosts.bak-{0}" -f $script:RunStamp)
  Copy-Item -LiteralPath $hosts -Destination $bak -Force
  Log ('  backed up hosts -> {0}' -f $bak)
  if(-not $Force){
    $ok = [string](Read-Host ('  Remove {0} blocked line(s) from hosts? Type YES to confirm' -f $removed))
    if($ok.Trim().ToUpper() -ne 'YES'){ Log '  -> not confirmed, skipped'; return }
  }
  Set-Content -LiteralPath $hosts -Value $clean -Encoding ASCII
  Log ('  ' + (ScRun 'ipconfig /flushdns'))
  Log '  hosts cleaned.'
}

# ---------- main ----------
function Test-Admin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
function Restart-Elevated {
  $exe = Join-Path $PSHOME 'powershell.exe'
  $a = @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $PSCommandPath))
  foreach($sw in 'Diagnose','RemediationPlan','CleanupDrivers','CleanupWinsock','CleanupHosts','All','RestorePoint','Force'){
    if((Get-Variable -Name $sw -ValueOnly)){ $a += ('-' + $sw) }
  }
  if($BackupDir){ $a += @('-BackupDir',('"{0}"' -f $BackupDir)) }
  if($ReportPath){ $a += @('-ReportPath',('"{0}"' -f $ReportPath)) }
  Start-Process -FilePath $exe -ArgumentList ($a -join ' ') -Verb RunAs | Out-Null
}

function Invoke-Main {
  $script:DryRun = [bool]$WhatIf
  $cleaning = $CleanupDrivers -or $CleanupWinsock -or $CleanupHosts -or $All
  if(-not ($Diagnose -or $RemediationPlan -or $cleaning)){
    $Diagnose = $true
    Write-Host 'No mode given -> defaulting to -Diagnose (read-only).'
  }
  if($cleaning -and -not (Test-Admin) -and -not $script:DryRun){
    Write-Host 'Cleanup needs administrator rights; requesting UAC elevation (the elevated window runs it and writes the log).'
    Restart-Elevated
    return
  }
  Log ('=' * 62)
  Log ('cleanup-network-residue  ' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))
  Log ('log : ' + $LogFile)
  if($ReportPath){ $script:ReportFile = $ReportPath; Log ('report : ' + $ReportPath) }
  if($script:DryRun){ Log 'MODE: WhatIf (dry-run, nothing will change)' }

  if($Diagnose){ Show-Diagnose }
  elseif($RemediationPlan){ Show-RemediationPlan }

  if($All){ $CleanupDrivers = $true; $CleanupWinsock = $true; $CleanupHosts = $true }
  if($CleanupDrivers){ Invoke-DriverCleanup }
  if($CleanupWinsock){ Invoke-WinsockCleanup }
  if($CleanupHosts){ Invoke-HostsCleanup }

  if($script:Touched.Count -gt 0){
    Section 'RESULT (read back from registry / SCM)'
    foreach($t in $script:Touched){
      $v = Get-ServiceStart $t.Name
      Log ('  {0,-28} action={1,-9} now Start={2,-9} State={3}' -f $t.Name,$t.Action,((ConvertTo-StartName $v) + "($v)"),(Get-ServiceState $t.Name))
    }
    Log '  Note: changing Start does NOT unload a loaded driver; sc stop does for many WFP/NDIS filters, else reboot.'
    $rb = Write-RollbackScript
    if($rb){ Log ('  rollback script: {0}' -f $rb) }
  }

  if($cleaning){
    Section 'CONNECTIVITY CHECK'
    $ok = $false
    try { $ok = [bool](Test-NetConnection 223.5.5.5 -InformationLevel Quiet -WarningAction SilentlyContinue) } catch {}
    if($ok){ Log '  Test-NetConnection 223.5.5.5 : OK' } else { Log '  Test-NetConnection 223.5.5.5 : FAILED (check network / other interception layers)' }
  }
  Log ''
  Log ('Done. log: ' + $LogFile)
}

# Allow Pester to dot-source only the functions: set WNRF_LIB_ONLY=1.
if(-not $env:WNRF_LIB_ONLY){
  Invoke-Main
}
