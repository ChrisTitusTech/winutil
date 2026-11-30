BeforeAll {
    $tweaks = Get-Content (Join-Path $PSScriptRoot '..\config\tweaks.json') -Raw | ConvertFrom-Json
    $script:windowsAI = [scriptblock]::Create($tweaks.WPFTweaksWindowsAI.InvokeScript -join "`n")
    . (Join-Path $PSScriptRoot '..\functions\private\Invoke-WinUtilScript.ps1')

    function winget { throw 'winget must be mocked.' }
    function Get-AppxPackage {
        param($Name, [switch]$AllUsers)
        throw "Get-AppxPackage must be mocked: $Name $AllUsers"
    }
    function Remove-AppxPackage {
        param($Package, [switch]$AllUsers)
        throw "Remove-AppxPackage must be mocked: $Package $AllUsers"
    }
    function Get-LocalUser {
        param($Name)
        throw "Get-LocalUser must be mocked: $Name"
    }
    function Disable-WindowsOptionalFeature {
        [CmdletBinding()]
        param($FeatureName, [switch]$Online, [switch]$NoRestart)
        throw "Disable-WindowsOptionalFeature must be mocked: $FeatureName $Online $NoRestart"
    }
    function Write-WinUtilLog {
        param($Message, $Component, $Level)
        throw "Write-WinUtilLog must be mocked: $Message $Component $Level"
    }
}

Describe 'Windows AI Recall feature change' {
    BeforeEach {
        $script:savedExitCode = $global:LASTEXITCODE
        Mock Get-AppxPackage { }
        Mock Get-LocalUser { [pscustomobject]@{ Sid = [pscustomobject]@{ Value = 'S-1-5-21-1234' } } }
        Mock New-Item { }
        Mock Remove-AppxPackage { }
        Mock Set-Service { }
        Mock winget { $global:LASTEXITCODE = 1 }
        Mock Disable-WindowsOptionalFeature { [pscustomobject]@{ RestartNeeded = $false } }
        Mock Write-Host { }
        Mock Write-Warning { }
        Mock Write-WinUtilLog { }
    }

    AfterEach { $global:LASTEXITCODE = $script:savedExitCode }

    It 'disables only Recall in the running OS without restarting' {
        $output = & $script:windowsAI

        $output | Should -BeNullOrEmpty
        Should -Invoke Disable-WindowsOptionalFeature -Times 1 -Exactly -ParameterFilter {
            $FeatureName -eq 'Recall' -and $Online -and $NoRestart -and $ErrorAction -eq 'Stop'
        }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq 'Windows AI Disabled' }
    }

    It 'keeps DISM warnings visible without treating them as failures' {
        Mock Disable-WindowsOptionalFeature {
            Write-Warning 'Restart is suppressed because NoRestart is specified.'
        }

        { & $script:windowsAI } | Should -Not -Throw

        Should -Invoke Write-Warning -Times 1 -Exactly -ParameterFilter { $Message -like '*Restart is suppressed*' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq 'Windows AI Disabled' }
    }

    It 'reports a DISM failure with details and no success message' {
        Mock Disable-WindowsOptionalFeature { throw 'Class not registered' }

        { & $script:windowsAI } | Should -Throw '*Failed to disable Recall: Class not registered*'
        Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -eq 'Windows AI Disabled' }
    }

    It 'reports a DISM failure through the existing tweak logging wrapper' {
        Mock Disable-WindowsOptionalFeature { throw 'DISM failed' }

        Invoke-WinUtilScript -Name 'WPFTweaksWindowsAI' -ScriptBlock $script:windowsAI

        Should -Invoke Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'ERROR' -and $Message -like '*Failed to disable Recall*DISM failed*'
        }
        Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -eq 'Windows AI Disabled' }
    }
}
