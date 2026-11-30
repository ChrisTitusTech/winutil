function Remove-WinUtilProvisionedAPPX {
    <#

    .SYNOPSIS
        Removes all AppX provisioned packages that match the given names

    .PARAMETER PackageList
        An array of names of the APPX packages to remove

    .EXAMPLE
        Remove-WinUtilProvisionedAPPX -PackageList @("Microsoft.Microsoft3DViewer", "Microsoft.WindowsCalculator")

    #>
    param (
        [string[]]$PackageList
    )

    if ($null -eq $PackageList -or $PackageList.Count -eq 0) {
        return
    }

    Write-Host "`nRemoving provisioned packages..."
    Write-WinUtilLog -Component "AppX" -Message "Removing AppX provisioned packages: $($PackageList -join ', ')"

    $failures = [System.Collections.Generic.List[string]]::new()
    try {
        $provisionedPackages = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop)
    } catch {
        $failures.Add("Failed to list provisioned AppX packages: $($_.Exception.Message)")
        $provisionedPackages = @()
    }

    foreach ($Package in $PackageList) {
        $packageMatches = $provisionedPackages | Where-Object DisplayName -Like "*$Package*"

        foreach ($provisionedPackage in $packageMatches) {
            try {
                Remove-AppxProvisionedPackage -Online -PackageName $provisionedPackage.PackageName -ErrorAction Stop | Out-Null
            } catch {
                $failures.Add("Failed to remove provisioned AppX package $($provisionedPackage.PackageName): $($_.Exception.Message)")
            }
        }
    }

    if ($failures.Count -gt 0) {
        $errorMessage = "AppX provisioned package removal failed: $($failures -join [Environment]::NewLine)"
        Write-WinUtilLog -Level "ERROR" -Component "AppX" -Message $errorMessage
        $exception = [System.InvalidOperationException]::new($errorMessage)
        $exception.Data["WinUtilErrorReported"] = $true
        throw $exception
    }

    Write-WinUtilLog -Component "AppX" -Message "AppX provisioned package removal completed."
}
