# Contributing

Thanks for helping improve Windows Network Residue Fix.

## Ground rules

- This tool touches kernel drivers and system network configuration. **Never
  add code that deletes or disables something without an explicit, per-item
  confirmation** (or an obvious, documented `-Force`).
- Keep the default behavior **read-only**. New destructive behavior must be
  behind an explicit switch and honor `-WhatIf`.
- Prefer classification + user confirmation over hardcoded driver blacklists.

## Script rules (hard-won)

- **`.ps1` files must be saved as UTF-8 with BOM.** Windows PowerShell 5.1
  reads non-BOM files as ANSI and non-ASCII bytes break quote pairing.
- **Do not use single-letter function names.** PowerShell resolves aliases
  before functions (`h` is `Get-History`); use `Section`, `Banner`, etc.
- **Wrap `sc` calls in `cmd /c`** — `sc config X start= demand` breaks under
  PowerShell parsing.
- Changing a service `Start` value does **not** unload a loaded driver.

## Before you open a PR

1. `Invoke-Pester ./tests -Output Detailed` (Pester ≥ 5) — all green.
2. `Invoke-ScriptAnalyzer -Path ./scripts -Severity Error` — no errors.
3. Update `CHANGELOG.md` under an `Unreleased`/next-version heading.
4. Describe the symptom you are fixing and the evidence (signer, driver path,
   registry key) so reviewers can reproduce.

## Reporting bugs

Include: Windows version, the relevant section of `diag-windows-network.ps1`
output (redact personal info), and what you expected vs. what happened. For
anything security-sensitive, see [SECURITY.md](SECURITY.md) instead of a public
issue.
