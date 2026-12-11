BeforeAll {
    $tweaks = Get-Content (Join-Path $PSScriptRoot '..\config\tweaks.json') -Raw | ConvertFrom-Json
    $script:windowsAI = [scriptblock]::Create($tweaks.WPFTweaksWindowsAI.InvokeScript -join "`n")
    $commandAssignment = $script:windowsAI.Ast.Find({
        param($node)
        $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
        $node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
        $node.Left.VariablePath.UserPath -eq 'RecallCommand'
    }, $true)
    $script:recallCommand = $commandAssignment.Right.Expression.ScriptBlock.GetScriptBlock()
    . (Join-Path $PSScriptRoot '..\functions\private\Invoke-WinUtilScript.ps1')

    function powershell.exe {
        param([switch]$NoProfile, [switch]$NonInteractive, [scriptblock]$Command)
        throw "powershell.exe must be mocked: $NoProfile $NonInteractive $Command"
    }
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

Describe 'Windows AI Recall host workaround' {
    BeforeEach {
        $script:savedExitCode = $global:LASTEXITCODE
        Mock Get-AppxPackage { }
        Mock New-Item { }
        Mock Remove-AppxPackage { }
        Mock Set-Service { }
        Mock winget { $global:LASTEXITCODE = 1 }
        Mock powershell.exe { $global:LASTEXITCODE = 0 }
        Mock Disable-WindowsOptionalFeature { [pscustomobject]@{ RestartNeeded = $false } }
        Mock Write-Host { }
        Mock Write-Warning { }
        Mock Write-WinUtilLog { }
    }

    AfterEach { $global:LASTEXITCODE = $script:savedExitCode }

    It 'runs Recall through a noninteractive Windows PowerShell process' {
        & $script:windowsAI

        Should -Invoke powershell.exe -Times 1 -Exactly -ParameterFilter {
            $NoProfile -and $NonInteractive -and $Command -is [scriptblock]
        }
        Should -Invoke Disable-WindowsOptionalFeature -Times 0 -Exactly
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq 'Windows AI Disabled' }
    }

    It 'marks the CoreAI package end of life for the SID of the running account' {
        $script:coreAI = 'MicrosoftWindows.Client.CoreAI_1000.26100.1.0_x64__cw5n1h2txyewy'
        Mock Get-AppxPackage { [pscustomobject]@{ PackageFullName = $script:coreAI } } -ParameterFilter {
            $Name -eq 'MicrosoftWindows.Client.CoreAI'
        }
        $script:endOfLife = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\EndOfLife\' +
            [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value + '\' + $script:coreAI

        & $script:windowsAI

        # Get-LocalUser is left unmocked: it only knows local accounts, and its stub throws
        Should -Invoke New-Item -Times 1 -Exactly -ParameterFilter { $Path -eq $script:endOfLife }
        Should -Invoke Remove-AppxPackage -Times 1 -Exactly -ParameterFilter { $Package -eq $script:coreAI }
    }

    It 'disables only Recall in the running OS without restarting' {
        $output = & $script:recallCommand

        $output | Should -BeNullOrEmpty
        Should -Invoke Disable-WindowsOptionalFeature -Times 1 -Exactly -ParameterFilter {
            $FeatureName -eq 'Recall' -and $Online -and $NoRestart -and $ErrorAction -eq 'Stop'
        }
    }

    It 'lets a DISM failure stop the child command' {
        Mock Disable-WindowsOptionalFeature { throw 'DISM failed' }

        { & $script:recallCommand } | Should -Throw '*DISM failed*'
    }

    It 'keeps a successful child warning visible without treating it as failure' {
        Mock powershell.exe {
            $global:LASTEXITCODE = 0
            'WARNING: Restart is suppressed because NoRestart is specified.'
        }

        { & $script:windowsAI } | Should -Not -Throw

        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '*Restart is suppressed*' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq 'Windows AI Disabled' }
    }

    It 'reports a failed child exit with details and no success message' {
        Mock powershell.exe {
            $global:LASTEXITCODE = 1
            'Class not registered'
        }

        { & $script:windowsAI } | Should -Throw '*Failed to disable Recall (exit code 1): Class not registered*'
        Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -eq 'Windows AI Disabled' }
    }

    It 'reports the child failure through the existing tweak logging wrapper' {
        Mock powershell.exe {
            $global:LASTEXITCODE = 1
            'DISM failed'
        }

        Invoke-WinUtilScript -Name 'WPFTweaksWindowsAI' -ScriptBlock $script:windowsAI

        Should -Invoke Write-WinUtilLog -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'ERROR' -and $Message -like '*Failed to disable Recall*DISM failed*'
        }
        Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -eq 'Windows AI Disabled' }
    }
}
