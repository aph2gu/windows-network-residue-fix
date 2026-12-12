# Windows 网络残留污染排查（VPN / 游戏加速器 / 代理）

<p align="center">
  <a href="README.md">English</a> &bull; <a href="README_zh.md">简体中文</a>
</p>

[![CI](https://github.com/aph2gu/windows-network-residue-fix/actions/workflows/ci.yml/badge.svg)](https://github.com/aph2gu/windows-network-residue-fix/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Windows%2010%2F11-blue.svg)]()

诊断并清理 Windows 上由 VPN、游戏加速器、代理等网络工具卸载或异常退出后留下的网络拦截层。**适用于卸载 VPN 后断网、或个别网站打不开的场景。**

## 演示

![示例截图](image/example.png)

*示例：四层诊断在动手前先标出第三方内核网络驱动。*

## 常见症状（先看这里）

- **不使用 VPN/加速器时也断网**，把该软件开关一次就恢复。
- **某个整站打不开（Steam / Twitch / GitHub / Google Fonts），其他站点正常** —— 多半是已卸载 VPN 在 `hosts` 里留下的 `127.0.0.1` 屏蔽。
- **睡眠/唤醒后断网** —— 网卡电源管理 → NDIS 电源转换失败，常见于 Wi-Fi Direct 虚拟适配器。
- **所有程序都不能解析域名** —— Winsock LSP 劫持 / DNS 残留。

共同点：**软件卸载或异常退出后，在内核里留下了一层拦截**（WFP callout、NDIS 过滤驱动、Winsock LSP、hosts 屏蔽），不是运营商或路由器的问题。

> 核心判据：**「开关一次软件就恢复」= 残留发生在内核态。** 用户态残留（系统代理、缓存）不会因为重启软件而修复。

## 快速开始

```powershell
git clone https://github.com/aph2gu/windows-network-residue-fix.git
cd windows-network-residue-fix

# 1) 诊断（只读，不改任何东西）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\diag-windows-network.ps1
#    导出报告：
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\diag-windows-network.ps1 -Signers -ReportPath .\diag.txt

# 2) 预览清理计划（仍不改动）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\cleanup-network-residue.ps1 -RemediationPlan

# 3) 执行清理（弹 UAC；逐个驱动询问 K/D/R/S）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\cleanup-network-residue.ps1 -CleanupDrivers -RestorePoint
```

`cleanup-network-residue.ps1` 按模式运行，**默认只读扫描**：

| 模式 | 作用 |
|---|---|
| `-Diagnose`（默认） | 只读扫描；`-ReportPath <file>` 导出报告。 |
| `-RemediationPlan` | 只出计划，不改动。 |
| `-CleanupDrivers` | 只对**内核网络驱动**做交互清理（`K` 改按需 / `D` 禁用 / `R` 删除 / `S` 跳过）。 |
| `-CleanupWinsock` | 备份 Winsock 目录后 `netsh winsock reset`。 |
| `-CleanupHosts` | 备份 `hosts`，删除 `127.0.0.1` 屏蔽，刷新 DNS。 |
| `-All` | 驱动 + Winsock + hosts。 |

日志：`%TEMP%\cleanup-network-residue.log`。

### 从 WSL 提权执行

```bash
powershell.exe -NoProfile -Command "Start-Process -FilePath 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','C:\path\cleanup-network-residue.ps1','-CleanupDrivers' -Verb RunAs -Wait"
```

这种方式下子进程 stdout 不回传，执行完读脚本自己写的日志即可。

## 示例诊断输出

```text
##### THIRD-PARTY KERNEL DRIVERS (ImagePath outside system dirs)
  SangforTcpDrv_7,5,0,1   Start=Demand   now=Stopped   [network]  class=NameHeuristic
      path=\??\C:\Program Files (x86)\Sangfor\SSL\TcpDriver2\SangforTcpDrv.sys

##### HOSTS (blocked 127.0.0.1 entries)
  blocked-to-127.0.0.1 entries: 0
```

完整样例见 `docs/example-diagnostic-output.txt`。

## 四层排查

1. **内核网络驱动（主战场）**：找 `ImagePath` 不在系统目录的服务（`Start`：0 Boot / 1 System / 2 Auto / 3 Demand / 4 Disabled）。清理脚本用**四重信号**（NDIS 绑定 / NDIS `Linkage` / PnP 类 `NET` / 名称启发式）判定网络类，未知类只列不动，避免误伤杀软/虚拟化/存储驱动。
2. **Winsock LSP**：`netsh winsock show catalog`，Provider Path 不是 `mswsock.dll` 就要警惕；`netsh winsock reset` 重置（需重启）。
3. **hosts 文件**：读注释行，删除 VPN/加速器写入的 `127.0.0.1` 映射，再 `ipconfig /flushdns`。
4. **网卡电源管理**：`powercfg` 设置 + 关「允许计算机关闭此设备以节约电源」（注册表 `PnPCapabilities = 24`），禁用反复报 NDIS 电源错误的虚拟适配器。具体命令见 `scripts/diag-windows-network.ps1` 与 `SKILL.md`。

## 安全 / 备份 / 回滚

- **默认只读**：不传 `-Cleanup*` 就不改任何东西。
- **`-WhatIf`** 全程生效，优先级最高。
- **`-RestorePoint`** 在驱动清理前创建系统还原点。
- 每次改动前把服务注册表键导出成 `.reg` 并记入 JSON 清单，存到 `%ProgramData%\windows-network-residue-fix\backup\<时间戳>\`，同时生成 **`rollback-<时间戳>.ps1`** 一键恢复 `Start` 值。
- 白名单之外的驱动删除需键入确认（无人值守用 `-Force` 跳过）。

## 常见问题

- **会不会误删杀软/虚拟机/存储驱动？** 不会。只把判定为「网络类」的列为候选，未知类只列出；白名单（火绒、Hyper-V/WSL、ToDesk、Npcap）一律跳过。
- **我还在用这个 VPN，清理会不会把它弄坏？** 选 `K`（改按需）：客户端启动时会自己加载驱动，功能保留，只是不再常驻。
- **为什么禁用后 `Get-Service` 还显示 `Running`？** 改 `Start` 不卸载已加载驱动，用 `sc stop`（很多 WFP/NDIS 驱动可立即卸载）或重启。脚本会自动 `sc stop`。
- **需要重启吗？** `netsh winsock reset` 和部分驱动需要，脚本会提示。

## 仓库结构

```text
.
├── SKILL.md                     # 面向 Agent 的技能定义
├── README.md / README_zh.md
├── image/example.png            # 演示截图
├── LICENSE                      # MIT
├── CHANGELOG.md  CONTRIBUTING.md  SECURITY.md
├── scripts/
│   ├── diag-windows-network.ps1
│   ├── cleanup-network-residue.ps1
│   └── release-accel-drivers.bat   # 已弃用，仅转调清理脚本
├── tests/                       # Pester 单元测试
├── fixtures/                    # 模拟服务清单 + hosts 样例（不含真实驱动）
├── docs/                        # 示例诊断输出
└── .github/workflows/ci.yml     # PSScriptAnalyzer + Pester + 语法检查
```

## 作为 Agent Skill 使用

本仓库同时也是一个 agent skill，`SKILL.md` 是面向 Agent 的技能定义。

## 贡献

见 [CONTRIBUTING.md](CONTRIBUTING.md)，安全相关请先读 [SECURITY.md](SECURITY.md)。

## 许可证

[MIT](LICENSE) © aph2gu
