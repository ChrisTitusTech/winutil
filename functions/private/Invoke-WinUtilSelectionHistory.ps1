function Get-WinUtilSelectionSnapshot {
    <#
    .SYNOPSIS
        Captures a deep-copied snapshot of the non-toggle checkbox selection lists on $sync.
    #>
    return @{
        selectedApps     = [string[]]@($sync.selectedApps)
        selectedTweaks   = [string[]]@($sync.selectedTweaks)
        selectedFeatures = [string[]]@($sync.selectedFeatures)
        selectedAppx     = [string[]]@($sync.selectedAppx)
    }
}

function Test-WinUtilSelectionSnapshotEqual {
    <#
    .SYNOPSIS
        Compares two selection snapshots case-insensitively regardless of item order.
    #>
    param(
        [Parameter(Mandatory)]
        [hashtable]$First,

        [Parameter(Mandatory)]
        [hashtable]$Second
    )

    foreach ($listName in @('selectedApps', 'selectedTweaks', 'selectedFeatures', 'selectedAppx')) {
        $firstSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@($First[$listName]), [StringComparer]::OrdinalIgnoreCase)
        $secondSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Second[$listName]), [StringComparer]::OrdinalIgnoreCase)
        if (-not $firstSet.SetEquals($secondSet)) {
            return $false
        }
    }

    return $true
}

function Add-WinUtilSelectionHistory {
    <#
    .SYNOPSIS
        Records a pre-mutation selection snapshot onto the Undo stack if selections actually changed.
    #>
    param(
        [Parameter(Mandatory)]
        [hashtable]$BeforeSnapshot,

        [int]$MaxEntries = 50
    )

    if ($sync.SelectionHistorySuspended) {
        return $false
    }

    $afterSnapshot = Get-WinUtilSelectionSnapshot
    if (Test-WinUtilSelectionSnapshotEqual -First $BeforeSnapshot -Second $afterSnapshot) {
        return $false
    }

    if ($null -eq $sync.SelectionUndoStack) {
        $sync.SelectionUndoStack = [System.Collections.Generic.List[hashtable]]::new()
    }
    if ($null -eq $sync.SelectionRedoStack) {
        $sync.SelectionRedoStack = [System.Collections.Generic.List[hashtable]]::new()
    }

    if ($sync.SelectionUndoStack.Count -ge $MaxEntries) {
        $sync.SelectionUndoStack.RemoveAt(0)
    }
    $sync.SelectionUndoStack.Add($BeforeSnapshot)
    $sync.SelectionRedoStack.Clear()
    return $true
}

function Invoke-WinUtilSelectionHistory {
    <#
    .SYNOPSIS
        Undoes or redoes UI checkbox selection changes (Install, Tweaks, Features, AppX).
        Never modifies live system toggles (WPFToggle*).
    #>
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Undo', 'Redo')]
        [string]$Action,

        [int]$MaxEntries = 50
    )

    if ($null -eq $sync.SelectionUndoStack) {
        $sync.SelectionUndoStack = [System.Collections.Generic.List[hashtable]]::new()
    }
    if ($null -eq $sync.SelectionRedoStack) {
        $sync.SelectionRedoStack = [System.Collections.Generic.List[hashtable]]::new()
    }

    if ($Action -eq 'Undo') {
        $sourceStack = $sync.SelectionUndoStack
        $targetStack = $sync.SelectionRedoStack
    } else {
        $sourceStack = $sync.SelectionRedoStack
        $targetStack = $sync.SelectionUndoStack
    }

    if ($sourceStack.Count -eq 0) {
        return $false
    }

    $currentSnapshot = Get-WinUtilSelectionSnapshot
    $nextSnapshot = $sourceStack[$sourceStack.Count - 1]
    $sourceStack.RemoveAt($sourceStack.Count - 1)

    if ($targetStack.Count -ge $MaxEntries) {
        $targetStack.RemoveAt(0)
    }
    $targetStack.Add($currentSnapshot)

    $wasSuspended = [bool]$sync.SelectionHistorySuspended
    $sync.SelectionHistorySuspended = $true
    try {
        foreach ($listName in @('selectedApps', 'selectedTweaks', 'selectedFeatures', 'selectedAppx')) {
            $restored = [System.Collections.Generic.List[string]]::new()
            foreach ($item in @($nextSnapshot[$listName])) {
                if (-not [string]::IsNullOrEmpty($item)) {
                    $restored.Add($item)
                }
            }
            $sync[$listName] = $restored
        }

        if (Get-Command Reset-WPFCheckBoxes -ErrorAction SilentlyContinue) {
            foreach ($pattern in 'WPFInstall*', 'WPFTweaks*', 'WPFFeature*', 'WPFAppx*') {
                Reset-WPFCheckBoxes -doToggles $false -checkboxfilterpattern $pattern
            }
        }
    } finally {
        $sync.SelectionHistorySuspended = $wasSuspended
    }

    return $true
}
