#===========================================================================
# Tests - AppX Management
#===========================================================================

BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
    . (Join-Path $script:repoRoot "functions\private\Get-WinUtilInstalledAPPX.ps1")
    . (Join-Path $script:repoRoot "functions\private\Install-WinUtilAPPX.ps1")
    . (Join-Path $script:repoRoot "functions\private\Complete-WinUtilPackageRun.ps1")
    . (Join-Path $script:repoRoot "functions\private\Remove-WinUtilAPPX.ps1")
    . (Join-Path $script:repoRoot "functions\private\Remove-WinUtilProvisionedAPPX.ps1")
    . (Join-Path $script:repoRoot "functions\public\Invoke-WPFAppxInstall.ps1")
    . (Join-Path $script:repoRoot "functions\public\Invoke-WPFAppxRemoval.ps1")
    . (Join-Path $script:repoRoot "functions\public\Invoke-WPFButton.ps1")

    function Write-WinUtilLog {
        param($Message, $Level, $Component)
    }
    function Start-WinUtilJob {
        param([string]$Name, [scriptblock]$ScriptBlock, [hashtable]$Parameters, [string]$Description, [switch]$DisableAppList)
    }
    function Step-WinUtilJob {
        param([string]$Status, [int]$Percent, [string]$State, [string]$Overlay)
    }
    function Show-WinUtilMessage {
        param($Message, $Title, $Button, $Icon)
    }
    function Invoke-WPFRunspace {
        param($ArgumentList, $ParameterList, [scriptblock]$ScriptBlock)
    }
    function Invoke-WPFUIThread {
        param([scriptblock]$ScriptBlock, [hashtable]$Parameters, [switch]$Async)
    }
    function Get-AppxPackage {
        param($Name, [switch]$AllUsers, $ErrorAction)
    }
    function Add-AppxPackage {
        param($Register, [switch]$DisableDevelopmentMode, $ErrorAction)
    }
    function Install-WinUtilWinget { }
    function Install-WinUtilProgramWinget {
        param($Action, $Programs)
    }
    function Remove-AppxPackage {
        param(
            [Parameter(ValueFromPipeline = $true)]
            $InputObject,
            $Package,
            [switch]$AllUsers,
            $ErrorAction
        )
        process { }
    }
    function Get-AppxProvisionedPackage {
        param([switch]$Online, $ErrorAction)
    }
    function Remove-AppxProvisionedPackage {
        param(
            [Parameter(ValueFromPipeline = $true)]
            $InputObject,
            [switch]$Online,
            $PackageName,
            $ErrorAction
        )
        process { }
    }
    function Get-Package {
        [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification='Test shim is intentionally mocked by Pester.')]
        param($Name, $ErrorAction)
    }
    function Uninstall-Package {
        [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification='Test shim is intentionally mocked by Pester.')]
        param(
            [Parameter(ValueFromPipeline = $true)]
            $InputObject,
            [switch]$Force
        )
        process { }
    }
}

Describe "Get-WinUtilInstalledAPPX" {
    BeforeEach {
        Mock Write-WinUtilLog { }
        Mock Get-AppxPackage {
            [pscustomobject]@{ Name = "Example.One" }
            [pscustomobject]@{ Name = "Example.Two" }
        }
    }

    It "queries installed package names for all users" {
        $result = Get-WinUtilInstalledAPPX

        $result | Should -Be @("Example.One", "Example.Two")
        Should -Invoke -CommandName Get-AppxPackage -Times 1 -Exactly -ParameterFilter { $AllUsers -eq $true }
        Should -Invoke -CommandName Write-WinUtilLog -Times 0 -Exactly
    }

    It "logs query failures and returns no package names" {
        Mock Get-AppxPackage { throw "AppX query failed" }

        $result = @(Get-WinUtilInstalledAPPX)

        $result | Should -HaveCount 0
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "ERROR" -and
                $Component -eq "AppX" -and
                $Message -eq "Failed to get installed AppX packages: AppX query failed"
        }
    }
}

