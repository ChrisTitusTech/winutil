#===========================================================================
# Tests - Windows Update Reset
#===========================================================================

BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
    . (Join-Path $script:repoRoot "functions\public\Invoke-WPFFixesUpdate.ps1")

    function Write-WinUtilLog {
        param($Message, $Level, $Component)
    }
    function Show-WinUtilMessage {
        param($Message, $Title, $Button, $Icon)
    }
    function Step-WinUtilJob {
        param($State)
    }
    function Invoke-WPFSystemRepair { }
    function Get-BitsTransfer { }
    function Remove-BitsTransfer {
        param(
            [Parameter(ValueFromPipeline = $true)]
            $InputObject
        )
        process { }
    }
}

Describe "Invoke-WPFFixesUpdate" {
    BeforeEach {
        $script:removedKeys = [System.Collections.Generic.List[string]]::new()
        $script:removedValues = [System.Collections.Generic.List[string]]::new()
        $script:startedProcesses = [System.Collections.Generic.List[string]]::new()

        Mock Write-Host { }
        Mock Write-Progress { }
        Mock Write-Warning { }
        Mock Start-Sleep { }
        Mock Test-Path { $true }
        Mock Set-Location { }
        Mock Rename-Item { }
        Mock Remove-Item {
            foreach ($item in $Path) {
                if ($item -match "^HK(LM|CU):") { $script:removedKeys.Add($item) }
            }
        }
        Mock Remove-ItemProperty { $script:removedValues.Add("$Path|$Name") }
        Mock Set-ItemProperty { }
        Mock Get-ItemProperty { }
        Mock Start-Process {
            $script:startedProcesses.Add($FilePath)
            if ($PassThru) { [pscustomobject]@{ ExitCode = 0 } }
        }
        Mock Show-WinUtilMessage { }
        Mock Write-WinUtilLog { }
        Mock Get-Service { }
        Mock Set-Service { }
        Mock Start-Service { }
        Mock Stop-Service { }
        Mock New-Object {
            $updateClient = [pscustomobject]@{}
            $updateClient | Add-Member -MemberType ScriptMethod -Name DetectNow -Value { }
            $updateClient
        } -ParameterFilter { $ComObject -eq "Microsoft.Update.AutoUpdate" }
    }

    It "deletes only registry keys that belong to Windows Update" {
        Invoke-WPFFixesUpdate

        $expectedKeys = @(
            "HKCU:\Software\Microsoft\WindowsSelfHost",
            "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\WindowsUpdate",
            "HKCU:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate",
            "HKLM:\Software\Microsoft\WindowsSelfHost",
            "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\WindowsUpdate",
            "HKLM:\Software\Microsoft\Windows\CurrentVersion\WindowsStore\WindowsUpdate",
            "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate",
            "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\WindowsStore\WindowsUpdate"
        )

        ($script:removedKeys | Sort-Object) -join "`n" | Should -Be (($expectedKeys | Sort-Object) -join "`n")
    }

    It "never removes the UWP startup task policies" {
        Invoke-WPFFixesUpdate

        $systemPolicyPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System"
        $script:removedKeys | Where-Object { "$systemPolicyPath\" -like "$_\*" } | Should -BeNullOrEmpty
    }

    It "deletes only registry values that belong to Windows Update" {
        Invoke-WPFFixesUpdate

        $expectedValues = @(
            "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer|NoAutoUpdate",
            "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer|NoWindowsUpdate",
            "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer|NoAutoUpdate",
            "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer|NoWindowsUpdate",
            "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate|AccountDomainSid",
            "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate|PingID",
            "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate|SusClientId",
            "HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings|BranchReadinessLevel",
            "HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings|DeferFeatureUpdatesPeriodInDays",
            "HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings|DeferQualityUpdatesPeriodInDays",
            "HKLM:\SOFTWARE\Policies\Microsoft\MRT|DontOfferThroughWUAU",
            "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Device Metadata|PreventDeviceMetadataFromNetwork",
            "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DriverSearching|DontPromptForWindowsUpdate",
            "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DriverSearching|DontSearchWindowsUpdate",
            "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DriverSearching|DriverServerSelection",
            "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DriverSearching|DriverUpdateWizardWuSearchEnabled",
            "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DriverSearching|SearchOrderConfig"
        )

        ($script:removedValues | Sort-Object) -join "`n" | Should -Be (($expectedValues | Sort-Object) -join "`n")
    }

    It "handles a Settings page policy of '<Policy>' (removed: <Removed>)" -ForEach @(
        @{ Policy = "hide:windowsupdate"; Removed = $true }
        @{ Policy = "hide:home"; Removed = $false }
    ) {
        $script:pagePolicy = $Policy
        Mock Get-ItemProperty { [pscustomobject]@{ SettingsPageVisibility = $script:pagePolicy } }

        Invoke-WPFFixesUpdate

        $pageValue = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer|SettingsPageVisibility"
        ($script:removedValues -contains $pageValue) | Should -Be $Removed
    }

    It "keeps local policy files and applies Group Policy again after the cleanup" {
        Mock Start-Process {
            $script:startedProcesses.Add($FilePath)
            if ($FilePath -eq "gpupdate") {
                $script:removedBeforeRefresh = $script:removedKeys.Count + $script:removedValues.Count
                [pscustomobject]@{ ExitCode = 0 }
            }
        }

        Invoke-WPFFixesUpdate

        $script:startedProcesses | Should -Contain "gpupdate"
        $script:removedBeforeRefresh | Should -Be ($script:removedKeys.Count + $script:removedValues.Count)
        $script:startedProcesses | Should -Not -Contain "secedit"
        $script:startedProcesses | Should -Not -Contain "cmd.exe"
    }

    It "only says Group Policy settings still apply when gpupdate succeeds (exit code <ExitCode>)" -ForEach @(
        @{ ExitCode = 0; Icon = "Information"; Text = "*still apply*"; Warnings = 0 }
        @{ ExitCode = 1; Icon = "Warning"; Text = "*could not be refreshed*"; Warnings = 1 }
    ) {
        $script:refreshExitCode = $ExitCode
        $expectedIcon = $Icon
        $expectedText = $Text
        Mock Start-Process { [pscustomobject]@{ ExitCode = $script:refreshExitCode } } -ParameterFilter { $FilePath -eq "gpupdate" }

        Invoke-WPFFixesUpdate

        Should -Invoke -CommandName Show-WinUtilMessage -Times 1 -Exactly
        Should -Invoke -CommandName Show-WinUtilMessage -Times 1 -Exactly -ParameterFilter {
            $Icon -eq $expectedIcon -and $Message -like $expectedText
        }
        Should -Invoke -CommandName Write-WinUtilLog -Times $Warnings -Exactly -ParameterFilter { $Level -eq "WARN" }
    }
}
