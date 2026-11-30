BeforeAll {
    . (Join-Path $PSScriptRoot '..\functions\private\New-WinUtilRestorePoint.ps1')
}

Describe 'New-WinUtilRestorePoint' {
    BeforeEach {
        $script:reads = 0
        Mock Get-CimInstance {
            [pscustomobject]@{ SequenceNumber = 1; Description = 'System Restore Point created by WinUtil' }
        }
        Mock Invoke-CimMethod { [pscustomobject]@{ ReturnValue = 0 } }
        Mock Start-Sleep { }
        Mock Write-Host { }
    }

    It 'waits until a new WinUtil point appears' {
        Mock Get-CimInstance {
            $script:reads++
            [pscustomobject]@{ SequenceNumber = 1; Description = 'System Restore Point created by WinUtil' }
            if ($script:reads -gt 1) {
                [pscustomobject]@{ SequenceNumber = 2; Description = 'Unrelated restore point' }
            }
            if ($script:reads -ge 4) {
                [pscustomobject]@{ SequenceNumber = 3; Description = 'System Restore Point created by WinUtil' }
            }
        }

        New-WinUtilRestorePoint

        Should -Invoke Invoke-CimMethod -Times 1 -Exactly -ParameterFilter {
            $Namespace -eq 'root\default' -and $ClassName -eq 'SystemRestore' -and
                $MethodName -eq 'CreateRestorePoint' -and $Arguments.RestorePointType -eq 12 -and $Arguments.EventType -eq 100
        }
        Should -Invoke Invoke-CimMethod -Times 0 -Exactly -ParameterFilter { $MethodName -eq 'Enable' }
        Should -Invoke Start-Sleep -Times 2 -Exactly
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -like '*#3*' }
    }

    It 'enables System Restore when there are no existing points' {
        Mock Get-CimInstance {
            $script:reads++
            if ($script:reads -gt 1) {
                [pscustomobject]@{ SequenceNumber = 1; Description = 'System Restore Point created by WinUtil' }
            }
        }

        New-WinUtilRestorePoint

        Should -Invoke Invoke-CimMethod -Times 1 -Exactly -ParameterFilter {
            $MethodName -eq 'Enable' -and $Arguments.Drive -eq "$env:SystemDrive\"
        }
    }

    It 'reports a failure when the provider returns an error' {
        Mock Invoke-CimMethod { [pscustomobject]@{ ReturnValue = 1058 } }

        { New-WinUtilRestorePoint } | Should -Throw '*1058*'
        Should -Invoke Write-Host -Times 0 -Exactly
    }

    It 'does not report success for an existing point with the same description' {
        { New-WinUtilRestorePoint } | Should -Throw '*did not appear*'
        Should -Invoke Write-Host -Times 0 -Exactly
    }
}
