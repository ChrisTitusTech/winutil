#===========================================================================
# Tests - System repair exit codes
#===========================================================================

BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path

    . (Join-Path $script:repoRoot "functions\public\Invoke-WPFSystemRepair.ps1")
    . (Join-Path $script:repoRoot "functions\private\Show-WinUtilMessage.ps1")

    function Step-WinUtilJob { param([string]$Status, [int]$Percent, [string]$State, [string]$Overlay, [switch]$Hide) }
    function Write-WinUtilLog { param($Message, $Level, $Component) }
}

Describe "Invoke-WPFSystemRepair chkdsk exit codes" {
    BeforeEach {
        Mock Write-WinUtilLog { }
        Mock Write-Warning { }
        Mock Step-WinUtilJob { }
    }

    It "runs CHKDSK, DISM, then SFC when each succeeds" {
        $script:repairCommands = [System.Collections.Generic.List[string]]::new()
        Mock Start-Process {
            $script:repairCommands.Add($ArgumentList[0])
            [pscustomobject]@{ ExitCode = 0 }
        }

        { Invoke-WPFSystemRepair } | Should -Not -Throw
        ($script:repairCommands -join ', ') | Should -Be '/c chkdsk /scan /perf, /c dism /online /cleanup-image /restorehealth, /c sfc /scannow'
    }

    It "treats chkdsk exit code 1 as success and says what it means" {
        Mock Start-Process {
            [pscustomobject]@{ ExitCode = $(if (($ArgumentList -join " ") -match "chkdsk") { 1 } else { 0 }) }
        }

        { Invoke-WPFSystemRepair } | Should -Not -Throw
        Should -Invoke -CommandName Write-Warning -ParameterFilter {
            $Message -like "*errors were found and fixed*"
        }
    }

    It "treats chkdsk exit code 2 as success and says what it means" {
        Mock Start-Process {
            [pscustomobject]@{ ExitCode = $(if (($ArgumentList -join " ") -match "chkdsk") { 2 } else { 0 }) }
        }

        { Invoke-WPFSystemRepair } | Should -Not -Throw
        Should -Invoke -CommandName Write-Warning -ParameterFilter {
            $Message -like "*cleanup was performed*"
        }
    }

    It "fails on chkdsk exit code 3, which an online scan cannot repair" {
        Mock Start-Process {
            [pscustomobject]@{ ExitCode = $(if (($ArgumentList -join " ") -match "chkdsk") { 3 } else { 0 }) }
        }

        { Invoke-WPFSystemRepair } | Should -Throw "*Checking the disk for errors failed with exit code 3*"
    }

    It "does not run the later steps once chkdsk has failed" {
        Mock Start-Process {
            [pscustomobject]@{ ExitCode = $(if (($ArgumentList -join " ") -match "chkdsk") { 3 } else { 0 }) }
        }

        { Invoke-WPFSystemRepair } | Should -Throw
        Should -Invoke -CommandName Start-Process -Times 1 -Exactly
    }
}

Describe "Invoke-WPFSystemRepair per step codes" {
    BeforeEach {
        Mock Write-WinUtilLog { }
        Mock Write-Warning { }
        Mock Step-WinUtilJob { }
    }

    It "defers SFC and explains how to finish when DISM requires a restart" {
        Mock Show-WinUtilMessage { }
        Mock Start-Process {
            [pscustomobject]@{ ExitCode = $(if (($ArgumentList -join " ") -match "dism") { 3010 } else { 0 }) }
        }

        { Invoke-WPFSystemRepair } | Should -Not -Throw
        Should -Invoke -CommandName Start-Process -Times 2 -Exactly
        Should -Invoke -CommandName Start-Process -Times 0 -Exactly -ParameterFilter {
            $ArgumentList -like '*sfc /scannow*'
        }
        Should -Invoke -CommandName Write-Warning -Times 1 -Exactly -ParameterFilter {
            $Message -like '*Restart Windows*' -and $Message -like '*sfc /scannow*'
        }
        Should -Invoke -CommandName Show-WinUtilMessage -Times 1 -Exactly -ParameterFilter {
            $Message -like '*Restart Windows*' -and $Message -like '*sfc /scannow*'
        }
    }

    It "reports a DISM failure and skips SFC" {
        Mock Start-Process {
            [pscustomobject]@{ ExitCode = $(if (($ArgumentList -join " ") -match "dism") { 87 } else { 0 }) }
        }

        { Invoke-WPFSystemRepair } | Should -Throw "*Repairing the Windows image failed with exit code 87*"
        Should -Invoke -CommandName Start-Process -Times 0 -Exactly -ParameterFilter {
            $ArgumentList -like '*sfc /scannow*'
        }
    }

    It "fails on 3010 from chkdsk, where it does not mean a pending restart" {
        Mock Start-Process {
            [pscustomobject]@{ ExitCode = $(if (($ArgumentList -join " ") -match "chkdsk") { 3010 } else { 0 }) }
        }

        { Invoke-WPFSystemRepair } | Should -Throw "*exit code 3010*"
    }

    It "fails on any non-zero from sfc, which has no success codes of its own" {
        Mock Start-Process {
            [pscustomobject]@{ ExitCode = $(if (($ArgumentList -join " ") -match "sfc") { 1 } else { 0 }) }
        }

        { Invoke-WPFSystemRepair } | Should -Throw "*Scanning protected system files failed with exit code 1*"
    }
}
