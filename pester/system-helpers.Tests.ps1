#===========================================================================
# Tests - System Helper Functions
#===========================================================================

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path

BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
    . (Join-Path $script:repoRoot "functions\private\Invoke-WinUtilCurrentSystem.ps1")
    . (Join-Path $script:repoRoot "functions\private\Test-WinUtilPackageManager.ps1")
    . (Join-Path $script:repoRoot "functions\private\Set-WinUtilRegistry.ps1")
    . (Join-Path $script:repoRoot "functions\private\Set-WinUtilService.ps1")
    . (Join-Path $script:repoRoot "functions\public\Invoke-WPFPanelAutologin.ps1")
    . (Join-Path $script:repoRoot "functions\private\Invoke-WinUtilInstallPSProfile.ps1")

    function winget {
        param([Parameter(ValueFromRemainingArguments = $true)]$Arguments)
    }
    function choco {
        param([Parameter(ValueFromRemainingArguments = $true)]$Arguments)
    }
    # The CLI path is what these tests cover; the module path is verified against real winget
    function Step-WinUtilJob { param([string]$Status, [int]$Percent, [string]$State, [string]$Overlay, [switch]$Hide) }
    function Write-WinUtilLog { param($Message, $Level, $Component, [switch]$Detail) }
}

Describe "Invoke-WPFPanelAutologin" {
    BeforeEach {
        $script:sync = [Hashtable]::Synchronized(@{ winutildir = $TestDrive })
        Mock Invoke-WebRequest { }
        Mock Start-Process { }
    }

    It "uses the shared WinUtil data directory from a worker runspace" {
        Invoke-WPFPanelAutologin

        $expectedPath = Join-Path $TestDrive "autologin.exe"
        Should -Invoke -CommandName Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $OutFile -eq $expectedPath }
        Should -Invoke -CommandName Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq $expectedPath }
    }
}

Describe "Get-WinUtilPowerShell7Path" {
    It "returns a single path when multiple pwsh applications exist on PATH" {
        $firstPath = "C:\Users\Test\AppData\Local\Microsoft\WindowsApps\Microsoft.PowerShell_8wekyb3d8bbwe\pwsh.exe"
        $secondPath = "C:\Users\Test\AppData\Local\Microsoft\WindowsApps\pwsh.exe"
        Mock Get-Command {
            @(
                [pscustomobject]@{ Source = $firstPath }
                [pscustomobject]@{ Source = $secondPath }
            )
        } -ParameterFilter { $Name -eq "pwsh" }

        $result = Get-WinUtilPowerShell7Path
        $result | Should -BeOfType [string]
        $result | Should -Be $firstPath
    }

    It "finds a new standard install even before the current process PATH refreshes" {
        $expectedPath = "$env:ProgramFiles\PowerShell\7\pwsh.exe"
        Mock Get-Command { $null } -ParameterFilter { $Name -eq "pwsh" }
        Mock Test-Path { $LiteralPath -eq $expectedPath }

        Get-WinUtilPowerShell7Path | Should -Be $expectedPath
    }

    It "is also used by profile removal so a stale process PATH is supported" {
        $source = Get-Content (Join-Path $script:repoRoot "functions\private\Invoke-WinUtilUninstallPSProfile.ps1") -Raw

        $source | Should -Match '\$pwshPath = Get-WinUtilPowerShell7Path'
        $source | Should -Match '& \$pwshPath -NoProfile'
        $source | Should -Not -Match 'Get-Command pwsh'
    }

    It "runs profile setup with -ExecutionPolicy Bypass" {
        $source = Get-Content (Join-Path $script:repoRoot "functions\private\Invoke-WinUtilInstallPSProfile.ps1") -Raw

        $source | Should -Match '-ExecutionPolicy Bypass -Command'
        $source | Should -Match 'Set-WinUtilPowerShell7ExecutionPolicy -PwshPath \$pwshPath'
    }
}

