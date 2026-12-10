# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and this project
adheres to [Semantic Versioning](https://semver.org/).

## [1.1.0] - 2026-12-10

### Added
- `LICENSE` file (MIT) so the license is explicit in repo metadata.
- `cleanup-network-residue.ps1` now runs in explicit modes:
  `-Diagnose` (default, read-only), `-RemediationPlan`, `-CleanupDrivers`,
  `-CleanupWinsock`, `-CleanupHosts`, `-All`.
- Network-class detection for driver candidates using four signals
  (NDIS adapter binding, NDIS `Linkage`, PnP class `NET`, name heuristic).
  Unknown-class drivers are listed but never touched automatically.
- `-WhatIf` support (via `SupportsShouldProcess`); default behavior is scan-only.
- Safety/recovery: optional `-RestorePoint`, per-service `.reg` export + JSON
  manifest, and a generated `rollback-<timestamp>.ps1`.
- `-ReportPath` on both `diag-windows-network.ps1` and the cleanup script to
  export a report.
- Pester unit tests (`tests/`), mock fixtures (`fixtures/`), example output
  (`docs/`), and GitHub Actions CI (PSScriptAnalyzer + Pester + syntax check).
- `CHANGELOG.md`, `CONTRIBUTING.md`, `SECURITY.md`, `.gitignore`.

### Changed
- `README.md` / `README_zh.md`: real clone URL (was a `<your-org>` placeholder),
  badges, a "Symptoms" section up top, example output, FAQ, and safety docs.
- `release-accel-drivers.bat` is now a deprecated launcher that delegates to
  `cleanup-network-residue.ps1` (no more hardcoded per-machine driver list).

## [1.0.0] - 2026-10-08

### Added
- Initial release: four-layer diagnosis workflow, interactive driver cleanup,
  `diag-windows-network.ps1`, `cleanup-network-residue.ps1`, `SKILL.md`.
