#===========================================================================
# Tests - Selection Undo/Redo History (Ctrl+Z / Ctrl+Y)
#===========================================================================

BeforeAll {
    . (Join-Path $PSScriptRoot "..\functions\private\Invoke-WinUtilSelectionHistory.ps1")
    . (Join-Path $PSScriptRoot "..\functions\public\Invoke-WPFSelectedCheckboxesUpdate.ps1")
    . (Join-Path $PSScriptRoot "..\functions\public\Invoke-WPFPresets.ps1")
    . (Join-Path $PSScriptRoot "..\functions\private\Update-WinUtilSelections.ps1")
    . (Join-Path $PSScriptRoot "..\functions\public\Invoke-WPFGetInstalled.ps1")
    . (Join-Path $PSScriptRoot "..\functions\public\Invoke-WPFButton.ps1")

    function Start-WinUtilJob {
        param($Name, $Description, $Parameters, [scriptblock]$ScriptBlock)
        & $ScriptBlock @Parameters
    }
    function Invoke-WPFUIThread {
        param($Parameters, [scriptblock]$ScriptBlock)
        & $ScriptBlock @Parameters
    }
    function Step-WinUtilJob { param($Status, $State) }
    function Write-WinUtilLog { param($Component, $Message) }
    function Test-WinUtilPackageManager { param([switch]$winget) 'installed' }
    function Invoke-WinUtilCurrentSystem { param($CheckBox) }
    function Get-WinUtilInstalledAPPX { }

    function New-TestSelectionControl {
        param([string]$Name)
        $control = [pscustomobject]@{ Name = $Name; Checked = $false }
        $control | Add-Member -MemberType ScriptProperty -Name IsChecked -Value { $this.Checked } -SecondValue {
            param($value)
            $this.Checked = $value
            $change = if ($value) { 'Add' } else { 'Remove' }
            Invoke-WPFSelectedCheckboxesUpdate -type $change -checkboxName $this.Name
        }
        return $control
    }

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
            preferences               = @{ packagemanager = 'Winget' }
            ChocoRadioButton          = [pscustomobject]@{ IsChecked = $false }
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

    It "limits undo and redo checkbox resets to the tracked selection groups" {
        Invoke-WPFSelectedCheckboxesUpdate -type Add -checkboxName WPFInstallchrome
        foreach ($action in 'Undo', 'Redo') {
            $script:resetCalls.Clear()
            (Invoke-WinUtilSelectionHistory -Action $action) | Should -BeTrue
            foreach ($name in 'WPFInstallchrome', 'WPFTweaksTelemetry', 'WPFFeatureHyperv', 'WPFAppxXbox') {
                @($script:resetCalls | Where-Object { $name -like $_.pattern }).Count | Should -Be 1
            }
            foreach ($name in 'WPFWin11ISOInjectDrivers', 'WPFToggleDarkMode') {
                @($script:resetCalls | Where-Object { $name -like $_.pattern }).Count | Should -Be 0
            }
        }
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

    It "records a replacement import after earlier checkbox changes" {
        Invoke-WPFSelectedCheckboxesUpdate -type Add -checkboxName WPFInstallchrome
        Update-WinUtilSelections -flatJson WPFInstallfirefox -Replace

        $sync.SelectionUndoStack.Count | Should -Be 2
        (Invoke-WinUtilSelectionHistory -Action Undo) | Should -BeTrue
        $sync.selectedApps | Should -Be @('WPFInstallchrome')
        (Invoke-WinUtilSelectionHistory -Action Redo) | Should -BeTrue
        $sync.selectedApps | Should -Be @('WPFInstallfirefox')
    }

    It "records detected apps as one undo step" {
        Mock Invoke-WinUtilCurrentSystem { 'WPFInstallchrome'; 'WPFInstallfirefox' }

        Invoke-WPFGetInstalled -checkbox winget

        $sync.selectedApps.Count | Should -Be 2
        $sync.SelectionUndoStack.Count | Should -Be 1
        (Invoke-WinUtilSelectionHistory -Action Undo) | Should -BeTrue
        $sync.selectedApps.Count | Should -Be 0
    }

    It "records detected tweaks as one undo step" {
        $sync.WPFTweaksTelemetry = New-TestSelectionControl WPFTweaksTelemetry
        $sync.WPFTweaksWifi = New-TestSelectionControl WPFTweaksWifi
        Mock Invoke-WinUtilCurrentSystem { 'WPFTweaksTelemetry'; 'WPFTweaksWifi' }

        Invoke-WPFGetInstalled -checkbox tweaks

        $sync.selectedTweaks.Count | Should -Be 2
        $sync.SelectionUndoStack.Count | Should -Be 1
        (Invoke-WinUtilSelectionHistory -Action Undo) | Should -BeTrue
        $sync.selectedTweaks.Count | Should -Be 0
    }

    It "records detected AppX packages as one undo step" {
        $sync.configs.appxHashtable.WPFAppxBingNews = [pscustomobject]@{ PackageId = 'news' }
        $sync.configs.appxHashtable.WPFAppxWeather = [pscustomobject]@{ PackageId = 'weather' }
        $sync.WPFAppxBingNews = New-TestSelectionControl WPFAppxBingNews
        $sync.WPFAppxWeather = New-TestSelectionControl WPFAppxWeather
        Mock Get-WinUtilInstalledAPPX { 'news'; 'weather' }

        Invoke-WPFButtonAction -Button WPFGetInstalledAppx

        $sync.selectedAppx.Count | Should -Be 2
        $sync.SelectionUndoStack.Count | Should -Be 1
        (Invoke-WinUtilSelectionHistory -Action Undo) | Should -BeTrue
        $sync.selectedAppx.Count | Should -Be 0
    }

    It "caps the undo stack to MaxEntries" {
        for ($i = 1; $i -le 5; $i++) {
            $before = Get-WinUtilSelectionSnapshot
            $sync.selectedApps.Add("WPFInstallApp$i")
            [void](Add-WinUtilSelectionHistory -BeforeSnapshot $before -MaxEntries 3)
        }
        $sync.SelectionUndoStack.Count | Should -Be 3
    }

    It "records partial AppX <Button> changes when a control is still missing" -TestCases @(
        @{ Button = 'WPFSelectAllAppx'; Before = $false }
        @{ Button = 'WPFClearAppxSelection'; Before = $true }
    ) {
        param($Button, $Before)
        $sync.configs.appxHashtable = [ordered]@{ WPFAppxBingNews = @{}; WPFAppxMissing = @{} }
        $sync.WPFAppxBingNews = New-TestSelectionControl WPFAppxBingNews
        $sync.WPFAppxBingNews.IsChecked = $Before
        $sync.SelectionUndoStack.Clear()

        { Invoke-WPFButtonAction -Button $Button } | Should -Throw

        $sync.SelectionHistorySuspended | Should -BeFalse
        $sync.SelectionUndoStack.Count | Should -Be 1
        ($sync.selectedAppx -contains 'WPFAppxBingNews') | Should -Be (-not $Before)
        (Invoke-WinUtilSelectionHistory -Action Undo) | Should -BeTrue
        ($sync.selectedAppx -contains 'WPFAppxBingNews') | Should -Be $Before
    }

    It "records preset changes even if resetting the controls fails" {
        $sync.selectedTweaks.Add('WPFTweaksWifi')
        Mock Reset-WPFCheckBoxes { throw 'Control unavailable' } -ParameterFilter { $checkboxfilterpattern -eq 'WPFTweak*' }
        { Invoke-WPFPresets -preset Standard -checkboxfilterpattern 'WPFTweak*' } | Should -Throw '*Control unavailable*'
        $sync.SelectionHistorySuspended | Should -BeFalse
        $sync.SelectionUndoStack.Count | Should -Be 1
        (Invoke-WinUtilSelectionHistory -Action Undo) | Should -BeTrue
        $sync.selectedTweaks | Should -Be @('WPFTweaksWifi')
    }
}