Describe "Set-WinUtilPowerShell7ExecutionPolicy" {
    BeforeAll {
        function Test-IsPersistentScopeQuery {
            param([object[]]$PassedArguments)
            $encodedIndex = [Array]::IndexOf($PassedArguments, "-EncodedCommand")
            if ($encodedIndex -lt 0 -or ($encodedIndex + 1) -ge $PassedArguments.Count) {
                return $false
            }
            $decoded = [System.Text.Encoding]::Unicode.GetString([Convert]::FromBase64String([string]$PassedArguments[$encodedIndex + 1]))
            return ($decoded -match 'Get-ExecutionPolicy -Scope') -and
                ($decoded -match 'MachinePolicy') -and
                ($decoded -match 'UserPolicy') -and
                ($decoded -match 'CurrentUser') -and
                ($decoded -match 'LocalMachine')
        }
    }

    It "updates CurrentUser to RemoteSigned when persistent scopes are Undefined (even under inherited Process Bypass)" {
        $script:invocations = @()
        function Test-MockPwsh {
            param([Parameter(ValueFromRemainingArguments = $true)]$PassedArguments)
            $script:invocations += ($PassedArguments -join " ")
            $global:LASTEXITCODE = 0
            if (($PassedArguments -join " ") -match 'Set-ExecutionPolicy') {
                return "RemoteSigned"
            }
            if (-not (Test-IsPersistentScopeQuery -PassedArguments $PassedArguments)) {
                throw "Unexpected scope query: $($PassedArguments -join ' ')"
            }
            return @(
                "MachinePolicy=Undefined",
                "UserPolicy=Undefined",
                "CurrentUser=Undefined",
                "LocalMachine=Undefined"
            )
        }

        Set-WinUtilPowerShell7ExecutionPolicy -PwshPath "Test-MockPwsh"

        $script:invocations.Count | Should -Be 2
        $script:invocations[1] | Should -Match 'Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force'
    }

    It "leaves execution policy unchanged when local scripts are already allowed" {
        $script:invocations = @()
        function Test-MockPwsh {
            param([Parameter(ValueFromRemainingArguments = $true)]$PassedArguments)
            $script:invocations += ($PassedArguments -join " ")
            $global:LASTEXITCODE = 0
            if (-not (Test-IsPersistentScopeQuery -PassedArguments $PassedArguments)) {
                throw "Unexpected scope query: $($PassedArguments -join ' ')"
            }
            return @(
                "MachinePolicy=Undefined",
                "UserPolicy=Undefined",
                "CurrentUser=Undefined",
                "LocalMachine=RemoteSigned"
            )
        }

        Set-WinUtilPowerShell7ExecutionPolicy -PwshPath "Test-MockPwsh"

        $script:invocations.Count | Should -Be 1
    }

    It "preserves an explicitly configured AllSigned policy and logs a warning" {
        Mock Write-WinUtilLog { }
        $script:invocations = @()
        function Test-MockPwsh {
            param([Parameter(ValueFromRemainingArguments = $true)]$PassedArguments)
            $script:invocations += ($PassedArguments -join " ")
            $global:LASTEXITCODE = 0
            if (-not (Test-IsPersistentScopeQuery -PassedArguments $PassedArguments)) {
                throw "Unexpected scope query: $($PassedArguments -join ' ')"
            }
            return @(
                "MachinePolicy=Undefined",
                "UserPolicy=Undefined",
                "CurrentUser=AllSigned",
                "LocalMachine=Undefined"
            )
        }

        Set-WinUtilPowerShell7ExecutionPolicy -PwshPath "Test-MockPwsh"

        $script:invocations.Count | Should -Be 1
        Should -Invoke Write-WinUtilLog -Times 1 -ParameterFilter { $Level -eq "WARN" -and $Message -match "AllSigned" }
    }

    It "does not try to override a restrictive Group Policy scope and logs a warning" {
        Mock Write-WinUtilLog { }
        $script:invocations = @()
        function Test-MockPwsh {
            param([Parameter(ValueFromRemainingArguments = $true)]$PassedArguments)
            $script:invocations += ($PassedArguments -join " ")
            $global:LASTEXITCODE = 0
            if (-not (Test-IsPersistentScopeQuery -PassedArguments $PassedArguments)) {
                throw "Unexpected scope query: $($PassedArguments -join ' ')"
            }
            return @(
                "MachinePolicy=Restricted",
                "UserPolicy=Undefined",
                "CurrentUser=Undefined",
                "LocalMachine=Undefined"
            )
        }

        Set-WinUtilPowerShell7ExecutionPolicy -PwshPath "Test-MockPwsh"

        $script:invocations.Count | Should -Be 1
        Should -Invoke Write-WinUtilLog -Times 1 -ParameterFilter { $Level -eq "WARN" -and $Message -match "MachinePolicy" }
    }

    It "warns instead of throwing when policy cannot be updated even with exit code 0" {
        Mock Write-WinUtilLog { }
        function Test-MockPwsh {
            param([Parameter(ValueFromRemainingArguments = $true)]$PassedArguments)
            $global:LASTEXITCODE = 0
            if (($PassedArguments -join " ") -match 'Set-ExecutionPolicy') {
                return "Restricted"
            }
            if (-not (Test-IsPersistentScopeQuery -PassedArguments $PassedArguments)) {
                throw "Unexpected scope query: $($PassedArguments -join ' ')"
            }
            return @(
                "MachinePolicy=Undefined",
                "UserPolicy=Undefined",
                "CurrentUser=Undefined",
                "LocalMachine=Restricted"
            )
        }

        { Set-WinUtilPowerShell7ExecutionPolicy -PwshPath "Test-MockPwsh" } | Should -Not -Throw
        Should -Invoke Write-WinUtilLog -Times 1 -ParameterFilter { $Level -eq "WARN" -and $Message -match "Restricted" }
    }

    It "warns and skips policy updates when persistent scopes cannot be parsed" {
        Mock Write-WinUtilLog { }
        $script:invocations = @()
        function Test-MockPwsh {
            param([Parameter(ValueFromRemainingArguments = $true)]$PassedArguments)
            $script:invocations += ($PassedArguments -join " ")
            $global:LASTEXITCODE = 0
            if (-not (Test-IsPersistentScopeQuery -PassedArguments $PassedArguments)) {
                throw "Unexpected scope query: $($PassedArguments -join ' ')"
            }
            return @("CurrentUser=Undefined")
        }

        Set-WinUtilPowerShell7ExecutionPolicy -PwshPath "Test-MockPwsh"

        $script:invocations.Count | Should -Be 1
        Should -Invoke Write-WinUtilLog -Times 1 -ParameterFilter { $Level -eq "WARN" -and $Message -match "Could not parse all" }
    }
}

