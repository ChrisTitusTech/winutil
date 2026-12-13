# Execute the configured scripts through the real tweak orchestrator. Every registry
# cmdlet is mocked so these tests never touch the machine's Explorer view database.
BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    . (Join-Path $repoRoot 'functions/private/Invoke-WinUtilTweaks.ps1')
    $script:explorerTweaks = Get-Content (Join-Path $repoRoot 'config/tweaks.json') -Raw | ConvertFrom-Json
    $script:shellRoot = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell'
    $script:bagKeys = @("$script:shellRoot\Bags", "$script:shellRoot\BagMRU")
    $script:backup = "$Env:LocalAppData\winutil\FolderViews"
    function Write-WinUtilLog { param($Level, $Component, $Message) }
    function Invoke-WinUtilScript { param($Name, [scriptblock]$ScriptBlock) }
    function reg { param([Parameter(ValueFromRemainingArguments)][string[]]$Arguments) }
}

Describe 'Explorer automatic folder discovery apply and undo' {
    BeforeEach {
        $script:sync = @{ configs = @{ tweaks = $script:explorerTweaks } }
        $script:existingKeys = @()
        Mock Test-Path { $script:existingKeys -contains $(if ($LiteralPath) { $LiteralPath } else { $Path }) }
        Mock Remove-Item { }
        Mock New-Item { }
        Mock New-ItemProperty { }
        Mock Get-ItemProperty { }
        Mock reg { $global:LASTEXITCODE = 0 }
        Mock Invoke-WinUtilScript { & $ScriptBlock }
        Mock Write-WinUtilLog { }
        Mock Write-Host { }
        Mock Write-Warning { }
        Mock Set-Content { }
    }

    AfterEach {
        Remove-Variable sync -Scope Script -ErrorAction SilentlyContinue
    }

    It 'flushes both view database keys when they exist' {
        $script:existingKeys = $script:bagKeys
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery'
        foreach ($key in $script:bagKeys) {
            Should -Invoke Remove-Item -Times 1 -Exactly -ParameterFilter { $Path -eq $key -and $Recurse -and $Force }
        }
    }

    It 'skips the removal when Explorer has not created the keys yet' {
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery'
        Should -Invoke Remove-Item -Times 0 -Exactly
    }

    # Applying the tweak recreates Bags\AllFolders, so a second apply finds Bags without BagMRU.
    It 'removes Bags and skips BagMRU when only Bags exists' {
        $bags, $bagMRU = $script:bagKeys
        $script:existingKeys = @($bags)
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery'
        Should -Invoke Remove-Item -Times 1 -Exactly -ParameterFilter { $Path -eq $bags -and $Recurse -and $Force }
        Should -Invoke Remove-Item -Times 0 -Exactly -ParameterFilter { $Path -eq $bagMRU }
    }

    It 'still creates AllFolders and sets the generic view when the keys are missing' {
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery'
        Should -Invoke New-Item -Times 1 -Exactly -ParameterFilter { $Path -eq "$script:shellRoot\Bags\AllFolders\Shell" }
        Should -Invoke New-ItemProperty -Times 1 -Exactly -ParameterFilter { $Name -eq 'FolderType' -and $Value -eq 'NotSpecified' }
    }

    It 'undo flushes both keys when they exist and skips them when they are missing' {
        $script:existingKeys = $script:bagKeys
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery' -undo $true
        Should -Invoke Remove-Item -Times 2 -Exactly

        $script:existingKeys = @()
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery' -undo $true
        Should -Invoke Remove-Item -Times 2 -Exactly
    }

    It 'backs up both keys when they exist' {
        $script:existingKeys = $script:bagKeys
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery'
        Should -Invoke reg -Times 2 -Exactly -ParameterFilter { $Arguments[0] -eq 'export' }
    }

    It 'leaves the keys alone when the backup fails' {
        $script:existingKeys = $script:bagKeys
        Mock reg { $global:LASTEXITCODE = 1 }
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery'
        foreach ($key in $script:bagKeys) {
            Should -Invoke Remove-Item -Times 0 -Exactly -ParameterFilter { $Path -eq $key }
        }
        Should -Invoke New-ItemProperty -Times 0 -Exactly
    }

    It 'does not back up again when the tweak is already applied' {
        $script:existingKeys = $script:bagKeys + "$script:backup\Bags.reg" + "$script:backup\Saved"
        Mock Get-ItemProperty { [pscustomobject]@{ FolderType = 'NotSpecified' } }
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery'
        Should -Invoke reg -Times 0 -Exactly
    }

    It 'records an empty original state so repeat apply does not back up its own output' {
        Mock Set-Content { $script:existingKeys += $LiteralPath }
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery'
        $script:existingKeys += $script:bagKeys[0]
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery'
        Should -Invoke reg -Times 0 -Exactly -ParameterFilter { $Arguments[0] -eq 'export' }
        Should -Invoke Set-Content -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq "$script:backup\Saved" }
    }

    It 'preserves retry backups when apply follows a failed restore' {
        $script:existingKeys = $script:bagKeys + "$script:backup\Bags.reg" + "$script:backup\Saved"
        Mock Get-Content { "Windows Registry Editor Version 5.00`r`n`r`n[HKEY_CURRENT_USER\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags]`r`n" }
        Mock reg { $global:LASTEXITCODE = 1 }
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery' -undo $true
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery'
        Should -Invoke reg -Times 0 -Exactly -ParameterFilter { $Arguments[0] -eq 'export' }
        Should -Invoke Remove-Item -Times 0 -Exactly -ParameterFilter { $LiteralPath -eq $script:backup }
    }

    It 'backs up when FolderType is NotSpecified but there is no backup' {
        $script:existingKeys = $script:bagKeys
        Mock Get-ItemProperty { [pscustomobject]@{ FolderType = 'NotSpecified' } }
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery'
        Should -Invoke reg -Times 2 -Exactly -ParameterFilter { $Arguments[0] -eq 'export' }
    }

    It 'backs up BagMRU when Bags is missing' {
        $script:existingKeys = @($script:bagKeys[1])
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery'
        Should -Invoke reg -Times 1 -Exactly -ParameterFilter { $Arguments[0] -eq 'export' -and $Arguments[1] -like '*\BagMRU' }
        Should -Invoke reg -Times 0 -Exactly -ParameterFilter { $Arguments[0] -eq 'export' -and $Arguments[1] -like '*\Bags' }
    }

    It 'undo restores the backup and keeps it for another undo' {
        $script:existingKeys = @("$script:backup\Bags.reg", "$script:backup\BagMRU.reg", "$script:backup\Saved")
        Mock Get-Content { "Windows Registry Editor Version 5.00`r`n`r`n[HKEY_CURRENT_USER\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags]`r`n" }
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery' -undo $true
        Should -Invoke reg -Times 2 -Exactly -ParameterFilter { $Arguments[0] -eq 'import' -and $Arguments[1] -notlike "$script:backup*" }
        Should -Invoke Remove-Item -Times 0 -Exactly -ParameterFilter { $Path -like "$script:backup*" -or $LiteralPath -like "$script:backup*" }
    }

    It 'undo leaves the current views alone when the backup has other keys' {
        $script:existingKeys = $script:bagKeys + "$script:backup\Bags.reg" + "$script:backup\Saved"
        Mock Get-Content { "Windows Registry Editor Version 5.00`r`n`r`n[HKEY_LOCAL_MACHINE\SOFTWARE\Test]`r`n" }
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery' -undo $true
        Should -Invoke Remove-Item -Times 0 -Exactly
        Should -Invoke reg -Times 0 -Exactly
    }

    It 'rejects sibling and deletion keys before changing current views' -TestCases @(
        @{ Key = 'HKEY_CURRENT_USER\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\BagSibling' }
        @{ Key = '-HKEY_CURRENT_USER\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags' }
    ) {
        param($Key)
        $script:existingKeys = $script:bagKeys + "$script:backup\Bags.reg" + "$script:backup\Saved"
        $script:backupText = "Windows Registry Editor Version 5.00`r`n`r`n[$Key]`r`n"
        Mock Get-Content { $script:backupText }
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery' -undo $true
        Should -Invoke Remove-Item -Times 0 -Exactly
        Should -Invoke reg -Times 0 -Exactly
    }

    It 'reads backup paths literally and accepts descendants of both saved trees' {
        $script:existingKeys = @("$script:backup\Bags.reg", "$script:backup\Saved")
        Mock Get-Content { "Windows Registry Editor Version 5.00`r`n`r`n[HKEY_CURRENT_USER\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags\1\Shell]`r`n[HKEY_CURRENT_USER\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\BagMRU\0]`r`n" }
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery' -undo $true
        Should -Invoke Get-Content -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq "$script:backup\Bags.reg" -and -not $Path }
        Should -Invoke reg -Times 1 -Exactly -ParameterFilter { $Arguments[0] -eq 'import' }
    }

    It 'does not clear current views when a backup cannot be read' {
        $script:existingKeys = $script:bagKeys + "$script:backup\Bags.reg" + "$script:backup\Saved"
        Mock Get-Content { Write-Error 'Backup read denied' }
        { Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery' -undo $true } | Should -Throw '*Backup read denied*'
        Should -Invoke Remove-Item -Times 0 -Exactly
        Should -Invoke reg -Times 0 -Exactly
    }

    It 'rejects an interrupted snapshot on <Action> without changing live views' -TestCases @(
        @{ Action = 'apply'; Undo = $false }
        @{ Action = 'undo'; Undo = $true }
    ) {
        param($Action, $Undo)
        # Bags exported, but BagMRU and the completion marker were never written.
        $script:existingKeys = $script:bagKeys + "$script:backup\Bags.reg"
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableExplorerAutoDiscovery' -undo $Undo
        Should -Invoke Remove-Item -Times 0 -Exactly
        Should -Invoke New-ItemProperty -Times 0 -Exactly
        Should -Invoke reg -Times 0 -Exactly
        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*incomplete*' }
    }
}
