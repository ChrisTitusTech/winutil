#===========================================================================
# Tests - Package Selection and Package Managers
#===========================================================================

BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path

    . (Join-Path $script:repoRoot "functions\private\Get-WinUtilSelectedPackages.ps1")
    . (Join-Path $script:repoRoot "functions\private\Get-WinUtilLegacyWingetProductCode.ps1")
    . (Join-Path $script:repoRoot "functions\private\Test-WinUtilPackageManager.ps1")
    . (Join-Path $script:repoRoot "functions\private\Install-WinUtilProgramWinget.ps1")
    . (Join-Path $script:repoRoot "functions\private\Install-WinUtilProgramChoco.ps1")

    function Invoke-WPFUIThread { }
    function Write-WinUtilJobBanner {
        param([string]$Message, [string]$Level)
    }
    # The CLI path is what these tests cover; the module path is verified against real winget
    function Step-WinUtilJob { param([string]$Status, [int]$Percent, [string]$State, [string]$Overlay, [switch]$Hide) }
    function Write-WinUtilLog { }
    function winget { param([Parameter(ValueFromRemainingArguments = $true)]$Arguments) }
}

Describe "Get-WinUtilSelectedPackages" {
    BeforeEach {
        Mock Invoke-WPFUIThread { }
        Mock Get-WinUtilLegacyWingetProductCode { $null }
    }

    It "uses winget IDs when winget is preferred" {
        $packages = @(
            [pscustomobject]@{ winget = "Git.Git"; choco = "git" }
            [pscustomobject]@{ winget = "VideoLAN.VLC"; choco = "vlc" }
        )

        $result = Get-WinUtilSelectedPackages -PackageList $packages -Preference "Winget"

        (@($result["Winget"]) -join "|") | Should -Be "Git.Git|VideoLAN.VLC"
        @($result["Choco"]).Count | Should -Be 0
    }

    It "uses choco IDs and falls back to winget for na or missing choco IDs" {
        $packages = @(
            [pscustomobject]@{ winget = "Git.Git"; choco = "git" }
            [pscustomobject]@{ winget = "VideoLAN.VLC"; choco = "na" }
            [pscustomobject]@{ winget = "Mozilla.Firefox" }
        )

        $result = Get-WinUtilSelectedPackages -PackageList $packages -Preference "Choco"

        (@($result["Choco"]) -join "|") | Should -Be "git"
        (@($result["Winget"]) -join "|") | Should -Be "VideoLAN.VLC|Mozilla.Firefox"
    }

    It "splits multi-ID values on ';' so every ID is installed" {
        $packages = @(
            [pscustomobject]@{ winget = "GitHub.GitHubDesktop"; choco = "git;github-desktop" }
        )

        $result = Get-WinUtilSelectedPackages -PackageList $packages -Preference "Choco"

        (@($result["Choco"]) -join "|") | Should -Be "git|github-desktop"
    }

    It "does not uninstall an app dependency unless it was separately selected" {
        $desktop = [pscustomobject]@{ winget = "GitHub.GitHubDesktop"; choco = "git;github-desktop" }
        $git = [pscustomobject]@{ winget = "Git.Git"; choco = "git" }

        $desktopOnly = Get-WinUtilSelectedPackages -PackageList @($desktop) -Preference Choco -Action Uninstall
        @($desktopOnly.Choco) | Should -Be @('github-desktop')

        $both = Get-WinUtilSelectedPackages -PackageList @($desktop, $git) -Preference Choco -Action Uninstall
        @($both.Choco) | Should -Be @('github-desktop', 'git')
    }

    It "skips blank, na, and missing package IDs" {
        $packages = @(
            [pscustomobject]@{ winget = ""; choco = "" }
            [pscustomobject]@{ winget = "na"; choco = "na" }
            [pscustomobject]@{ choco = "only-choco" }
            [pscustomobject]@{ winget = "   " }
        )

        $result = Get-WinUtilSelectedPackages -PackageList $packages -Preference "Winget"

        @($result["Winget"]).Count | Should -Be 0
        @($result["Choco"]).Count | Should -Be 0
    }

    It "deduplicates package IDs" {
        $packages = @(
            [pscustomobject]@{ winget = "Git.Git"; choco = "git" }
            [pscustomobject]@{ winget = "Git.Git"; choco = "git" }
            [pscustomobject]@{ winget = "VideoLAN.VLC"; choco = "vlc" }
        )

        $result = Get-WinUtilSelectedPackages -PackageList $packages -Preference "Choco"

        (@($result["Choco"]) -join "|") | Should -Be "git|vlc"
        @($result["Winget"]).Count | Should -Be 0
    }

    It "returns exactly one object so the caller can index the split" {
        # A stray value on the output stream would make this an array, and every package list
        # would then read back empty.
        $result = @(Get-WinUtilSelectedPackages -PackageList @([pscustomobject]@{ winget = "Git.Git" }) -Preference "Winget")

        $result.Count | Should -Be 1
        (@($result[0]["Winget"]) -join "|") | Should -Be "Git.Git"
    }

    It "returns empty package lists for an empty selection" {
        $result = Get-WinUtilSelectedPackages -PackageList @() -Preference "Winget"

        @($result["Winget"]).Count | Should -Be 0
        @($result["Choco"]).Count | Should -Be 0
    }

    It "uninstalls the installed OpenCode registrations: <Installed>" -TestCases @(
        @{ Installed = 'Current'; Expected = @('Anomaly.OpenCode') }
        @{ Installed = 'Legacy'; Expected = @('SST.opencode') }
        @{ Installed = 'Both'; Expected = @('Anomaly.OpenCode') }
        @{ Installed = 'Portable'; Expected = @('SST.opencode_Microsoft.Winget.Source_8wekyb3d8bbwe') }
        @{ Installed = 'Neither'; Expected = @('Anomaly.OpenCode') }
    ) {
        param($Installed, $Expected)
        Mock winget {
            $id = $Arguments[2]
            $global:LASTEXITCODE = if (($id -eq 'Anomaly.OpenCode' -and $Installed -eq 'Both') -or
                ($id -eq 'Anomaly.OpenCode' -and $Installed -eq 'Current') -or
                ($id -eq 'SST.opencode' -and $Installed -eq 'Legacy') -or
                ($id -eq 'SST.opencode' -and $Arguments -notcontains '--exact')) { 0 } else { -1978335212 }
        }
        if ($Installed -eq 'Portable') { Mock Get-WinUtilLegacyWingetProductCode { 'SST.opencode_Microsoft.Winget.Source_8wekyb3d8bbwe' } }
        $package = [pscustomobject]@{ winget = 'Anomaly.OpenCode'; wingetLegacy = 'SST.opencode'; choco = 'opencode' }
        $result = Get-WinUtilSelectedPackages -PackageList @($package) -Preference Winget -Action Uninstall
        @($result.Winget) | Should -Be $Expected
        @($result.WingetExact) | Should -Be $Expected
        @($result.WingetProductCode).Count | Should -Be $(if ($Installed -eq 'Portable') { 1 } else { 0 })
        Should -Invoke winget -Times 1 -Exactly -ParameterFilter { $Arguments -contains 'Anomaly.OpenCode' -and $Arguments -contains '--exact' }
        Should -Invoke winget -Times 0 -Exactly -ParameterFilter { $Arguments -notcontains '--exact' }
    }

    It "never installs a legacy package ID" {
        Mock winget { throw 'Install should not query legacy registrations' }
        $package = [pscustomobject]@{ winget = 'Anomaly.OpenCode'; wingetLegacy = 'SST.opencode'; choco = 'na' }
        $result = Get-WinUtilSelectedPackages -PackageList @($package) -Preference Choco -Action Install
        @($result.Winget) | Should -Be @('Anomaly.OpenCode')
        Should -Invoke winget -Times 0 -Exactly
    }
}

