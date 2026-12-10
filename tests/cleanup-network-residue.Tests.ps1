#Requires -Version 5.1

BeforeAll {
    $env:WNRF_LIB_ONLY = '1'
    . (Join-Path $PSScriptRoot '..' 'scripts' 'cleanup-network-residue.ps1')
    Remove-Item Env:\WNRF_LIB_ONLY -ErrorAction SilentlyContinue
    $script:repo = Split-Path $PSScriptRoot -Parent
}

Describe 'hosts helpers' {
    It 'treats an active 127.0.0.1 mapping as a block' {
        Test-HostsBlockLine '127.0.0.1 steamcommunity.com' | Should -BeTrue
    }
    It 'treats a commented mapping as not a block' {
        Test-HostsBlockLine '# 127.0.0.1 steamcommunity.com' | Should -BeFalse
    }
    It 'treats a normal mapping as not a block' {
        Test-HostsBlockLine '10.0.0.5 intranet.local' | Should -BeFalse
    }
    It 'treats a blank line as not a block' {
        Test-HostsBlockLine '' | Should -BeFalse
    }
    It 'removes only 127.0.0.1 blocks and keeps comments and other lines' {
        $lines = Get-Content (Join-Path $script:repo 'fixtures' 'hosts-sample.txt')
        $clean = Get-CleanedHosts $lines
        @($clean | Where-Object { Test-HostsBlockLine $_ }).Count | Should -Be 0
        ($clean -join "`n") | Should -Match 'letsvpn'
        ($clean -join "`n") | Should -Match 'intranet\.local'
        ($clean -join "`n") | Should -Not -Match 'steamcommunity\.com'
    }
}

Describe 'Start value mapping' {
    It 'maps numeric Start values to names' {
        ConvertTo-StartName 0 | Should -Be 'Boot'
        ConvertTo-StartName 1 | Should -Be 'System'
        ConvertTo-StartName 2 | Should -Be 'Auto'
        ConvertTo-StartName 3 | Should -Be 'Demand'
        ConvertTo-StartName 4 | Should -Be 'Disabled'
    }
    It 'round-trips names back to numeric values' {
        ConvertTo-StartValue 'demand' | Should -Be 3
        ConvertTo-StartValue 'Disabled' | Should -Be 4
    }
}

Describe 'Resolve-DriverImage' {
    It 'strips the \??\ prefix from an absolute path' {
        Resolve-DriverImage '\??\C:\Program Files\x\drv.sys' | Should -Be 'C:\Program Files\x\drv.sys'
    }
    It 'expands \SystemRoot\' {
        $r = Resolve-DriverImage '\SystemRoot\System32\drivers\foo.sys'
        $r | Should -Match ([regex]::Escape($env:SystemRoot))
    }
    It 'returns empty for empty input' {
        Resolve-DriverImage '' | Should -Be ''
    }
}

Describe 'Network classification' {
    It 'classifies an NDIS adapter binding as NetBinding' {
        $bind = New-Object 'System.Collections.Generic.Dictionary[string,string]'
        $bind['netfilter2'] = 'Netfilter SDK'
        $pnp = New-Object 'System.Collections.Generic.HashSet[string]'
        (Get-DriverClassInfo 'netfilter2' 'C:\x\netfilter2.sys' $bind $pnp).Class | Should -Be 'NetBinding'
    }
    It 'falls back to the name heuristic' {
        $bind = New-Object 'System.Collections.Generic.Dictionary[string,string]'
        $pnp = New-Object 'System.Collections.Generic.HashSet[string]'
        (Get-DriverClassInfo 'nfwfp' 'C:\x\nfwfp.sys' $bind $pnp).Class | Should -Be 'NameHeuristic'
    }
    It 'marks a non-network name as Unknown' {
        $bind = New-Object 'System.Collections.Generic.Dictionary[string,string]'
        $pnp = New-Object 'System.Collections.Generic.HashSet[string]'
        (Get-DriverClassInfo 'zzzstorage' 'C:\x\zzzstorage.sys' $bind $pnp).Class | Should -Be 'Unknown'
    }
    It 'has a valid mock service fixture with required fields' {
        $svc = Get-Content (Join-Path $script:repo 'fixtures' 'services-sample.json') -Raw | ConvertFrom-Json
        @($svc).Count | Should -BeGreaterThan 0
        foreach ($s in $svc) {
            $s.Name | Should -Not -BeNullOrEmpty
            $s.ImagePath | Should -Not -BeNullOrEmpty
            $s.ExpectedClass | Should -Not -BeNullOrEmpty
        }
    }
}
