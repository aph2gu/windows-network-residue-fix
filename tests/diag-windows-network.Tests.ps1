#Requires -Version 5.1

Describe 'script syntax' {
    It 'diag-windows-network.ps1 parses without errors' {
        $f = Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts' 'diag-windows-network.ps1'
        $tokens = $null; $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$tokens, [ref]$errors) | Out-Null
        @($errors).Count | Should -Be 0
    }
    It 'cleanup-network-residue.ps1 parses without errors' {
        $f = Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts' 'cleanup-network-residue.ps1'
        $tokens = $null; $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$tokens, [ref]$errors) | Out-Null
        @($errors).Count | Should -Be 0
    }
}
