function Invoke-WPFSystemRepair {
    <#
    .SYNOPSIS
        Checks for system corruption using SFC, and DISM
        Checks for disk failure using Chkdsk

    .DESCRIPTION
        1. Chkdsk - Checks for disk errors, which can cause system file corruption and notifies of early disk failure
        2. DISM - Repairs the Windows image that SFC uses as a repair source
        3. SFC - Scans and repairs protected system files after DISM completes without needing a restart
    #>

    # Exit codes are per step because the same number can mean different things. For example,
    # 1 is an ordinary CHKDSK outcome and an SFC failure.
    $steps = @(
        @{
            Label = "Checking the disk for errors"
            Arguments = "/c chkdsk /scan /perf"
            # 3 is left out: the disk could not be checked, or has errors an online scan cannot
            # fix, and the steps after this one are not worth running on a disk in that state.
            SuccessCodes = @{
                1 = "errors were found and fixed"
                2 = "cleanup was performed, or was skipped because /f was not given"
            }
        },
        @{
            Label = "Repairing the Windows image"
            Arguments = "/c dism /online /cleanup-image /restorehealth"
            SuccessCodes = @{}
            RestartCode = 3010
        },
        @{
            Label = "Scanning protected system files"
            Arguments = "/c sfc /scannow"
            SuccessCodes = @{}
        }
    )

    $completed = 0
    foreach ($step in $steps) {
        Step-WinUtilJob -Status "$($step.Label) ($($completed + 1)/$($steps.Count))" -Percent ([int](($completed / $steps.Count) * 100))
        Write-WinUtilLog -Component "SystemRepair" -Message $step.Label
        # Start-Process does not throw on a nonzero exit, so without this a failed chkdsk, sfc
        # or dism run would still be reported as a completed repair
        $process = Start-Process cmd.exe -ArgumentList $step.Arguments -NoNewWindow -Wait -PassThru
        $exitCode = $process.ExitCode

        if ($null -ne $step.RestartCode -and $exitCode -eq $step.RestartCode) {
            $message = "DISM completed successfully. Restart Windows, then run 'sfc /scannow' as administrator to finish the scan."
            Write-Warning $message
            Show-WinUtilMessage -Message $message -Title "System Corruption Scan" -Icon "Warning" | Out-Null
            return
        }

        if ($exitCode -ne 0) {
            if ($step.SuccessCodes.ContainsKey($exitCode)) {
                # Start-WinUtilJob records WarningRecord output in both the session log and the
                # job result, so accepted nonzero outcomes cannot finish with a green checkmark.
                Write-Warning "$($step.Label) finished: $($step.SuccessCodes[$exitCode])."
            } else {
                throw "$($step.Label) failed with exit code $exitCode."
            }
        }

        $completed++
    }
}
