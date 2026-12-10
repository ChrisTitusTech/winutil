function Get-WinUtilSelectedPackages {

     param(
         [Parameter(Mandatory = $true)]
         [object] $PackageList,

         [Parameter(Mandatory = $true)]
         [string] $Preference,

         [ValidateSet("Install", "Uninstall")]
         [string] $Action = "Install"
     )

    # A single package has no meaningful percentage to show
    if ($PackageList.count -eq 1) {
        Step-WinUtilJob -State "Indeterminate"
    }

    $packagesWinget = [System.Collections.ArrayList]::new()
    $packagesChoco = [System.Collections.ArrayList]::new()
    $packagesWingetExact = [System.Collections.ArrayList]::new()
    $packagesWingetProductCode = [System.Collections.ArrayList]::new()
    $packages = @{
        Winget = $packagesWinget
        Choco = $packagesChoco
        WingetExact = $packagesWingetExact
        WingetProductCode = $packagesWingetProductCode
    }

    function Add-PackageId {
        param(
            [System.Collections.ArrayList]$Target,
            $PackageId
        )

        # A config field may hold several IDs separated by ";" (e.g. a dependency;the package).
        # Detection splits the same way, so install and detection agree on what gets installed.
        $ids = [string]$PackageId -split ";"
        if ($Action -eq "Uninstall") {
            # Detection identifies the last ID as the app; preceding IDs are dependencies.
            $ids = @($ids[-1])
        }
        foreach ($id in $ids) {
            $id = $id.Trim()
            if ([string]::IsNullOrWhiteSpace($id) -or $id -eq "na") {
                continue
            }

            if (-not $Target.Contains($id)) {
                $null = $Target.Add($id)
            }
        }
    }

    function Add-WingetPackage {
        param($Package)

        $ids = @($Package.winget)
        if ($Action -eq 'Uninstall' -and -not [string]::IsNullOrWhiteSpace([string]$Package.wingetLegacy)) {
            $currentId = (($Package.winget -split ';')[-1]).Trim()
            $ids = @()
            foreach ($candidate in @($currentId, $Package.wingetLegacy)) {
                $query = @('list', '--id', $candidate, '--exact', '--accept-source-agreements', '--disable-interactivity')
                winget @query 2>&1 | Out-Null
                if ($LASTEXITCODE -eq 0) { $ids = @($candidate); break }
            }
            if ($ids.Count -eq 0) {
                $productCode = Get-WinUtilLegacyWingetProductCode -LegacyId $Package.wingetLegacy
                if ($productCode) {
                    $ids = @($productCode)
                    if (-not $packagesWingetProductCode.Contains($productCode)) { $null = $packagesWingetProductCode.Add($productCode) }
                }
            }
            if ($ids.Count -eq 0) { $ids = @($currentId) }
            foreach ($id in $ids) {
                if (-not $packagesWingetExact.Contains($id)) { $null = $packagesWingetExact.Add($id) }
            }
        }
        foreach ($id in $ids) {
            Add-PackageId -Target $packagesWinget -PackageId $id
        }
    }

    foreach ($package in $PackageList) {
        switch ($Preference) {
            "Choco" {
                if ([string]::IsNullOrWhiteSpace([string]$package.choco) -or $package.choco -eq "na") {
                    Add-WingetPackage -Package $package
                } else {
                    Add-PackageId -Target $packagesChoco -PackageId $package.choco
                }
            }
            "Winget" {
                Add-WingetPackage -Package $package
            }
        }
    }

    return $packages
}
