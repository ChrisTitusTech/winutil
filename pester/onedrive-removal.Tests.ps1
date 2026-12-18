BeforeAll {
    $tweaks = Get-Content (Join-Path $PSScriptRoot '..\config\tweaks.json') -Raw | ConvertFrom-Json
    $invokeText = $tweaks.WPFTweaksRemoveOneDrive.InvokeScript -join "`n"
    # Intercept the persistent environment write; filesystem fixtures stay in TestDrive.
    $invokeText = $invokeText.Replace("[Environment]::SetEnvironmentVariable('OneDrive', `$null, 'User')", 'Clear-TestOneDriveEnvironment')
    $script:removeOneDrive = [scriptblock]::Create($invokeText)
    function icacls {
        param($Target, $Operation, $Principal)
        throw "icacls must be mocked: $Target $Operation $Principal"
    }
    function Clear-TestOneDriveEnvironment {
        throw 'The persistent environment write must be mocked.'
    }
    $script:realTestPath = Get-Command Test-Path -CommandType Cmdlet
}

Describe 'OneDrive removal' {
    BeforeEach {
        $script:savedOneDrive = $Env:OneDrive
        $script:savedLocalAppData = $Env:LocalAppData
        $script:savedProgramData = $Env:ProgramData
        $script:savedSystemRoot = $Env:SystemRoot
        $script:savedExitCode = $global:LASTEXITCODE
        $script:fixtureRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $script:oneDrivePath = Join-Path $script:fixtureRoot 'OneDrive'
        $Env:OneDrive = $script:oneDrivePath
        $Env:LocalAppData = Join-Path $script:fixtureRoot 'LocalAppData'
        $Env:ProgramData = Join-Path $script:fixtureRoot 'ProgramData'
        $Env:SystemRoot = Join-Path $script:fixtureRoot 'Windows'
        $script:systemSetup = Join-Path $Env:SystemRoot 'System32\OneDriveSetup.exe'
        New-Item -ItemType File -Path $script:systemSetup -Force | Out-Null
        $script:aclOperations = [System.Collections.Generic.List[string]]::new()
        $script:originalAcl = [System.Security.AccessControl.DirectorySecurity]::new()
        Mock Get-Acl { $script:originalAcl }
        Mock Set-Acl {
            if ($LiteralPath -eq $script:oneDrivePath) {
                $script:aclOperations.Add('restore')
            }
        }
        Mock icacls {
            $script:aclOperations.Add($Operation)
            $global:LASTEXITCODE = 0
        }
        Mock Start-Process { }
        $script:explorer = [System.Diagnostics.Process]::new()
        $script:explorer | Add-Member -MemberType NoteProperty -Name ProcessName -Value 'Explorer' -Force
        Mock Get-Process { $script:explorer }
        Mock Stop-Process { }
        Mock Test-Path { & $script:realTestPath @PesterBoundParameters }
        Mock Test-Path { $true } -ParameterFilter { $LiteralPath -eq 'HKLM:\SYSTEM\CurrentControlSet\Services\OneSyncSvc' }
        Mock Set-Service { }
        Mock Remove-Item { }
        Mock Clear-TestOneDriveEnvironment { }
        Mock Write-Host { }
    }

    AfterEach {
        $Env:OneDrive = $script:savedOneDrive
        $Env:LocalAppData = $script:savedLocalAppData
        $Env:ProgramData = $script:savedProgramData
        $Env:SystemRoot = $script:savedSystemRoot
        $global:LASTEXITCODE = $script:savedExitCode
    }

    It 'skips an empty or absent folder path but still uninstalls' -TestCases @(
        @{ EmptyPath = $true }, @{ EmptyPath = $false }
    ) {
        param($EmptyPath)
        if ($EmptyPath) { $Env:OneDrive = '' }
        & $script:removeOneDrive
        Should -Invoke icacls -Times 0 -Exactly
        Should -Invoke Get-Acl -Times 0 -Exactly
        Should -Invoke Set-Acl -Times 0 -Exactly
        Should -Invoke Clear-TestOneDriveEnvironment -Times 0 -Exactly
        Should -Invoke Remove-Item -Times 0 -Exactly
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $ArgumentList -eq '/uninstall' -and $Wait }
        Should -Invoke Set-Service -Times 1 -Exactly -ParameterFilter { $Name -eq 'OneSyncSvc' -and $StartupType -eq 'Disabled' }
        Should -Invoke Stop-Process -Times 1 -Exactly -ParameterFilter { $InputObject -eq $script:explorer }
    }

    It 'protects an existing folder during uninstall and deletes it only when empty' {
        New-Item -ItemType Directory -Path $script:oneDrivePath -Force | Out-Null
        Mock Start-Process { $script:aclOperations.ToArray() | Should -Be @('/deny') }
        & $script:removeOneDrive
        $script:aclOperations.ToArray() | Should -Be @('/deny', 'restore')
        Should -Invoke Set-Acl -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq $script:oneDrivePath -and $AclObject -eq $script:originalAcl }
        Test-Path -LiteralPath $script:oneDrivePath | Should -BeFalse
        Should -Invoke Clear-TestOneDriveEnvironment -Times 1 -Exactly
    }

    It 'preserves a OneDrive folder containing only hidden files' {
        New-Item -ItemType Directory -Path $script:oneDrivePath -Force | Out-Null
        $hiddenFile = New-Item -ItemType File -Path (Join-Path $script:oneDrivePath 'notes.txt')
        $hiddenFile.Attributes = $hiddenFile.Attributes -bor [System.IO.FileAttributes]::Hidden
        & $script:removeOneDrive
        Test-Path -LiteralPath $hiddenFile.FullName | Should -BeTrue
        Should -Invoke Clear-TestOneDriveEnvironment -Times 0 -Exactly
    }

    It 'refuses to delete files added after the emptiness check' {
        New-Item -ItemType Directory -Path $script:oneDrivePath -Force | Out-Null
        Mock Get-ChildItem {
            New-Item -ItemType File -Path (Join-Path $script:oneDrivePath 'new-file.txt') | Out-Null
        } -ParameterFilter { $LiteralPath -eq $script:oneDrivePath }
        { & $script:removeOneDrive } | Should -Throw
        Test-Path -LiteralPath (Join-Path $script:oneDrivePath 'new-file.txt') | Should -BeTrue
        Should -Invoke Clear-TestOneDriveEnvironment -Times 0 -Exactly
    }

    It 'stops only a running FileCoAuth process and still stops Explorer' {
        $script:fileCoAuth = [System.Diagnostics.Process]::new()
        $script:fileCoAuth | Add-Member -MemberType NoteProperty -Name ProcessName -Value 'FileCoAuth' -Force
        Mock Get-Process { $script:fileCoAuth; $script:explorer }
        & $script:removeOneDrive
        Should -Invoke Stop-Process -Times 1 -Exactly -ParameterFilter { $InputObject -eq $script:fileCoAuth }
        Should -Invoke Stop-Process -Times 1 -Exactly -ParameterFilter { $InputObject -eq $script:explorer }
    }

    It 'continues cleanup when Explorer is not running' {
        Mock Get-Process { }
        New-Item -ItemType Directory -Path $script:oneDrivePath -Force | Out-Null
        & $script:removeOneDrive
        Should -Invoke Stop-Process -Times 0 -Exactly
        Test-Path -LiteralPath $script:oneDrivePath | Should -BeFalse
        Should -Invoke Clear-TestOneDriveEnvironment -Times 1 -Exactly
        Should -Invoke Set-Service -Times 1 -Exactly -ParameterFilter { $Name -eq 'OneSyncSvc' }
    }

    It 'restores permissions and reports a <ProcessName> stop failure' -TestCases @(
        @{ ProcessName = 'Explorer' }, @{ ProcessName = 'FileCoAuth' }
    ) {
        param($ProcessName)
        $script:explorer | Add-Member -MemberType NoteProperty -Name ProcessName -Value $ProcessName -Force
        New-Item -ItemType Directory -Path $script:oneDrivePath -Force | Out-Null
        Mock Stop-Process { throw 'Process stop denied' }
        { & $script:removeOneDrive } | Should -Throw '*Process stop denied*'
        $script:aclOperations.ToArray() | Should -Be @('/deny', 'restore')
        Test-Path -LiteralPath $script:oneDrivePath | Should -BeTrue
        Should -Invoke Clear-TestOneDriveEnvironment -Times 0 -Exactly
    }

    It 'cleans up only optional directories that exist' {
        $leftoverPath = Join-Path $Env:LocalAppData 'Microsoft\OneDrive'
        New-Item -ItemType Directory -Path $leftoverPath -Force | Out-Null
        & $script:removeOneDrive
        Should -Invoke Remove-Item -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq $leftoverPath -and $Recurse -and $Force }
    }

    It 'restores permissions and reports a failed uninstall' {
        New-Item -ItemType Directory -Path $script:oneDrivePath -Force | Out-Null
        Mock Start-Process { throw 'Uninstaller failed' }
        { & $script:removeOneDrive } | Should -Throw '*Uninstaller failed*'
        $script:aclOperations.ToArray() | Should -Be @('/deny', 'restore')
        Test-Path -LiteralPath $script:oneDrivePath | Should -BeTrue
        Should -Invoke Clear-TestOneDriveEnvironment -Times 0 -Exactly
    }

    It 'restores permissions and reports a leftover cleanup error' {
        New-Item -ItemType Directory -Path $script:oneDrivePath -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $Env:LocalAppData 'Microsoft\OneDrive') -Force | Out-Null
        Mock Remove-Item { throw 'Cleanup access denied' }
        { & $script:removeOneDrive } | Should -Throw '*Cleanup access denied*'
        $script:aclOperations.ToArray() | Should -Be @('/deny', 'restore')
        Should -Invoke Clear-TestOneDriveEnvironment -Times 0 -Exactly
    }

    It 'reports an ACL failure before attempting uninstall' {
        New-Item -ItemType Directory -Path $script:oneDrivePath -Force | Out-Null
        Mock icacls { $global:LASTEXITCODE = 5 }
        { & $script:removeOneDrive } | Should -Throw '*Unable to protect*'
        Should -Invoke Set-Acl -Times 1 -Exactly
        Should -Invoke Start-Process -Times 0 -Exactly
    }

    It 'reports a permission restoration failure and keeps the folder' {
        New-Item -ItemType Directory -Path $script:oneDrivePath -Force | Out-Null
        Mock Set-Acl { throw 'ACL restoration failed' }
        { & $script:removeOneDrive } | Should -Throw '*ACL restoration failed*'
        Test-Path -LiteralPath $script:oneDrivePath | Should -BeTrue
        Should -Invoke Clear-TestOneDriveEnvironment -Times 0 -Exactly
    }

    It 'does not interpret a failed folder enumeration as an empty folder' {
        New-Item -ItemType Directory -Path $script:oneDrivePath -Force | Out-Null
        Mock Get-ChildItem { throw 'Enumeration access denied' } -ParameterFilter { $LiteralPath -eq $script:oneDrivePath }
        { & $script:removeOneDrive } | Should -Throw '*Enumeration access denied*'
        Test-Path -LiteralPath $script:oneDrivePath | Should -BeTrue
        Should -Invoke Clear-TestOneDriveEnvironment -Times 0 -Exactly
    }

    It 'stages and runs the newest Microsoft-signed per-user versioned OneDriveSetup.exe from an admin-only temp directory' {
        [System.IO.File]::Delete($script:systemSetup)
        $older = Join-Path $Env:LocalAppData 'Microsoft\OneDrive\25.10.0.1\OneDriveSetup.exe'
        $newer = Join-Path $Env:LocalAppData 'Microsoft\OneDrive\26.213.1101.0009\OneDriveSetup.exe'
        New-Item -ItemType File -Path $older -Force | Out-Null
        New-Item -ItemType File -Path $newer -Force | Out-Null
        Set-Content -LiteralPath $older -Value 'older'
        Set-Content -LiteralPath $newer -Value 'newer'
        $script:stagingSteps = [System.Collections.Generic.List[string]]::new()
        $script:hardenedDir = $null
        $script:verifiedPath = $null
        $script:launchedPath = $null
        $script:launchedContent = $null
        Mock Set-Acl {
            $script:hardenedDir = $LiteralPath
            $script:stagingSteps.Add('set-acl')
            (Test-Path -LiteralPath (Join-Path $LiteralPath 'OneDriveSetup.exe')) | Should -BeFalse
        }
        Mock Get-AuthenticodeSignature {
            $script:verifiedPath = $LiteralPath
            $script:stagingSteps.Add('verify')
            [pscustomobject]@{
                Status = 'Valid'
                SignerCertificate = [pscustomobject]@{
                    Subject = 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
                }
            }
        }
        Mock Start-Process {
            $script:launchedPath = $FilePath
            $script:stagingSteps.Add('start-process')
            $script:launchedContent = Get-Content -LiteralPath $FilePath -Raw
        }
        & $script:removeOneDrive
        $script:stagingSteps.ToArray() | Should -Be @('set-acl', 'verify', 'start-process')
        $script:hardenedDir.StartsWith((Join-Path $Env:SystemRoot 'Temp\WinUtil_OneDriveSetup_'), [System.StringComparison]::OrdinalIgnoreCase) | Should -BeTrue
        $expectedStagedPath = Join-Path $script:hardenedDir 'OneDriveSetup.exe'
        $script:verifiedPath | Should -Be $expectedStagedPath
        $script:launchedPath | Should -Be $expectedStagedPath
        Should -Invoke Set-Acl -Times 1 -Exactly -ParameterFilter {
            $LiteralPath -eq $script:hardenedDir -and
            $AclObject.GetSecurityDescriptorSddlForm('Access') -eq 'D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)'
        }
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter {
            $FilePath -eq $expectedStagedPath -and
            $ArgumentList -eq '/uninstall' -and
            $Wait
        }
        $script:launchedContent.Trim() | Should -Be 'newer'
        Test-Path -LiteralPath $script:hardenedDir | Should -BeFalse
    }

    It 'cleans up the staging directory and skips uninstall when hardening the staging ACL fails' {
        [System.IO.File]::Delete($script:systemSetup)
        $candidate = Join-Path $Env:LocalAppData 'Microsoft\OneDrive\26.213.1101.0009\OneDriveSetup.exe'
        New-Item -ItemType File -Path $candidate -Force | Out-Null
        Mock Set-Acl { throw 'Staging ACL failed' }
        Mock Get-AuthenticodeSignature { throw 'Signature check should not run after ACL failure' }
        { & $script:removeOneDrive } | Should -Throw '*Staging ACL failed*'
        Should -Invoke Get-AuthenticodeSignature -Times 0 -Exactly
        Should -Invoke Start-Process -Times 0 -Exactly
        @(Get-ChildItem -LiteralPath (Join-Path $Env:SystemRoot 'Temp') -Filter 'WinUtil_OneDriveSetup_*' -ErrorAction SilentlyContinue).Count | Should -Be 0
    }

    It 'falls back to an older Microsoft-signed per-user OneDriveSetup.exe when copying the newest candidate fails' {
        [System.IO.File]::Delete($script:systemSetup)
        $older = Join-Path $Env:LocalAppData 'Microsoft\OneDrive\25.10.0.1\OneDriveSetup.exe'
        $newer = Join-Path $Env:LocalAppData 'Microsoft\OneDrive\26.213.1101.0009\OneDriveSetup.exe'
        New-Item -ItemType File -Path $older -Force | Out-Null
        New-Item -ItemType File -Path $newer -Force | Out-Null
        Set-Content -LiteralPath $older -Value 'older-copy-ok'
        $script:realCopyItem = Get-Command Copy-Item -CommandType Cmdlet
        $script:launchedContent = $null
        Mock Write-Warning { }
        Mock Copy-Item { & $script:realCopyItem @PesterBoundParameters }
        Mock Copy-Item { throw 'Candidate file is locked' } -ParameterFilter { $LiteralPath -eq $newer }
        Mock Get-AuthenticodeSignature {
            [pscustomobject]@{
                Status = 'Valid'
                SignerCertificate = [pscustomobject]@{
                    Subject = 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
                }
            }
        }
        Mock Start-Process {
            $script:launchedContent = Get-Content -LiteralPath $FilePath -Raw
        }
        & $script:removeOneDrive
        $script:launchedContent.Trim() | Should -Be 'older-copy-ok'
        Should -Invoke Start-Process -Times 1 -Exactly
        @(Get-ChildItem -LiteralPath (Join-Path $Env:SystemRoot 'Temp') -Filter 'WinUtil_OneDriveSetup_*' -ErrorAction SilentlyContinue).Count | Should -Be 0
    }

    It 'skips an unsigned per-user OneDriveSetup.exe without running or deleting files' {
        [System.IO.File]::Delete($script:systemSetup)
        $unsigned = Join-Path $Env:LocalAppData 'Microsoft\OneDrive\26.213.1101.0009\OneDriveSetup.exe'
        New-Item -ItemType File -Path $unsigned -Force | Out-Null
        Mock Get-AuthenticodeSignature {
            [pscustomobject]@{
                Status = 'NotSigned'
                SignerCertificate = $null
            }
        }
        & $script:removeOneDrive
        Should -Invoke Get-AuthenticodeSignature -Times 1 -Exactly -ParameterFilter { $LiteralPath -like "$Env:SystemRoot\Temp\WinUtil_OneDriveSetup_*\OneDriveSetup.exe" }
        Should -Invoke Start-Process -Times 0 -Exactly
        Should -Invoke Remove-Item -Times 0 -Exactly
        Should -Invoke Set-Service -Times 1 -Exactly -ParameterFilter { $Name -eq 'OneSyncSvc' -and $StartupType -eq 'Disabled' }
        @(Get-ChildItem -LiteralPath (Join-Path $Env:SystemRoot 'Temp') -Filter 'WinUtil_OneDriveSetup_*' -ErrorAction SilentlyContinue).Count | Should -Be 0
    }

    It 'skips a per-user OneDriveSetup.exe signed by a non-Microsoft certificate' {
        [System.IO.File]::Delete($script:systemSetup)
        $untrusted = Join-Path $Env:LocalAppData 'Microsoft\OneDrive\26.213.1101.0009\OneDriveSetup.exe'
        New-Item -ItemType File -Path $untrusted -Force | Out-Null
        Mock Get-AuthenticodeSignature {
            [pscustomobject]@{
                Status = 'Valid'
                SignerCertificate = [pscustomobject]@{
                    Subject = 'CN=Microsoft Malware Research'
                }
            }
        }
        & $script:removeOneDrive
        Should -Invoke Get-AuthenticodeSignature -Times 1 -Exactly -ParameterFilter { $LiteralPath -like "$Env:SystemRoot\Temp\WinUtil_OneDriveSetup_*\OneDriveSetup.exe" }
        Should -Invoke Start-Process -Times 0 -Exactly
        Should -Invoke Remove-Item -Times 0 -Exactly
        Should -Invoke Set-Service -Times 1 -Exactly -ParameterFilter { $Name -eq 'OneSyncSvc' -and $StartupType -eq 'Disabled' }
        @(Get-ChildItem -LiteralPath (Join-Path $Env:SystemRoot 'Temp') -Filter 'WinUtil_OneDriveSetup_*' -ErrorAction SilentlyContinue).Count | Should -Be 0
    }

    It 'falls back to an older Microsoft-signed per-user OneDriveSetup.exe when a newer directory is unsigned' {
        [System.IO.File]::Delete($script:systemSetup)
        $older = Join-Path $Env:LocalAppData 'Microsoft\OneDrive\25.10.0.1\OneDriveSetup.exe'
        $newer = Join-Path $Env:LocalAppData 'Microsoft\OneDrive\26.213.1101.0009\OneDriveSetup.exe'
        New-Item -ItemType File -Path $older -Force | Out-Null
        New-Item -ItemType File -Path $newer -Force | Out-Null
        Set-Content -LiteralPath $older -Value 'older-signed'
        Set-Content -LiteralPath $newer -Value 'newer-unsigned'
        $script:launchedContent = $null
        Mock Get-AuthenticodeSignature {
            if ((Get-Content -LiteralPath $LiteralPath -Raw).Trim() -eq 'older-signed') {
                return [pscustomobject]@{
                    Status = 'Valid'
                    SignerCertificate = [pscustomobject]@{
                        Subject = 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
                    }
                }
            }
            [pscustomobject]@{
                Status = 'NotSigned'
                SignerCertificate = $null
            }
        }
        Mock Start-Process {
            $script:launchedContent = Get-Content -LiteralPath $FilePath -Raw
        }
        & $script:removeOneDrive
        Should -Invoke Get-AuthenticodeSignature -Times 2 -Exactly -ParameterFilter { $LiteralPath -like "$Env:SystemRoot\Temp\WinUtil_OneDriveSetup_*\OneDriveSetup.exe" }
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter {
            $FilePath -like "$Env:SystemRoot\Temp\WinUtil_OneDriveSetup_*\OneDriveSetup.exe" -and
            $ArgumentList -eq '/uninstall' -and
            $Wait
        }
        $script:launchedContent.Trim() | Should -Be 'older-signed'
        @(Get-ChildItem -LiteralPath (Join-Path $Env:SystemRoot 'Temp') -Filter 'WinUtil_OneDriveSetup_*' -ErrorAction SilentlyContinue).Count | Should -Be 0
    }

    It 'skips the uninstaller and leftover cleanup cleanly when no OneDriveSetup.exe is present' {
        [System.IO.File]::Delete($script:systemSetup)
        $clientDir = Join-Path $Env:LocalAppData 'Microsoft\OneDrive'
        New-Item -ItemType File -Path (Join-Path $clientDir 'OneDrive.exe') -Force | Out-Null
        New-Item -ItemType Directory -Path $script:oneDrivePath -Force | Out-Null
        & $script:removeOneDrive
        Should -Invoke Start-Process -Times 0 -Exactly
        Should -Invoke icacls -Times 0 -Exactly
        Should -Invoke Get-Acl -Times 0 -Exactly
        Should -Invoke Set-Acl -Times 0 -Exactly
        Should -Invoke Stop-Process -Times 0 -Exactly
        Should -Invoke Remove-Item -Times 0 -Exactly
        Should -Invoke Clear-TestOneDriveEnvironment -Times 0 -Exactly
        Test-Path -LiteralPath $script:oneDrivePath | Should -BeTrue
        Should -Invoke Set-Service -Times 1 -Exactly -ParameterFilter { $Name -eq 'OneSyncSvc' -and $StartupType -eq 'Disabled' }
    }
}