Describe "Install-WinUtilAPPX" {
    BeforeEach {
        Mock Write-WinUtilLog { }
        Mock Install-WinUtilWinget { }
        Mock Install-WinUtilProgramWinget { }
        Mock Get-AppxPackage {
            [pscustomobject]@{
                InstallLocation = "C:\Program Files\WindowsApps\Example.Package"
                Version = [version]"2.0.0.0"
            }
        }
        Mock Get-AppxProvisionedPackage { }
        Mock Test-Path { $LiteralPath -eq "C:\Program Files\WindowsApps\Example.Package\AppxManifest.xml" }
        Mock Add-AppxPackage { }
    }

    It "uses a local manifest without contacting the Microsoft Store" {
        $result = Install-WinUtilAPPX -Name "Example.Package" -StoreId "9EXAMPLE1234"

        $result.Outcome | Should -Be "Succeeded"
        $result.Manager | Should -Be "appx"
        Should -Invoke -CommandName Add-AppxPackage -Times 1 -Exactly -ParameterFilter {
            $Register -eq "C:\Program Files\WindowsApps\Example.Package\AppxManifest.xml" -and
                $DisableDevelopmentMode -eq $true
        }
        Should -Invoke -CommandName Install-WinUtilWinget -Times 0 -Exactly
        Should -Invoke -CommandName Install-WinUtilProgramWinget -Times 0 -Exactly
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Component -eq "AppX" -and
                $Message -like "Registered local AppX manifest for Example.Package*"
        }
    }

    It "falls back to the Microsoft Store when no local manifest is available" {
        Mock Get-AppxPackage { }

        Install-WinUtilAPPX -Name "Example.Package" -StoreId "9EXAMPLE1234"

        Should -Invoke -CommandName Install-WinUtilWinget -Times 1 -Exactly
        Should -Invoke -CommandName Install-WinUtilProgramWinget -Times 1 -Exactly -ParameterFilter {
            $Action -eq "Install" -and $Programs.Count -eq 1 -and $Programs[0] -eq "msstore:9EXAMPLE1234"
        }
    }

    It "does not return WinGet bootstrap output as a package result" {
        Mock Get-AppxPackage { }
        Mock Install-WinUtilWinget { [pscustomobject]@{ Provider = "NuGet" } }
        Mock Install-WinUtilProgramWinget {
            [pscustomobject]@{ Package = "msstore:9EXAMPLE1234"; Outcome = "Skipped" }
        }

        $result = @(Install-WinUtilAPPX -Name "Example.Package" -StoreId "9EXAMPLE1234")

        $result.Count | Should -Be 1
        $result[0].Package | Should -Be "msstore:9EXAMPLE1234"
        $result[0].Outcome | Should -Be "Skipped"
    }

    It "logs local registration failures before using the Microsoft Store" {
        Mock Add-AppxPackage { throw "Registration failed" }

        Install-WinUtilAPPX -Name "Example.Package" -StoreId "9EXAMPLE1234"

        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "WARN" -and
                $Component -eq "AppX" -and
                $Message -eq "Local AppX registration failed for Example.Package: Registration failed"
        }
        Should -Invoke -CommandName Install-WinUtilProgramWinget -Times 1 -Exactly
    }

    It "returns a failed result when neither install method is available" {
        Mock Get-AppxPackage { }

        $result = @(Install-WinUtilAPPX -Name "Example.Package")

        $result.Count | Should -Be 1
        $result[0].Outcome | Should -Be "Failed"
        $result[0].Manager | Should -Be "appx"
        $result[0].Detail | Should -Be "Unable to install Example.Package because no local manifest or Microsoft Store ID is available."
        Should -Invoke -CommandName Install-WinUtilProgramWinget -Times 0 -Exactly
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "ERROR" -and
                $Component -eq "AppX" -and
                $Message -eq "Unable to install Example.Package because no local manifest or Microsoft Store ID is available."
        }
    }

    It "registers a provisioned manifest when there is no installed package" {
        Mock Get-AppxPackage { }
        Mock Get-AppxProvisionedPackage {
            [pscustomobject]@{
                DisplayName = "Example.Package"
                InstallLocation = "C:\Program Files\WindowsApps\Example.Package"
            }
        }

        $result = Install-WinUtilAPPX -Name "Example.Package"

        $result.Outcome | Should -Be "Succeeded"
        Should -Invoke -CommandName Get-AppxProvisionedPackage -Times 1 -Exactly -ParameterFilter { $Online }
        Should -Invoke -CommandName Add-AppxPackage -Times 1 -Exactly
    }
}

