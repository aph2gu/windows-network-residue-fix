# Security Policy

## Scope

This project reads and (only when you ask it to) modifies security-sensitive
Windows objects: kernel driver service entries (registry
`HKLM\SYSTEM\CurrentControlSet\Services`), the Winsock catalog, and the `hosts`
file. It runs with administrator rights for cleanup modes.

## Design commitments

- Default runs are **read-only**; changes require explicit `-Cleanup*` switches.
- `-WhatIf` is honored and takes precedence.
- Before any change: optional restore point, per-service `.reg` export + JSON
  manifest, and a generated `rollback-<timestamp>.ps1`.
- Drivers of unknown class are never modified automatically; a built-in
  whitelist (endpoint security, Hyper-V/WSL, ToDesk, Npcap) is always skipped.
- No network calls, no telemetry, no bundled binaries.

## Reporting a vulnerability

Please **do not** open a public issue for security problems. Contact the
maintainer (aph2gu) privately with: the affected script, a description, and a
reproduction if possible. Please allow reasonable time for a fix before public
disclosure.

## Supported versions

The latest release on `main` receives fixes. Pin to a tagged release if you
need stability.
