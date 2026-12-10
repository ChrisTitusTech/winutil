function Get-WinUtilLegacyWingetProductCode {
    param([string]$LegacyId)

    $sourceId = 'Microsoft.Winget.Source_8wekyb3d8bbwe'
    $productCode = "${LegacyId}_$sourceId"
    $paths = @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$productCode"
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$productCode"
        "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\$productCode"
    )
    foreach ($entry in @(Get-ItemProperty -LiteralPath $paths -ErrorAction SilentlyContinue)) {
        if ($entry.WinGetPackageIdentifier -eq $LegacyId -and
            $entry.WinGetSourceIdentifier -eq $sourceId -and $entry.WinGetInstallerType -eq 'portable') {
            return $productCode
        }
    }
}
