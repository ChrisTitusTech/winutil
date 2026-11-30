# Execute the configured scripts through the real tweak orchestrator. All service
# operations are mocked so these tests never change the machine's Fax service.
BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    . (Join-Path $repoRoot 'functions/private/Invoke-WinUtilTweaks.ps1')
    $script:faxTweaks = Get-Content (Join-Path $repoRoot 'config/tweaks.json') -Raw | ConvertFrom-Json
    function Write-WinUtilLog { param($Level, $Component, $Message) }
    function Set-WinUtilService { param($Name, $StartupType) }
    function Invoke-WinUtilScript { param($Name, [scriptblock]$ScriptBlock) }
}

Describe 'Fax service apply and undo' {
    BeforeEach {
        $script:sync = @{ configs = @{ tweaks = $script:faxTweaks } }
        $script:faxService = [pscustomobject]@{ StartType = 'Manual'; Status = 'Running' }
        Mock Get-Service { $script:faxService } -ParameterFilter { $Name -eq 'Fax' }
        Mock Set-WinUtilService { $script:faxService.StartType = $StartupType }
        Mock Invoke-WinUtilScript { & $ScriptBlock }
        Mock Stop-Service { $script:faxService.Status = 'Stopped' }
        Mock Start-Service { $script:faxService.Status = 'Running' }
        Mock Write-WinUtilLog { }
        Mock Write-Warning { }
    }

    AfterEach {
        Remove-Variable sync -Scope Script -ErrorAction SilentlyContinue
    }

    It 'disables and stops a running Manual service, then restores Manual without starting it' {
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableFax'
        $script:faxService.StartType | Should -Be 'Disabled'
        $script:faxService.Status | Should -Be 'Stopped'
        Should -Invoke Stop-Service -Times 1 -Exactly -ParameterFilter { $Name -eq 'Fax' -and $ErrorAction -eq 'Stop' }

        # Manual is a demand start: Windows starts the service when something needs it, so
        # undo leaves it stopped, the way it sits on a default install
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableFax' -undo $true
        $script:faxService.StartType | Should -Be 'Manual'
        $script:faxService.Status | Should -Be 'Stopped'
        Should -Invoke Start-Service -Times 0 -Exactly
    }

    It 'does not stop a service that is already stopped' {
        $script:faxService.Status = 'Stopped'
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableFax'
        $script:faxService.StartType | Should -Be 'Disabled'
        Should -Invoke Stop-Service -Times 0 -Exactly
    }

    It 'preserves an Automatic service and its <Status> state on apply and undo' -TestCases @(
        @{ Status = 'Running' }, @{ Status = 'Stopped' }
    ) {
        param($Status)
        $script:faxService.StartType = 'Automatic'
        $script:faxService.Status = $Status
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableFax'
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableFax' -undo $true
        $script:faxService.StartType | Should -Be 'Automatic'
        $script:faxService.Status | Should -Be $Status
        Should -Invoke Set-WinUtilService -Times 0 -Exactly
        Should -Invoke Stop-Service -Times 0 -Exactly
        Should -Invoke Write-Warning -Times 2 -Exactly -ParameterFilter { $Message -match 'Fax.*Automatic' }
    }

    It 'does not stop the service when setting Disabled fails' {
        Mock Set-WinUtilService { }
        Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableFax'
        Should -Invoke Stop-Service -Times 0 -Exactly
        $script:faxService.Status | Should -Be 'Running'
    }

    It 'skips a machine without the Fax service on apply and undo' {
        # Windows Fax and Scan is an optional feature, so a PC without it has no Fax service
        Mock Get-Service {
            $exception = [Microsoft.PowerShell.Commands.ServiceCommandException]::new("Cannot find any service with service name '$Name'.")
            throw [System.Management.Automation.ErrorRecord]::new(
                $exception,
                'NoServiceFoundForGivenName,Microsoft.PowerShell.Commands.GetServiceCommand',
                [System.Management.Automation.ErrorCategory]::ObjectNotFound,
                $Name
            )
        } -ParameterFilter { $Name -eq 'Fax' -and $ErrorAction -eq 'Stop' }
        Mock Get-Service { $null } -ParameterFilter { $Name -eq 'Fax' -and $ErrorAction -eq 'SilentlyContinue' }

        { Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableFax' } | Should -Not -Throw
        { Invoke-WinUtilTweaks -CheckBox 'WPFTweaksDisableFax' -undo $true } | Should -Not -Throw
        Should -Invoke Set-WinUtilService -Times 0 -Exactly
        Should -Invoke Stop-Service -Times 0 -Exactly
        Should -Invoke Start-Service -Times 0 -Exactly
        Should -Invoke Write-Warning -Times 2 -Exactly -ParameterFilter { $Message -eq 'Service Fax was not found.' }
    }

    It 'propagates a stop failure from the configured script' {
        $script:faxService.StartType = 'Disabled'
        Mock Stop-Service { throw 'Fax stop failed' }
        { & ([scriptblock]::Create($script:faxTweaks.WPFTweaksDisableFax.InvokeScript -join "`n")) } | Should -Throw '*Fax stop failed*'
    }
}