Describe 'Get-WinUtilLegacyWingetProductCode' {
    It 'accepts only matching community-source portable metadata: <Valid>' -TestCases @(
        @{ Valid = $true; Package = 'SST.opencode'; Source = 'Microsoft.Winget.Source_8wekyb3d8bbwe'; Type = 'portable' }
        @{ Valid = $false; Package = 'SST.opencode.Other'; Source = 'Microsoft.Winget.Source_8wekyb3d8bbwe'; Type = 'portable' }
        @{ Valid = $false; Package = 'SST.opencode'; Source = 'Other.Source'; Type = 'portable' }
        @{ Valid = $false; Package = 'SST.opencode'; Source = 'Microsoft.Winget.Source_8wekyb3d8bbwe'; Type = 'exe' }
    ) {
        param($Valid, $Package, $Source, $Type)
        Mock Get-ItemProperty { [pscustomobject]@{ WinGetPackageIdentifier = $Package; WinGetSourceIdentifier = $Source; WinGetInstallerType = $Type } }
        $result = Get-WinUtilLegacyWingetProductCode -LegacyId SST.opencode
        if ($Valid) { $result | Should -Be 'SST.opencode_Microsoft.Winget.Source_8wekyb3d8bbwe' }
        else { $result | Should -BeNullOrEmpty }
        Should -Invoke Get-ItemProperty -Times 1 -Exactly -ParameterFilter { $LiteralPath -contains 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\SST.opencode_Microsoft.Winget.Source_8wekyb3d8bbwe' }
    }
}

Describe "Test-WinUtilPackageManager" {
    BeforeEach {
        Mock Write-WinUtilJobBanner { }
        Mock Write-Host { }
    }

    It "reports winget installed when the command exists" {
        Mock Get-Command {
            [pscustomobject]@{ Name = "winget" }
        } -ParameterFilter { $Name -eq "winget" -and $ErrorAction -eq "SilentlyContinue" }

        Test-WinUtilPackageManager -winget | Should -Be "installed"

        Should -Invoke -CommandName Get-Command -Times 1 -Exactly -ParameterFilter {
            $Name -eq "winget" -and $ErrorAction -eq "SilentlyContinue"
        }
        Should -Invoke -CommandName Write-WinUtilJobBanner -Times 0 -Exactly
        Should -Invoke -CommandName Write-Host -Times 0 -Exactly
    }

    It "reports choco not installed when the command is missing" {
        Mock Get-Command {
            $null
        } -ParameterFilter { $Name -eq "choco" -and $ErrorAction -eq "SilentlyContinue" }

        Test-WinUtilPackageManager -choco | Should -Be "not-installed"

        Should -Invoke -CommandName Get-Command -Times 1 -Exactly -ParameterFilter {
            $Name -eq "choco" -and $ErrorAction -eq "SilentlyContinue"
        }
        Should -Invoke -CommandName Write-WinUtilJobBanner -Times 0 -Exactly
    }

    It "requires both requested managers to be installed" -TestCases @(
        @{ WingetPresent = $true; ChocoPresent = $true; Expected = "installed" }
        @{ WingetPresent = $false; ChocoPresent = $true; Expected = "not-installed" }
        @{ WingetPresent = $true; ChocoPresent = $false; Expected = "not-installed" }
    ) {
        param($WingetPresent, $ChocoPresent, $Expected)
        Mock Get-Command { if ($WingetPresent) { [pscustomobject]@{ Name = "winget" } } } -ParameterFilter { $Name -eq "winget" }
        Mock Get-Command { if ($ChocoPresent) { [pscustomobject]@{ Name = "choco" } } } -ParameterFilter { $Name -eq "choco" }

        Test-WinUtilPackageManager -winget -choco | Should -Be $Expected
        Should -Invoke -CommandName Write-Host -Times 0 -Exactly
    }

    It "reports not installed when no manager is requested" {
        Test-WinUtilPackageManager | Should -Be "not-installed"
    }
}

Describe "Install-WinUtilProgramWinget" {
    BeforeEach {
        Mock Update-WinUtilPowerShellMSI { [pscustomobject]@{ Outcome = "NotInstalled" } }
        Mock Write-WinUtilLog { }
        Mock Start-Process { [pscustomobject]@{ ExitCode = 0 } }
    }

    It "starts winget with install arguments" {
        Install-WinUtilProgramWinget -Action Install -Programs @("Git.Git")

        Should -Invoke -CommandName Start-Process -Times 1 -Exactly -ParameterFilter {
            $FilePath -eq "winget" -and
                (@($ArgumentList) -join "|") -eq "install|--id|Git.Git|--accept-package-agreements|--accept-source-agreements|--source|winget|--silent" -and
                $NoNewWindow -eq $true -and
                $Wait -eq $true -and
                $PassThru -eq $true
        }
    }

    It "starts winget with uninstall arguments and msstore source when requested" {
        Install-WinUtilProgramWinget -Action Uninstall -Programs @("msstore:9NBLGGH4NNS1")

        Should -Invoke -CommandName Start-Process -Times 1 -Exactly -ParameterFilter {
            $FilePath -eq "winget" -and
                (@($ArgumentList) -join "|") -eq "uninstall|--id|9NBLGGH4NNS1|--source|msstore|--silent"
        }
    }

    It 'uses exact product-code filtering only when requested for uninstall' {
        Install-WinUtilProgramWinget -Action Uninstall -Programs @('SST.opencode_Microsoft.Winget.Source_8wekyb3d8bbwe') -ProductCode
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter {
            $ArgumentList -contains '--product-code' -and $ArgumentList -contains '--exact' -and $ArgumentList -notcontains '--id'
        }
        Install-WinUtilProgramWinget -Action Uninstall -Programs @('Anomaly.OpenCode') -Exact
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter {
            $ArgumentList -contains 'Anomaly.OpenCode' -and $ArgumentList -contains '--id' -and $ArgumentList -contains '--exact'
        }
    }

    It "upgrades every package through its configured source without parsing the output table" {
        Install-WinUtilProgramWinget -Action Upgrade -Programs @("all")

        Should -Invoke -CommandName Start-Process -Times 1 -Exactly -ParameterFilter {
            $FilePath -eq "winget" -and
                (@($ArgumentList) -join "|") -eq "upgrade|--all|--accept-package-agreements|--accept-source-agreements|--include-unknown|--silent"
        }
    }

    It "skips whitespace and na package IDs" {
        Install-WinUtilProgramWinget -Action Install -Programs @(" ", "na")

        Should -Invoke -CommandName Start-Process -Times 0 -Exactly
    }
}

Describe "Install-WinUtilProgramChoco" {
    BeforeAll {
        # choco is a native command, so it needs a function to stand in for it
        function choco { $global:LASTEXITCODE = 0 }
    }

    BeforeEach {
        Mock Write-WinUtilLog { }
        Mock Step-WinUtilJob { }
        Mock choco { $global:LASTEXITCODE = 0 }
    }

    It "calls choco once per package so a failure names the one that failed" {
        $results = @(Install-WinUtilProgramChoco -Action Install -Programs @("git", "vlc"))

        $results.Count | Should -Be 2
        $results[0].Package | Should -Be "git"
        $results[1].Package | Should -Be "vlc"
        Should -Invoke -CommandName choco -Times 2 -Exactly
    }

    It "passes the install verb and suppresses choco's own progress redraw" {
        Install-WinUtilProgramChoco -Action Install -Programs @("git")

        Should -Invoke -CommandName choco -Times 1 -Exactly -ParameterFilter {
            $args -contains "install" -and $args -contains "git" -and
                $args -contains "-y" -and $args -contains "--no-progress"
        }
    }

    It "passes the uninstall verb" {
        Install-WinUtilProgramChoco -Action Uninstall -Programs @("git")

        Should -Invoke -CommandName choco -Times 1 -Exactly -ParameterFilter {
            $args -contains "uninstall" -and $args -contains "git"
        }
    }

    It "upgrades rather than installing when asked to upgrade" {
        # choco install all -y would look for a package called "all"
        Install-WinUtilProgramChoco -Action Upgrade -Programs @("all")

        Should -Invoke -CommandName choco -Times 1 -Exactly -ParameterFilter {
            $args -contains "upgrade" -and $args -contains "all"
        }
    }

    It "moves the progress bar through the list" {
        Install-WinUtilProgramChoco -Action Install -Programs @("git", "vlc") -ProgressBase 0 -ProgressSpan 100

        Should -Invoke -CommandName Step-WinUtilJob -ParameterFilter { $Status -like "*git (1/2)*" }
        Should -Invoke -CommandName Step-WinUtilJob -ParameterFilter { $Status -like "*vlc (2/2)*" }
    }
}