Describe "Get installed AppX selection" {
    BeforeEach {
        $script:sync = [Hashtable]::Synchronized(@{
            ActiveJob = $null
            configs = @{
                feature = @{}
                appxHashtable = @{
                    WPFAppxExample = [pscustomobject]@{ PackageId = "Example.Package" }
                    WPFAppxMissing = [pscustomobject]@{ PackageId = "Missing.Package" }
                }
            }
            WPFAppxExample = [pscustomobject]@{ IsChecked = $false }
            WPFAppxMissing = [pscustomobject]@{ IsChecked = $false }
        })

        Mock Get-WinUtilInstalledAPPX { @("Example.Package") }
        Mock Invoke-WPFAppxInstall { }
        Mock Step-WinUtilJob { }
        Mock Invoke-WPFUIThread { $uiParameters = $Parameters; & $ScriptBlock @uiParameters }
        Mock Start-WinUtilJob {
            $jobParameters = $Parameters
            & $ScriptBlock @jobParameters
        }
    }

    AfterEach {
        Remove-Variable -Name sync -Scope Script -ErrorAction SilentlyContinue
    }

    It "selects configured packages returned by the installed package query" {
        Invoke-WPFButton -Button "WPFGetInstalledAppx"

        Should -Invoke -CommandName Start-WinUtilJob -Times 1 -Exactly -ParameterFilter {
            $Name -eq "GetInstalledAppx"
        }
        Should -Invoke -CommandName Get-WinUtilInstalledAPPX -Times 1 -Exactly
        $script:sync.WPFAppxExample.IsChecked | Should -BeTrue
        $script:sync.WPFAppxMissing.IsChecked | Should -BeFalse
    }

    It "routes the install button to the AppX install workflow" {
        Invoke-WPFButton -Button "WPFInstallSelectedAppx"

        Should -Invoke -CommandName Invoke-WPFAppxInstall -Times 1 -Exactly
    }
}

Describe "Remove-WinUtilAPPX" {
    BeforeEach {
        Mock Write-Host { }
        Mock Write-WinUtilLog { }
        Mock Get-AppxPackage {
            @(
                [pscustomobject]@{
                    Name = $Name
                    PackageFullName = "$Name.FullName"
                }
                [pscustomobject]@{
                    Name = $Name
                    PackageFullName = "$Name.FullName"
                }
            )
        }
        Mock Remove-AppxPackage { }
    }

    It "removes matching installed AppX packages" {
        Remove-WinUtilAPPX -Name "Microsoft.Xbox*"

        Should -Invoke -CommandName Get-AppxPackage -Times 1 -Exactly -ParameterFilter {
            $Name -eq "*Microsoft.Xbox**" -and $AllUsers -eq $true
        }
        Should -Invoke -CommandName Remove-AppxPackage -Times 1 -Exactly -ParameterFilter {
            $Package -eq "*Microsoft.Xbox**.FullName" -and
                $AllUsers -eq $true -and
                $ErrorAction -eq "Stop"
        }
    }

    It "logs installed AppX removal failures" {
        Mock Remove-AppxPackage { throw "Removal failed" }

        { Remove-WinUtilAPPX -Name "Example.Package" } | Should -Not -Throw

        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "ERROR" -and
                $Component -eq "AppX" -and
                $Message -eq "Failed to remove AppX package *Example.Package*.FullName: Removal failed"
        }
    }

    It "reuses the inventory and can retry a failed removal for overlapping patterns" {
        $installed = @{
            "Example.One.FullName" = [pscustomobject]@{ Name = "Example.One"; PackageFullName = "Example.One.FullName" }
            "Example.Two.FullName" = [pscustomobject]@{ Name = "Example.Two"; PackageFullName = "Example.Two.FullName" }
        }
        Mock Remove-AppxPackage { throw "Removal failed" } -ParameterFilter { $Package -eq "Example.Two.FullName" }

        Remove-WinUtilAPPX -Name "Example" -InstalledPackages $installed
        Remove-WinUtilAPPX -Name "example.*" -InstalledPackages $installed

        Should -Invoke -CommandName Get-AppxPackage -Times 0 -Exactly
        Should -Invoke -CommandName Remove-AppxPackage -Times 1 -Exactly -ParameterFilter { $Package -eq "Example.One.FullName" }
        Should -Invoke -CommandName Remove-AppxPackage -Times 2 -Exactly -ParameterFilter { $Package -eq "Example.Two.FullName" }
        $installed.Keys | Should -Be "Example.Two.FullName"
    }

    It "does not query Windows again when a supplied inventory is empty" {
        Remove-WinUtilAPPX -Name "Example.Package" -InstalledPackages @{}

        Should -Invoke -CommandName Get-AppxPackage -Times 0 -Exactly
        Should -Invoke -CommandName Remove-AppxPackage -Times 0 -Exactly
    }
}

