function Invoke-WPFPresets {
    <#

    .SYNOPSIS
        Sets the checkboxes in winutil to the given preset

    .PARAMETER preset
        The preset to set the checkboxes to

    .PARAMETER imported
        If the preset is imported from a file, defaults to false

    .PARAMETER checkboxfilterpattern
        The Pattern to use when filtering through CheckBoxes, defaults to "**"

    #>

    param (
        [Parameter(position=0)]
        [Array]$preset = $null,

        [Parameter(position=1)]
        [bool]$imported = $false,

        [Parameter(position=2)]
        [string]$checkboxfilterpattern = "**"
    )

    if ($imported -eq $true) {
        $CheckBoxesToCheck = $preset
    } else {
        $CheckBoxesToCheck = $sync.configs.preset.$preset
    }

    $trackHistory = (-not $sync.SelectionHistorySuspended) -and
        (Get-Command Get-WinUtilSelectionSnapshot -ErrorAction SilentlyContinue)
    $beforeSnapshot = if ($trackHistory) { Get-WinUtilSelectionSnapshot } else { $null }
    $wasSuspended = [bool]$sync.SelectionHistorySuspended
    $sync.SelectionHistorySuspended = $true

    try {
        # clear out the filtered pattern so applying a preset replaces the current
        # state rather than merging with it
        switch ($checkboxfilterpattern) {
            "WPFTweak*" { $sync.selectedTweaks = [System.Collections.Generic.List[string]]::new() }
            "WPFInstall*" { $sync.selectedApps = [System.Collections.Generic.List[string]]::new() }
            "WPFAppx*" { $sync.selectedAppx = [System.Collections.Generic.List[string]]::new() }
            "WPFFeature*" { $sync.selectedFeatures = [System.Collections.Generic.List[string]]::new() }
            "WPFToggle*" { $sync.selectedToggles = [System.Collections.Generic.List[string]]::new() }
            default {}
        }

        if ($preset) {
            Update-WinUtilSelections -flatJson $CheckBoxesToCheck
        }

        Reset-WPFCheckBoxes -doToggles $false -checkboxfilterpattern $checkboxfilterpattern
    } finally {
        $sync.SelectionHistorySuspended = $wasSuspended
        if ($trackHistory) {
            [void](Add-WinUtilSelectionHistory -BeforeSnapshot $beforeSnapshot)
        }
    }
}
