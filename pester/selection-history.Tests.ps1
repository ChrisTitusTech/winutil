#===========================================================================
# Tests - Selection Undo/Redo History (Ctrl+Z / Ctrl+Y)
#===========================================================================

BeforeAll {
    . (Join-Path $PSScriptRoot "..\functions\private\Invoke-WinUtilSelectionHistory.ps1")
    . (Join-Path $PSScriptRoot "..\functions\public\Invoke-WPFSelectedCheckboxesUpdate.ps1")
    . (Join-Path $PSScriptRoot "..\functions\public\Invoke-WPFPresets.ps1")
    . (Join-Path $PSScriptRoot "..\functions\private\Update-WinUtilSelections.ps1")

    function Reset-WPFCheckBoxes {
        param(
            [bool]$doToggles = $false,
            [string]$checkboxfilterpattern = "**"
        )
        $script:resetCalls.Add(@{
            doToggles = $doToggles
            pattern   = $checkboxfilterpattern
        })
    }

    function Add-SelectedAppsMenuItem {
        param($name, $key)
    }
}

Describe "Selection history (Ctrl+Z / Ctrl+Y)" {
    BeforeEach {
        $script:resetCalls = [System.Collections.Generic.List[hashtable]]::new()
        $script:sync = [Hashtable]::Synchronized(@{
            selectedApps              = [System.Collections.Generic.List[string]]::new()
            selectedTweaks            = [System.Collections.Generic.List[string]]::new()
            selectedToggles           = [System.Collections.Generic.List[string]]::new()
            selectedFeatures          = [System.Collections.Generic.List[string]]::new()
            selectedAppx              = [System.Collections.Generic.List[string]]::new()
            SelectionUndoStack        = [System.Collections.Generic.List[hashtable]]::new()
            SelectionRedoStack        = [System.Collections.Generic.List[hashtable]]::new()
            SelectionHistorySuspended = $false
            WPFselectedAppsButton     = [pscustomobject]@{ Content = "" }
            selectedAppsstackPanel    = [pscustomobject]@{ Children = [System.Collections.ArrayList]::new() }
            configs                   = @{
                applicationsHashtable = @{
                    WPFInstallchrome  = [pscustomobject]@{ Content = "Chrome" }
                    WPFInstallfirefox = [pscustomobject]@{ Content = "Firefox" }
                }
                tweaks                = [pscustomobject]@{
                    WPFTweaksTelemetry = [pscustomobject]@{}
                    WPFTweaksWifi      = [pscustomobject]@{}
                    WPFToggleDarkMode  = [pscustomobject]@{}
                }
                feature               = [pscustomobject]@{
                    WPFFeatureWSL = [pscustomobject]@{}
                }
                appxHashtable         = @{
                    WPFAppxBingNews = [pscustomobject]@{}
                }
                preset                = [pscustomobject]@{
                    Standard = @("WPFTweaksTelemetry", "WPFTweaksWifi")
                }
            }
        })
    }

    It "returns false when undo or redo stack is empty" {
        (Invoke-WinUtilSelectionHistory -Action Undo) | Should -BeFalse
        (Invoke-WinUtilSelectionHistory -Action Redo) | Should -BeFalse
    }

    It "undoes and redoes single checkbox selections across lists" {
        Invoke-WPFSelectedCheckboxesUpdate -type "Add" -checkboxName "WPFInstallchrome"
        Invoke-WPFSelectedCheckboxesUpdate -type "Add" -checkboxName "WPFTweaksTelemetry"

        $sync.selectedApps | Should -Be @("WPFInstallchrome")
        $sync.selectedTweaks | Should -Be @("WPFTweaksTelemetry")

        (Invoke-WinUtilSelectionHistory -Action Undo) | Should -BeTrue
        $sync.selectedApps | Should -Be @("WPFInstallchrome")
        $sync.selectedTweaks.Count | Should -Be 0
        $script:resetCalls[-1].doToggles | Should -BeFalse

        (Invoke-WinUtilSelectionHistory -Action Undo) | Should -BeTrue
        $sync.selectedApps.Count | Should -Be 0

        (Invoke-WinUtilSelectionHistory -Action Redo) | Should -BeTrue
        $sync.selectedApps | Should -Be @("WPFInstallchrome")

        (Invoke-WinUtilSelectionHistory -Action Redo) | Should -BeTrue
        $sync.selectedTweaks | Should -Be @("WPFTweaksTelemetry")
    }

    It "clears redo history when a new selection is made after undo" {
        Invoke-WPFSelectedCheckboxesUpdate -type "Add" -checkboxName "WPFInstallchrome"
        (Invoke-WinUtilSelectionHistory -Action Undo) | Should -BeTrue
        $sync.SelectionRedoStack.Count | Should -Be 1

        Invoke-WPFSelectedCheckboxesUpdate -type "Add" -checkboxName "WPFInstallfirefox"
        $sync.SelectionRedoStack.Count | Should -Be 0
        (Invoke-WinUtilSelectionHistory -Action Redo) | Should -BeFalse
    }

    It "records a preset batch operation as a single undo step" {
        Invoke-WPFPresets -preset "Standard" -checkboxfilterpattern "WPFTweak*"
        $sync.selectedTweaks.Count | Should -Be 2
        $sync.SelectionUndoStack.Count | Should -Be 1

        (Invoke-WinUtilSelectionHistory -Action Undo) | Should -BeTrue
        $sync.selectedTweaks.Count | Should -Be 0
    }

    It "ignores live system toggles (WPFToggle*)" {
        Invoke-WPFSelectedCheckboxesUpdate -type "Add" -checkboxName "WPFToggleDarkMode"
        $sync.SelectionUndoStack.Count | Should -Be 0
        (Invoke-WinUtilSelectionHistory -Action Undo) | Should -BeFalse
    }

    It "caps the undo stack to MaxEntries" {
        for ($i = 1; $i -le 5; $i++) {
            $before = Get-WinUtilSelectionSnapshot
            $sync.selectedApps.Add("WPFInstallApp$i")
            [void](Add-WinUtilSelectionHistory -BeforeSnapshot $before -MaxEntries 3)
        }
        $sync.SelectionUndoStack.Count | Should -Be 3
    }
}
