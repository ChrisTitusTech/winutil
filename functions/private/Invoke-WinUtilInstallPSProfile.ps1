function Get-WinUtilPowerShell7Path {
    $command = Get-Command pwsh -CommandType Application -ErrorAction SilentlyContinue |
        Where-Object { $_.Source } |
        Select-Object -First 1
    if ($command) { return [string]$command.Source }

    $candidates = @(
        "$env:ProgramFiles\PowerShell\7\pwsh.exe"
    )
    if ($env:ProgramW6432 -and $env:ProgramW6432 -ne $env:ProgramFiles) {
        $candidates += "$env:ProgramW6432\PowerShell\7\pwsh.exe"
    }
    $candidates += "$env:LOCALAPPDATA\Microsoft\WindowsApps\pwsh.exe"

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }

    return $null
}

function Set-WinUtilPowerShell7ExecutionPolicy {
    param(
        [Parameter(Mandatory)]
        [string]$PwshPath
    )

    $policy = (& $PwshPath -NoProfile -NonInteractive -Command '(Get-ExecutionPolicy).ToString()' 2>$null | Select-Object -First 1)
    if ([string]::IsNullOrWhiteSpace($policy)) {
        return
    }

    $policy = $policy.Trim()
    if ($policy -notin @("Restricted", "AllSigned", "Undefined")) {
        return
    }

    $result = & $PwshPath -NoProfile -NonInteractive -Command "Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force" 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-WinUtilLog -Level "WARN" -Component "Feature" -Message "PowerShell 7 execution policy is '$policy' and could not be updated to RemoteSigned; the profile may not load until execution policy allows local scripts. $($result -join ' ')"
        return
    }

    Write-WinUtilLog -Component "Feature" -Message "Updated PowerShell 7 CurrentUser execution policy from $policy to RemoteSigned so the profile can load."
}

function Invoke-WinUtilInstallPSProfile {
    <#
    .SYNOPSIS
        Installs the CTT PowerShell profile

    .DESCRIPTION
        The profile targets PowerShell 7, so its setup script has to run under pwsh rather than
        the runspace this job is on. It runs as a child process with its output captured, so the
        job log records what happened instead of it scrolling past in a terminal nobody kept.
    #>

    # setup.ps1 also uses winget for Oh My Posh and zoxide, so ensure it is available even when
    # PowerShell 7 is already installed.
    Install-WinUtilWinget

    $pwshPath = Get-WinUtilPowerShell7Path
    if (-not $pwshPath) {
        Step-WinUtilJob -Status "Installing PowerShell 7" -State "Indeterminate"
        Write-WinUtilLog -Component "Feature" -Message "PowerShell 7 not found, installing it first."

        Install-WinUtilProgramWinget -Action Install -Programs @("Microsoft.PowerShell") | Out-Null

        # WinGet updates the persisted PATH, not this already-running process. Resolve the
        # standard install locations as well as the current PATH before deciding it failed.
        $pwshPath = Get-WinUtilPowerShell7Path
        if (-not $pwshPath) {
            throw "PowerShell 7 could not be installed, so the profile cannot be set up."
        }
    }

    Step-WinUtilJob -Status "Running the profile setup" -State "Indeterminate"

    $setupUrl = "https://github.com/ChrisTitusTech/powershell-profile/raw/main/setup.ps1"
    # Stop in the child, so a setup failure is a nonzero exit rather than a logged error and a
    # exit code of zero. Bypass execution policy for the child so fresh Windows installs
    # (default Restricted) can load Archive and PowerShellGet modules during setup.
    $output = & $pwshPath -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$ErrorActionPreference = 'Stop'; irm '$setupUrl' | iex" 2>&1
    $exitCode = $LASTEXITCODE

    $failures = 0
    foreach ($line in @($output)) {
        if ($line -is [System.Management.Automation.ErrorRecord]) {
            $failures++
            Write-WinUtilErrorRecord -ErrorRecord $line -Component "Feature" -Context "PowerShell profile setup"
        } elseif (-not [string]::IsNullOrWhiteSpace($line)) {
            Write-WinUtilLog -Component "Feature" -Message ([string]$line).Trim()
        }
    }

    if ($exitCode -ne 0) {
        throw "The profile setup script exited with code $exitCode."
    }

    if ($failures -gt 0) {
        throw "The profile setup script reported $failures error(s); see the log."
    }

    Set-WinUtilPowerShell7ExecutionPolicy -PwshPath $pwshPath

    Write-WinUtilLog -Component "Feature" -Message "CTT PowerShell profile installed. Open a new PowerShell 7 session to use it."
}
