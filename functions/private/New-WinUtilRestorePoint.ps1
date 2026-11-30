function New-WinUtilRestorePoint {
    $systemRestore = @{
        Namespace   = 'root\default'
        ClassName   = 'SystemRestore'
        ErrorAction = 'Stop'
    }
    $description = 'System Restore Point created by WinUtil'
    $previousSequences = @(Get-CimInstance @systemRestore | Select-Object -ExpandProperty SequenceNumber)

    if ($previousSequences.Count -eq 0) {
        $enabled = Invoke-CimMethod @systemRestore -MethodName Enable -Arguments @{
            Drive = "$env:SystemDrive\"
        }
        if ($null -eq $enabled.ReturnValue -or $enabled.ReturnValue -ne 0) {
            throw "Could not enable System Restore. CIM return value: $($enabled.ReturnValue)"
        }
    }

    $result = Invoke-CimMethod @systemRestore -MethodName CreateRestorePoint -Arguments @{
        Description      = $description
        RestorePointType = [uint32]12 # MODIFY_SETTINGS
        EventType        = [uint32]100 # BEGIN_SYSTEM_CHANGE
    }
    if ($null -eq $result.ReturnValue -or $result.ReturnValue -ne 0) {
        throw "Could not create a restore point. CIM return value: $($result.ReturnValue)"
    }

    # WMI can report success before the new point appears in the list.
    for ($attempt = 0; $attempt -lt 30; $attempt++) {
        if ($attempt -gt 0) { Start-Sleep -Seconds 1 }
        $point = Get-CimInstance @systemRestore |
            Where-Object { $_.SequenceNumber -notin $previousSequences -and $_.Description -eq $description } |
            Select-Object -First 1
        if ($point) {
            Write-Host "System restore point #$($point.SequenceNumber) created successfully." -ForegroundColor Green
            return
        }
    }
    throw "System Restore reported success, but the new restore point did not appear."
}