Describe "Remove-WinUtilProvisionedAPPX" {
    BeforeEach {
        Mock Write-WinUtilLog { }
        Mock Get-AppxProvisionedPackage {
            @(
                [pscustomobject]@{ DisplayName = "Example.One"; PackageName = "Example.One_1.0" }
                [pscustomobject]@{ DisplayName = "Example.Two"; PackageName = "Example.Two_1.0" }
            )
        }
        Mock Remove-AppxProvisionedPackage { }
    }

    It "queries provisioned packages once for all selected package names" {
        Remove-WinUtilProvisionedAPPX -PackageList @("Example.One", "Example.Two")

        Should -Invoke -CommandName Get-AppxProvisionedPackage -Times 1 -Exactly -ParameterFilter {
            $Online -eq $true
        }
        Should -Invoke -CommandName Remove-AppxProvisionedPackage -Times 1 -Exactly -ParameterFilter {
            $PackageName -eq "Example.One_1.0" -and $Online -eq $true
        }
        Should -Invoke -CommandName Remove-AppxProvisionedPackage -Times 1 -Exactly -ParameterFilter {
            $PackageName -eq "Example.Two_1.0" -and $Online -eq $true
        }
    }

    It "logs removal failures and attempts every selected package" {
        Mock Remove-AppxProvisionedPackage { throw "DISM failed" } -ParameterFilter { $PackageName -eq "Example.One_1.0" }

        { Remove-WinUtilProvisionedAPPX -PackageList @("Example.One", "Example.Two") } |
            Should -Throw "*Failed to remove provisioned AppX package Example.One_1.0: DISM failed*"
        Should -Invoke -CommandName Remove-AppxProvisionedPackage -Times 1 -Exactly -ParameterFilter {
            $PackageName -eq "Example.One_1.0" -and
                $Online -eq $true -and
                $ErrorAction -eq "Stop"
        }
        Should -Invoke -CommandName Remove-AppxProvisionedPackage -Times 1 -Exactly -ParameterFilter { $PackageName -eq "Example.Two_1.0" }
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "ERROR" -and $Message -like "AppX provisioned package removal failed:*DISM failed"
        }
    }

    It "reports a provisioned package query failure without attempting removal" {
        Mock Get-AppxProvisionedPackage { throw "DISM query failed" }

        { Remove-WinUtilProvisionedAPPX -PackageList @("Example.One") } |
            Should -Throw "*Failed to list provisioned AppX packages: DISM query failed*"
        Should -Invoke -CommandName Remove-AppxProvisionedPackage -Times 0 -Exactly
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "ERROR" -and $Message -like "*DISM query failed"
        }
    }
}