Describe "Invoke-WinUtilCurrentSystem installed apps" {
    BeforeEach {
        $script:sync = [Hashtable]::Synchronized(@{
            configs = [pscustomobject]@{
                applicationsHashtable = @{
                    WPFInstallGit = [pscustomobject]@{ winget = "Git.Git"; choco = "git" }
                    WPFInstallChatGPT = [pscustomobject]@{ winget = "msstore:9NT1R1C2HH7J"; choco = "na" }
                    WPFInstallMissing = [pscustomobject]@{ winget = "Git"; choco = "missing" }
                }
            }
        })

        Mock winget {
            $global:LASTEXITCODE = 0
            $script:wingetArguments = @($Arguments)
            @(
                "Name  Id  Version  Source",
                "--------------------------------",
                "Git  Git.Git  2.0  winget",
                "ChatGPT  9NT1R1C2HH7J  1.0  msstore"
            )
        }
        Mock choco {
            $script:chocoArguments = @($Arguments)
            @("Chocolatey v2", "git 2.0", "2 packages installed.")
        }
    }

    AfterEach {
        Remove-Variable -Name sync -Scope Script -ErrorAction SilentlyContinue
        Remove-Variable -Name wingetArguments -Scope Script -ErrorAction SilentlyContinue
        Remove-Variable -Name chocoArguments -Scope Script -ErrorAction SilentlyContinue
    }

    It "matches single standard and Microsoft Store package IDs" {
        $result = @(Invoke-WinUtilCurrentSystem -CheckBox "winget")

        $result | Should -HaveCount 2
        $result | Should -Contain "WPFInstallGit"
        $result | Should -Contain "WPFInstallChatGPT"
        $result | Should -Not -Contain "WPFInstallMissing"
        Should -Invoke -CommandName winget -Times 1 -Exactly
        $script:wingetArguments | Should -Be @("list", "--accept-source-agreements", "--disable-interactivity")
    }

    It "matches a package whose name is the widest in the winget list" {
        Mock winget {
            $global:LASTEXITCODE = 0
            @(
                "Name                                                         Id                           Version       Source",
                "--------------------------------------------------------------------------------------------------------------",
                "Microsoft Visual C++ v14 Redistributable (x64) - 14.51.36247 Microsoft.VCRedist.2015+.x64 14.51.36247.0 winget",
                "Git                                                          Git.Git                      2.0           winget"
            )
        }
        $script:sync.configs.applicationsHashtable["WPFInstallvc2015_64"] = [pscustomobject]@{ winget = "Microsoft.VCRedist.2015+.x64"; choco = "vcredist2015" }

        $result = @(Invoke-WinUtilCurrentSystem -CheckBox "winget")

        $result | Should -HaveCount 2
        $result | Should -Contain "WPFInstallvc2015_64"
        $result | Should -Contain "WPFInstallGit"
        $result | Should -Not -Contain "WPFInstallMissing"
    }

    It "matches the widest ID when its version has only one preceding space (<Mode>)" -TestCases @(
        @{ Mode = "winget" }
        @{ Mode = "choco" }
    ) {
        param($Mode)
        Mock winget {
            $global:LASTEXITCODE = 0
            @(
                "Name     Id           Version Source",
                "------------------------------------",
                "Git      Git.Git      2.0     winget",
                "ChatGPT  9NT1R1C2HH7J 1.0     msstore"
            )
        }

        $result = @(Invoke-WinUtilCurrentSystem -CheckBox $Mode)

        $result | Should -HaveCount 2
        $result | Should -Contain "WPFInstallGit"
        $result | Should -Contain "WPFInstallChatGPT"
        $result | Should -Not -Contain "WPFInstallMissing"
        Should -Invoke -CommandName winget -Times 1 -Exactly
    }

    It "matches IDs only in the Id column, not inside a package name" {
        Mock winget {
            $global:LASTEXITCODE = 0
            # "a" plus 16 combining accents is 17 characters but one column, which puts Git.Git at the Id column offset
            $accentedName = "a" + ([string][char]0x0301 * 16) + " Git.Git"
            @(
                "Name              Id         Version Source",
                "-------------------------------------------",
                "Some Git.Git Tool Other.Tool 1.0     winget",
                "$accentedName         Third.Tool 1.0     winget"
            )
        }
        $script:sync.configs.applicationsHashtable["WPFInstallOther"] = [pscustomobject]@{ winget = "Other.Tool"; choco = "na" }

        $result = @(Invoke-WinUtilCurrentSystem -CheckBox "winget")

        $result | Should -Be @("WPFInstallOther")
    }

    It "checks every candidate row and emits each matching catalog key once in catalog order" {
        $script:sync.configs.applicationsHashtable = [ordered]@{
            WPFInstallEditor = @{ winget = "Dependency;Notepad++.Notepad++" }
            WPFInstallPrefix = @{ winget = "Git" }
            WPFInstallGit = @{ winget = "Git.Git" }
            WPFInstallAlias = @{ winget = "GiT.GiT" }
        }
        Mock winget {
            $global:LASTEXITCODE = 0
            @(
                "Git.Git Tools  Other.App  1.0",
                "Git  git.git  2.0",
                "Git  Git.Git  2.1",
                "Editor  Notepad++.Notepad++"
            )
        }

        @(Invoke-WinUtilCurrentSystem -CheckBox "winget") | Should -Be @("WPFInstallEditor", "WPFInstallGit", "WPFInstallAlias")
    }

    It "requires padding on both sides when the ID is off the header column" {
        Mock winget {
            $global:LASTEXITCODE = 0
            @(
                "Name     Id           Version",
                "-----------------------------",
                "Short Git.Git  2.0",
                "Shifted name  Git.Git 2.0",
                "Store  9NT1R1C2HH7J  1.0"
            )
        }

        @(Invoke-WinUtilCurrentSystem -CheckBox "winget") | Should -Be @("WPFInstallChatGPT")
    }

    It "fails promptly when Winget cannot list applications" {
        Mock winget {
            $global:LASTEXITCODE = 1
            "winget failed"
        }

        { Invoke-WinUtilCurrentSystem -CheckBox "winget" } | Should -Throw "winget list failed with exit code 1."
    }

    It "matches the primary Chocolatey package ID in one list call" {
        $result = @(Invoke-WinUtilCurrentSystem -CheckBox "choco")

        $result | Should -Be @("WPFInstallGit", "WPFInstallChatGPT")
        Should -Invoke -CommandName choco -Times 1 -Exactly
        $script:chocoArguments | Should -Be @("list")
    }

    It "checks WinGet only for apps that Chocolatey mode installs through WinGet" {
        $apps = $script:sync.configs.applicationsHashtable
        $apps["WPFInstallVLC"] = [pscustomobject]@{ winget = "VideoLAN.VLC"; choco = "vlc" }
        $apps["WPFInstallNoChoco"] = [pscustomobject]@{ winget = "No.Choco"; choco = "" }
        $apps["WPFInstallAbsent"] = [pscustomobject]@{ winget = "Absent.App"; choco = "na" }
        $apps["WPFInstallNoSource"] = [pscustomobject]@{ winget = "na"; choco = "na" }
        $apps["WPFInstallNoChocoField"] = [pscustomobject]@{ winget = "No.Field" }
        Mock winget {
            $global:LASTEXITCODE = 0
            @(
                "Name  Id  Version  Source",
                "--------------------------------",
                "Git  Git.Git  2.0  winget",
                "ChatGPT  9NT1R1C2HH7J  1.0  msstore",
                "VLC  VideoLAN.VLC  3.0  winget",
                "No Choco  No.Choco  1.0  winget",
                "No Field  No.Field  1.0  winget"
            )
        }

        $result = @(Invoke-WinUtilCurrentSystem -CheckBox "choco")

        $result | Should -HaveCount 4
        $result | Should -Contain "WPFInstallGit"
        $result | Should -Contain "WPFInstallChatGPT"
        $result | Should -Contain "WPFInstallNoChoco"
        $result | Should -Contain "WPFInstallNoChocoField"
        Should -Invoke -CommandName choco -Times 1 -Exactly
        Should -Invoke -CommandName winget -Times 1 -Exactly
    }

    It "keeps Chocolatey results when WinGet cannot list applications" {
        Mock winget {
            $global:LASTEXITCODE = 1
            "winget failed"
        }
        Mock Write-Warning { }

        $result = @(Invoke-WinUtilCurrentSystem -CheckBox "choco")

        $result | Should -Be @("WPFInstallGit")
        Should -Invoke -CommandName Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like "*WinGet*exit code 1*" }
    }

    It "does not run WinGet in Chocolatey mode when no app needs it" {
        $script:sync.configs.applicationsHashtable.Remove("WPFInstallChatGPT")
        $script:sync.configs.applicationsHashtable["WPFInstallNoSource"] = [pscustomobject]@{ winget = "na"; choco = "na" }

        $result = @(Invoke-WinUtilCurrentSystem -CheckBox "choco")

        $result | Should -Be @("WPFInstallGit")
        Should -Invoke -CommandName winget -Times 0 -Exactly
    }

    It "skips the WinGet check in Chocolatey mode when WinGet is not installed" {
        Mock Test-WinUtilPackageManager { "not-installed" } -ParameterFilter { $winget }

        $result = @(Invoke-WinUtilCurrentSystem -CheckBox "choco")

        $result | Should -Be @("WPFInstallGit")
        Should -Invoke -CommandName winget -Times 0 -Exactly
    }
}

