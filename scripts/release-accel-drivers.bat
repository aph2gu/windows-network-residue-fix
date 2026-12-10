@echo off
rem ============================================================
rem  Deprecated launcher (kept so the old one-shot habit still works).
rem
rem  Close the accelerator / VPN client first, then run this file.
rem  It hands over to cleanup-network-residue.ps1 in
rem  "-CleanupDrivers -Force" mode: every network-classified, non-whitelisted
rem  third-party driver is set to Demand + stopped in one pass (no prompts,
rem  never deletes).  Network drivers only; unknown-class drivers are skipped.
rem
rem  The old hardcoded per-machine driver list is gone; the script now scans
rem  the registry and classifies drivers by four signals.
rem ============================================================
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0cleanup-network-residue.ps1" -CleanupDrivers -Force