Describe "Invoke-WPFAppxInstall" {
    BeforeEach {
        $script:sync = [Hashtable]::Synchronized(@{
            ActiveJob = $null
            Form = [pscustomobject]@{ Dispatcher = [pscustomobject]@{} }
            selectedAppx = [System.Collections.Generic.List[string]]::new()
            configs = @{
                appxHashtable = @{
                    WPFAppxExample = [pscustomobject]@{
                        Content = "Example App"
                        PackageId = "Example.Package"
                        StoreId = "9EXAMPLE1234"
                    }
                }
            }
        })
        $script:capturedAppxInstallScriptBlock = $null
        $script:capturedAppxInstallParameterList = $null

        Mock Show-WinUtilMessage { "OK" }
        Mock Write-Host { }
        Mock Write-WinUtilLog { }
        Mock Invoke-WPFUIThread { }
        Mock Install-WinUtilAPPX { }
        Mock Complete-WinUtilPackageRun { }
        Mock Step-WinUtilJob { }
        Mock Start-WinUtilJob {
            $script:capturedAppxInstallScriptBlock = $ScriptBlock
            $script:capturedAppxInstallParameters = $Parameters
        }
    }

    AfterEach {
        Remove-Variable -Name sync -Scope Script -ErrorAction SilentlyContinue
        Remove-Variable -Name capturedAppxInstallScriptBlock -Scope Script -ErrorAction SilentlyContinue
        Remove-Variable -Name capturedAppxInstallParameterList -Scope Script -ErrorAction SilentlyContinue
    }

    It "prompts and exits when no AppX packages are selected for install" {
        Invoke-WPFAppxInstall

        Should -Invoke -CommandName Show-WinUtilMessage -Times 1 -Exactly -ParameterFilter {
            $Message -eq "No AppX Package selected" -and
                $Title -eq "Error" -and
                $Button -eq "OK" -and
                $Icon -eq "Error"
        }
        Should -Invoke -CommandName Start-WinUtilJob -Times 0 -Exactly
    }

    It "queues an install job for the selected AppX packages" {
        $script:sync.selectedAppx.Add("WPFAppxExample")

        Invoke-WPFAppxInstall

        Should -Invoke -CommandName Start-WinUtilJob -Times 1 -Exactly -ParameterFilter {
            $Name -eq "AppX install"
        }
        $script:capturedAppxInstallParameters.Selected[0] | Should -Be "WPFAppxExample"
    }

    It "installs selected AppX packages with their Store IDs" {
        $script:sync.selectedAppx.Add("WPFAppxExample")

        Invoke-WPFAppxInstall
        $jobParameters = $script:capturedAppxInstallParameters
        & $script:capturedAppxInstallScriptBlock @jobParameters

        Should -Invoke -CommandName Install-WinUtilAPPX -Times 1 -Exactly -ParameterFilter {
            $Name -eq "Example.Package" -and $StoreId -eq "9EXAMPLE1234"
        }
        Should -Invoke -CommandName Step-WinUtilJob -Times 1 -Exactly -ParameterFilter {
            $Status -eq "Installing Example App (1/1)" -and $Percent -eq 0
        }
        Should -Invoke -CommandName Step-WinUtilJob -Times 1 -Exactly -ParameterFilter {
            $Status -eq "Installed Example App (1/1)" -and $Percent -eq 100
        }
    }

    It "lets an install failure surface so the job layer can handle it" {
        $script:sync.selectedAppx.Add("WPFAppxExample")
        Mock Install-WinUtilAPPX { throw "Install failed" }

        Invoke-WPFAppxInstall
        $jobParameters = $script:capturedAppxInstallParameters

        { & $script:capturedAppxInstallScriptBlock @jobParameters } | Should -Throw "Install failed"
    }

    It "keeps installing the remaining packages when one returns a failed result" {
        $script:sync.selectedAppx.Add("WPFAppxExample")
        $script:sync.configs.appxHashtable.WPFAppxNoSource = [pscustomobject]@{
            Content = "No Source App"
            PackageId = "No.Source.Package"
        }
        $script:sync.selectedAppx.Add("WPFAppxNoSource")
        Mock Install-WinUtilAPPX {
            if ($Name -eq "No.Source.Package") {
                [pscustomobject]@{
                    Package = $Name
                    Manager = "appx"
                    Action = "Install"
                    ExitCode = 1
                    Outcome = "Failed"
                    Detail = "no install source"
                }
            } else {
                [pscustomobject]@{
                    Package = $Name
                    Manager = "appx"
                    Action = "Install"
                    ExitCode = 0
                    Outcome = "Succeeded"
                    Detail = "exit code 0"
                }
            }
        }

        Invoke-WPFAppxInstall
        $jobParameters = $script:capturedAppxInstallParameters
        & $script:capturedAppxInstallScriptBlock @jobParameters

        Should -Invoke -CommandName Install-WinUtilAPPX -Times 2 -Exactly
        Should -Invoke Complete-WinUtilPackageRun -Times 1 -Exactly -ParameterFilter {
            $Action -eq "Install" -and $Results.Count -eq 2 -and
                @($Results | Where-Object Outcome -EQ "Failed").Count -eq 1 -and
                @($Results | Where-Object Outcome -EQ "Succeeded").Count -eq 1
        }
    }

    It "passes a skipped Store result to package completion and reports it as skipped" {
        $script:sync.selectedAppx.Add("WPFAppxExample")
        Mock Install-WinUtilAPPX {
            [pscustomobject]@{
                Package = "9EXAMPLE1234"
                Manager = "winget"
                Action = "Install"
                ExitCode = -1978335107
                Outcome = "Skipped"
                Detail = "elevated context"
            }
        }

        Invoke-WPFAppxInstall
        $jobParameters = $script:capturedAppxInstallParameters
        & $script:capturedAppxInstallScriptBlock @jobParameters

        Should -Invoke Complete-WinUtilPackageRun -Times 1 -Exactly -ParameterFilter {
            $Action -eq "Install" -and $Results.Count -eq 1 -and $Results[0].Outcome -eq "Skipped"
        }
        Should -Invoke Step-WinUtilJob -Times 1 -Exactly -ParameterFilter {
            $Status -eq "Skipped Example App (1/1)" -and $Percent -eq 100
        }
    }

}
Describe "Invoke-WPFAppxRemoval" {
    BeforeEach {
        $script:sync = [Hashtable]::Synchronized(@{
            ActiveJob = $null
            Form = [pscustomobject]@{ Dispatcher = [pscustomobject]@{} }
            selectedAppx = [System.Collections.Generic.List[string]]::new()
            configs = @{
                appxHashtable = @{}
            }
        })
        $script:capturedAppxRemovalScriptBlock = $null
        $script:capturedAppxRemovalParameters = $null
        $script:apps = @{
            WPFAppxExample = [pscustomobject]@{
                Content = "Example App"
                PackageId = "Example.Package"
            }
            WPFAppxMicrosoft_XboxGamingOverlay = [pscustomobject]@{
                Content = "Xbox Gaming Overlay"
                PackageId = "Microsoft.XboxGamingOverlay"
            }
            WPFAppxMicrosoft_WindowsNotepad = [pscustomobject]@{
                Content = "Notepad"
                PackageId = "Microsoft.WindowsNotepad"
            }
            WPFAppxMSTeams = [pscustomobject]@{
                Content = "Microsoft Teams"
                PackageId = "MSTeams"
            }
        }

        Mock Show-WinUtilMessage { "OK" }
        Mock Write-Host { }
        Mock Write-WinUtilLog { }
        Mock Step-WinUtilJob { }
        Mock Stop-Process { }
        Mock Set-ItemProperty { }
        Mock Get-AppxPackage {
            foreach ($app in $script:apps.Values) {
                [pscustomobject]@{
                    Name = $app.PackageId
                    PackageFullName = "$($app.PackageId).FullName"
                }
            }
        }
        Mock Remove-AppxPackage { }
        Mock Remove-WinUtilProvisionedAPPX { }
        Mock Get-Package {
            [pscustomobject]@{
                Name = "Microsoft Teams Meeting Add-in"
            }
        }
        Mock Uninstall-Package { }
        Mock Start-WinUtilJob {
            $script:capturedAppxRemovalScriptBlock = $ScriptBlock
            $script:capturedAppxRemovalParameters = $Parameters
        }
    }

    AfterEach {
        Remove-Variable -Name sync -Scope Script -ErrorAction SilentlyContinue
        Remove-Variable -Name capturedAppxRemovalScriptBlock -Scope Script -ErrorAction SilentlyContinue
        Remove-Variable -Name capturedAppxRemovalParameters -Scope Script -ErrorAction SilentlyContinue
        Remove-Variable -Name apps -Scope Script -ErrorAction SilentlyContinue
    }

    It "prompts and exits when no AppX packages are selected" {
        Invoke-WPFAppxRemoval

        Should -Invoke -CommandName Show-WinUtilMessage -Times 1 -Exactly -ParameterFilter {
            $Message -eq "No AppX Package selected" -and
                $Title -eq "Error" -and
                $Button -eq "OK" -and
                $Icon -eq "Error"
        }
        Should -Invoke -CommandName Start-WinUtilJob -Times 0 -Exactly
    }

    It "queues a removal job with a snapshot of the selection and app metadata" {
        $script:sync.selectedAppx.Add("WPFAppxExample")
        $script:sync.configs.appxHashtable = $script:apps

        Invoke-WPFAppxRemoval
        $script:sync.selectedAppx.Add("WPFAppxChangedAfterLaunch")

        Should -Invoke -CommandName Start-WinUtilJob -Times 1 -Exactly -ParameterFilter {
            $Name -eq "AppX" -and $ScriptBlock -is [scriptblock]
        }
        Should -Invoke -CommandName Show-WinUtilMessage -Times 0 -Exactly
        $script:capturedAppxRemovalParameters.Selected | Should -HaveCount 1
        $script:capturedAppxRemovalParameters.Selected[0] | Should -Be "WPFAppxExample"
        $script:capturedAppxRemovalParameters.Apps["WPFAppxExample"].PackageId | Should -Be "Example.Package"
    }

    It "removes the selected packages and reports progress for each one" {
        $script:sync.selectedAppx.Add("WPFAppxExample")
        $script:sync.configs.appxHashtable = $script:apps

        Invoke-WPFAppxRemoval
        $jobParameters = $script:capturedAppxRemovalParameters
        & $script:capturedAppxRemovalScriptBlock @jobParameters

        Should -Invoke -CommandName Get-AppxPackage -Times 1 -Exactly -ParameterFilter {
            -not $Name -and $AllUsers -eq $true
        }
        Should -Invoke -CommandName Remove-AppxPackage -Times 1 -Exactly -ParameterFilter {
            $Package -eq "Example.Package.FullName"
        }
        Should -Invoke -CommandName Remove-WinUtilProvisionedAPPX -Times 1 -Exactly -ParameterFilter {
            $PackageList.Count -eq 1 -and $PackageList[0] -eq "Example.Package"
        }
        Should -Invoke -CommandName Step-WinUtilJob -Times 1 -Exactly -ParameterFilter {
            $Status -eq "Removing Example App (1/1)" -and $Percent -eq 0
        }
        Should -Invoke -CommandName Step-WinUtilJob -Times 1 -Exactly -ParameterFilter {
            $Status -eq "Removed Example App (1/1)" -and $Percent -eq 90
        }
        Should -Invoke -CommandName Step-WinUtilJob -Times 1 -Exactly -ParameterFilter {
            $Status -eq "Removing provisioned AppX packages" -and $Percent -eq 90
        }
    }

    It "deduplicates installed records and queries once for multiple selections" {
        $script:sync.selectedAppx.Add("WPFAppxExample")
        $script:sync.selectedAppx.Add("WPFAppxMicrosoft_WindowsNotepad")
        $script:sync.configs.appxHashtable = $script:apps
        Mock Get-AppxPackage {
            [pscustomobject]@{ Name = "Example.Package"; PackageFullName = "Example.Package.FullName" }
            [pscustomobject]@{ Name = "Example.Package"; PackageFullName = "Example.Package.FullName" }
            [pscustomobject]@{ Name = "Microsoft.WindowsNotepad"; PackageFullName = "Microsoft.WindowsNotepad.FullName" }
            [pscustomobject]@{ Name = "Unselected.Package"; PackageFullName = "Unselected.Package.FullName" }
        }

        Invoke-WPFAppxRemoval
        Should -Invoke -CommandName Get-AppxPackage -Times 0 -Exactly
        $jobParameters = $script:capturedAppxRemovalParameters
        & $script:capturedAppxRemovalScriptBlock @jobParameters

        Should -Invoke -CommandName Get-AppxPackage -Times 1 -Exactly
        Should -Invoke -CommandName Get-AppxPackage -Times 1 -Exactly -ParameterFilter { $AllUsers -and -not $Name }
        Should -Invoke -CommandName Remove-AppxPackage -Times 2 -Exactly
        Should -Invoke -CommandName Remove-AppxPackage -Times 1 -Exactly -ParameterFilter { $Package -eq "Example.Package.FullName" }
        Should -Invoke -CommandName Remove-AppxPackage -Times 1 -Exactly -ParameterFilter { $Package -eq "Microsoft.WindowsNotepad.FullName" }
    }

    It "reports inventory lookup failure before starting removals" {
        $script:sync.selectedAppx.Add("WPFAppxExample")
        $script:sync.configs.appxHashtable = $script:apps
        Mock Get-AppxPackage { throw "AppX lookup failed" }

        Invoke-WPFAppxRemoval
        $jobParameters = $script:capturedAppxRemovalParameters

        { & $script:capturedAppxRemovalScriptBlock @jobParameters } | Should -Throw '*AppX lookup failed*'
        Should -Invoke -CommandName Remove-AppxPackage -Times 0 -Exactly
        Should -Invoke -CommandName Remove-WinUtilProvisionedAPPX -Times 0 -Exactly
    }

    It "lets a removal failure surface so the job layer can handle it" {
        $script:sync.selectedAppx.Add("WPFAppxExample")
        $script:sync.configs.appxHashtable = $script:apps
        Mock Remove-WinUtilAPPX { throw "Removal failed" }

        Invoke-WPFAppxRemoval
        $jobParameters = $script:capturedAppxRemovalParameters

        { & $script:capturedAppxRemovalScriptBlock @jobParameters } | Should -Throw "Removal failed"
        Should -Invoke -CommandName Remove-WinUtilProvisionedAPPX -Times 0 -Exactly
    }

    It "lets a provisioned removal failure surface so the job layer can handle it" {
        $script:sync.selectedAppx.Add("WPFAppxExample")
        $script:sync.configs.appxHashtable = $script:apps
        Mock Remove-WinUtilProvisionedAPPX { throw "Provisioned removal failed" }

        Invoke-WPFAppxRemoval
        $jobParameters = $script:capturedAppxRemovalParameters

        { & $script:capturedAppxRemovalScriptBlock @jobParameters } | Should -Throw "Provisioned removal failed"
    }

    It "applies special cleanup for Xbox overlay, Notepad, and Teams selections" {
        foreach ($key in @("WPFAppxMicrosoft_XboxGamingOverlay", "WPFAppxMicrosoft_WindowsNotepad", "WPFAppxMSTeams")) {
            $script:sync.selectedAppx.Add($key)
        }
        $script:sync.configs.appxHashtable = $script:apps

        Invoke-WPFAppxRemoval
        $jobParameters = $script:capturedAppxRemovalParameters
        & $script:capturedAppxRemovalScriptBlock @jobParameters

        Should -Invoke -CommandName Stop-Process -Times 1 -Exactly -ParameterFilter {
            $Name -eq "GameBarFTServer" -and
                $Force -eq $true -and
                $Confirm -eq $false -and
                $ErrorAction -eq "SilentlyContinue"
        }
        Should -Invoke -CommandName Set-ItemProperty -Times 1 -Exactly -ParameterFilter {
            $Path -eq "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\GameDVR" -and
                $Name -eq "AppCaptureEnabled" -and
                $Value -eq 0
        }
        Should -Invoke -CommandName Stop-Process -Times 1 -Exactly -ParameterFilter {
            $Name -eq "dllhost" -and
                $Force -eq $true -and
                $Confirm -eq $false -and
                $ErrorAction -eq "SilentlyContinue"
        }
        Should -Invoke -CommandName Get-Package -Times 1 -Exactly -ParameterFilter {
            $Name -eq "Microsoft Teams*"
        }
        Should -Invoke -CommandName Uninstall-Package -Times 1 -Exactly -ParameterFilter {
            $InputObject.Name -eq "Microsoft Teams Meeting Add-in" -and $Force -eq $true
        }
        Should -Invoke -CommandName Remove-AppxPackage -Times 3 -Exactly
        Should -Invoke -CommandName Remove-WinUtilProvisionedAPPX -Times 1 -Exactly -ParameterFilter {
            $PackageList.Count -eq 3 -and
            $PackageList[0] -eq "Microsoft.XboxGamingOverlay" -and
            $PackageList[1] -eq "Microsoft.WindowsNotepad" -and
            $PackageList[2] -eq "MSTeams"
        }
    }
}