Describe "Invoke-WinUtilCurrentSystem service tweaks" {
    BeforeEach {
        $script:sync = [Hashtable]::Synchronized(@{
            configs = @{
                tweaks = [pscustomobject]@{
                    WPFServiceTweak = [pscustomobject]@{
                        service = @([pscustomobject]@{ Name = "OptionalService"; StartupType = "Disabled" })
                    }
                }
            }
        })
        Mock Test-Path { $true }
        Mock Get-Service { $null }
    }

    AfterEach {
        Remove-Variable -Name sync -Scope Script -ErrorAction SilentlyContinue
    }

    It "tolerates a missing optional service during UI detection" {
        @(Invoke-WinUtilCurrentSystem -CheckBox "tweaks") | Should -Be @("WPFServiceTweak")
    }

    It "marks a missing service as a mismatch during strict report collection" {
        @(Invoke-WinUtilCurrentSystem -CheckBox "tweaks" -StopOnReadError).Count | Should -Be 0
    }

    It "marks a tweak applied when its service startup type matches" {
        Mock Get-Service { [pscustomobject]@{ StartType = "Disabled" } }
        @(Invoke-WinUtilCurrentSystem -CheckBox "tweaks") | Should -Be @("WPFServiceTweak")
    }
}

Describe "Set-WinUtilRegistry" {
    BeforeEach {
        $script:testPathResults = @{}

        Mock Write-Host { }
        Mock Write-Warning { }
        Mock Write-WinUtilLog { }
        Mock Test-Path {
            param([string]$Path)

            if ($script:testPathResults.ContainsKey($Path)) {
                return $script:testPathResults[$Path]
            }

            throw "Unexpected Test-Path call: $Path"
        }
        Mock New-PSDrive { }
        Mock New-Item { }
        Mock Set-ItemProperty { }
        Mock Remove-ItemProperty { }
        # A value exists unless a test throws the provider's error for a missing key or value
        Mock Get-ItemProperty { }
    }

    AfterEach {
        Remove-Variable -Name absentLookupError -Scope Script -ErrorAction SilentlyContinue
    }

    It "creates a missing registry path before setting a value" {
        $registryPath = "HKCU:\Software\WinUtilTest"
        $script:testPathResults["HKU:\"] = $true
        $script:testPathResults[$registryPath] = $false

        Set-WinUtilRegistry -Path $registryPath -Name "Enabled" -Type "DWord" -Value "1"

        Should -Invoke -CommandName New-PSDrive -Times 0 -Exactly
        Should -Invoke -CommandName New-Item -Times 1 -Exactly -ParameterFilter {
            $Path -eq $registryPath -and $Force -eq $true -and $ErrorAction -eq "Stop"
        }
        Should -Invoke -CommandName Set-ItemProperty -Times 1 -Exactly -ParameterFilter {
            $Path -eq $registryPath -and
                $Name -eq "Enabled" -and
                $Type -eq "DWord" -and
                $Value -eq "1" -and
                $Force -eq $true -and
                $ErrorAction -eq "Stop"
        }
        Should -Invoke -CommandName Remove-ItemProperty -Times 0 -Exactly
    }

    It "creates the HKU PSDrive when it is missing" {
        $registryPath = "HKCU:\Software\WinUtilTest"
        $script:testPathResults["HKU:\"] = $false
        $script:testPathResults[$registryPath] = $true

        Set-WinUtilRegistry -Path $registryPath -Name "Enabled" -Type "DWord" -Value "1"

        Should -Invoke -CommandName New-PSDrive -Times 1 -Exactly -ParameterFilter {
            $PSProvider -eq "Registry" -and
                $Name -eq "HKU" -and
                $Root -eq "HKEY_USERS"
        }
        Should -Invoke -CommandName New-Item -Times 0 -Exactly
        Should -Invoke -CommandName Set-ItemProperty -Times 1 -Exactly -ParameterFilter {
            $Path -eq $registryPath -and $Name -eq "Enabled" -and $Type -eq "DWord" -and $Value -eq "1"
        }
    }

    It "removes a registry value when requested" {
        $registryPath = "HKLM:\Software\WinUtilTest"
        $script:testPathResults["HKU:\"] = $true
        $script:testPathResults[$registryPath] = $true
        Mock Get-ItemProperty { [pscustomobject]@{ ObsoleteValue = "old" } } -ParameterFilter {
            $Path -eq $registryPath -and $Name -eq "ObsoleteValue"
        }

        Set-WinUtilRegistry -Path $registryPath -Name "ObsoleteValue" -Type "String" -Value "<RemoveEntry>"

        Should -Invoke -CommandName Set-ItemProperty -Times 0 -Exactly
        Should -Invoke -CommandName Remove-ItemProperty -Times 1 -Exactly -ParameterFilter {
            $Path -eq $registryPath -and
                $Name -eq "ObsoleteValue" -and
                $Force -eq $true -and
                $ErrorAction -eq "Stop"
        }
    }

    It "treats a missing <Reason> as a value that is already removed" -ForEach @(
        @{ Reason = "value"; LookupError = [System.Management.Automation.PSArgumentException]::new("Property MissingValue does not exist at path HKEY_CURRENT_USER\Software\WinUtilTest.") }
        @{ Reason = "key"; LookupError = [System.Management.Automation.ItemNotFoundException]::new("Cannot find path 'HKCU:\Software\WinUtilTest' because it does not exist.") }
    ) {
        # Remove-ItemProperty on a missing value raises PSArgumentException, which the generic
        # catch logged as an error, so undoing a tweak that was never applied failed (#5145).
        # Only the HKU check is expected: the path must not be created just to remove nothing.
        $registryPath = "HKCU:\Software\WinUtilTest"
        $script:testPathResults["HKU:\"] = $true
        $script:absentLookupError = $LookupError
        Mock Get-ItemProperty { throw $script:absentLookupError }

        Set-WinUtilRegistry -Path $registryPath -Name "MissingValue" -Type "DWord" -Value "<RemoveEntry>"

        Should -Invoke -CommandName Get-ItemProperty -Times 1 -Exactly -ParameterFilter {
            $Path -eq $registryPath -and $Name -eq "MissingValue" -and $ErrorAction -eq "Stop"
        }
        Should -Invoke -CommandName New-Item -Times 0 -Exactly
        Should -Invoke -CommandName Remove-ItemProperty -Times 0 -Exactly
        Should -Invoke -CommandName Write-Warning -Times 0 -Exactly
        Should -Invoke -CommandName Write-WinUtilLog -Times 0 -Exactly -ParameterFilter { $Level -eq "ERROR" }
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter { $Message -like "*already absent*" }
    }

    It "reports a lookup failure instead of treating the value as absent" {
        # Access denied is not "nothing to remove": the existing handlers must see it
        $registryPath = "HKLM:\SECURITY\WinUtilTest"
        $script:testPathResults["HKU:\"] = $true
        Mock Get-ItemProperty { throw [System.UnauthorizedAccessException]::new("Requested registry access is not allowed.") }

        Set-WinUtilRegistry -Path $registryPath -Name "Protected" -Type "DWord" -Value "<RemoveEntry>"

        Should -Invoke -CommandName New-Item -Times 0 -Exactly
        Should -Invoke -CommandName Remove-ItemProperty -Times 0 -Exactly
        Should -Invoke -CommandName Write-WinUtilLog -Times 0 -Exactly -ParameterFilter { $Message -like "*already absent*" }
        Should -Invoke -CommandName Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq "ERROR" -and $Message -like "Unauthorized while changing $registryPath\Protected*"
        }
        Should -Invoke -CommandName Write-Warning -Times 1 -Exactly
    }

}

Describe "Set-WinUtilService" {
    BeforeEach {
        Mock Write-Host { }
        Mock Write-Warning { }
        Mock Write-WinUtilLog { }
        Mock Get-Service { }
        Mock Set-Service { }
    }

    It "sets the startup type for an existing service" {
        Mock Get-Service {
            [pscustomobject]@{
                Name = "DiagTrack"
                StartType = "Automatic"
            }
        } -ParameterFilter { $Name -eq "DiagTrack" -and $ErrorAction -eq "Stop" }

        Set-WinUtilService -Name "DiagTrack" -StartupType "Disabled"

        Should -Invoke -CommandName Get-Service -Times 1 -Exactly -ParameterFilter {
            $Name -eq "DiagTrack" -and $ErrorAction -eq "Stop"
        }
        Should -Invoke -CommandName Set-Service -Times 1 -Exactly -ParameterFilter {
            $StartupType -eq "Disabled" -and $ErrorAction -eq "Stop"
        }
    }

    It "does not change a service that already has the requested startup type" {
        Mock Get-Service {
            [pscustomobject]@{
                Name = "DiagTrack"
                StartType = "Disabled"
            }
        } -ParameterFilter { $Name -eq "DiagTrack" -and $ErrorAction -eq "Stop" }

        Set-WinUtilService -Name "DiagTrack" -StartupType "Disabled"

        Should -Invoke -CommandName Get-Service -Times 1 -Exactly
        Should -Invoke -CommandName Set-Service -Times 0 -Exactly
    }

    It "does not call Set-Service when the service is missing" {
        Mock Get-Service {
            $exception = [Microsoft.PowerShell.Commands.ServiceCommandException]::new("Cannot find any service with service name '$Name'.")
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                $exception,
                "NoServiceFoundForGivenName,Microsoft.PowerShell.Commands.GetServiceCommand",
                [System.Management.Automation.ErrorCategory]::ObjectNotFound,
                $Name
            )
            throw $errorRecord
        } -ParameterFilter { $Name -eq "MissingService" -and $ErrorAction -eq "Stop" }

        Set-WinUtilService -Name "MissingService" -StartupType "Disabled"

        Should -Invoke -CommandName Get-Service -Times 1 -Exactly -ParameterFilter {
            $Name -eq "MissingService" -and $ErrorAction -eq "Stop"
        }
        Should -Invoke -CommandName Set-Service -Times 0 -Exactly
        Should -Invoke -CommandName Write-Warning -Times 1 -Exactly -ParameterFilter {
            $Message -eq "Service MissingService was not found."
        }
    }
}
