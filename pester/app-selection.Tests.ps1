BeforeAll {
    Add-Type -AssemblyName PresentationFramework
    $repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
    . (Join-Path $repoRoot "functions/private/Add-SelectedAppsMenuItem.ps1")
    . (Join-Path $repoRoot "functions/private/Reset-WPFCheckBoxes.ps1")
    . (Join-Path $repoRoot "functions/private/Update-WinUtilSelections.ps1")
    . (Join-Path $repoRoot "functions/public/Invoke-WPFSelectedCheckboxesUpdate.ps1")
}

Describe "Selected Apps popup" {
    BeforeEach {
        $script:sync = [hashtable]::Synchronized(@{
            selectedApps = [Collections.Generic.List[string]]::new()
            WPFselectedAppsButton = [Windows.Controls.Button]::new()
            selectedAppsstackPanel = [Windows.Controls.StackPanel]::new()
            configs = @{ applicationsHashtable = @{
                WPFInstallA = @{ Content = "Zulu" }
                WPFInstallB = @{ Content = "Bravo" }
                WPFInstallC = @{ Content = "Alpha" }
            } }
        })
    }

    It "inserts rows by key and keeps the existing rows on add and remove" {
        $rows = $script:sync.selectedAppsstackPanel.Children
        Invoke-WPFSelectedCheckboxesUpdate Add WPFInstallC
        $rowC = $rows[0]
        Invoke-WPFSelectedCheckboxesUpdate Add WPFInstallA
        $rowA = $rows[0]
        Invoke-WPFSelectedCheckboxesUpdate Add WPFInstallB
        Invoke-WPFSelectedCheckboxesUpdate Add wpfinstallb

        @($script:sync.selectedApps) | Should -Be @("WPFInstallC", "WPFInstallA", "WPFInstallB")
        $script:sync.WPFselectedAppsButton.Content | Should -Be "Selected Apps: 3"
        $rows.Count | Should -Be 3
        $rows[1].Children[0].Content | Should -Be "Bravo"
        [object]::ReferenceEquals($rows[0], $rowA) | Should -BeTrue
        [object]::ReferenceEquals($rows[2], $rowC) | Should -BeTrue

        Invoke-WPFSelectedCheckboxesUpdate Remove WPFInstallB
        $script:sync.WPFselectedAppsButton.Content | Should -Be "Selected Apps: 2"
        $rows.Count | Should -Be 2
        [object]::ReferenceEquals($rows[0], $rowA) | Should -BeTrue
        [object]::ReferenceEquals($rows[1], $rowC) | Should -BeTrue
    }

    It "sorts imported rows on the next change and keeps their remove buttons working" {
        Update-WinUtilSelections -flatJson @("wpfinstallc", "WPFInstallA") -Replace
        $script:sync.WPFInstallC = [Windows.Controls.CheckBox]::new()
        $script:sync.WPFInstallC.Add_Unchecked({ Invoke-WPFSelectedCheckboxesUpdate Remove WPFInstallC })
        Reset-WPFCheckBoxes
        $rows = $script:sync.selectedAppsstackPanel.Children
        $rowC = $rows[0]
        $rowA = $rows[1]

        Invoke-WPFSelectedCheckboxesUpdate Add WPFInstallB
        [object]::ReferenceEquals($rows[0], $rowA) | Should -BeTrue
        [object]::ReferenceEquals($rows[2], $rowC) | Should -BeTrue
        $rows[2].Children[1].Tag | Should -BeExactly "wpfinstallc"
        $rows[2].Children[1].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))

        $script:sync.WPFInstallC.IsChecked | Should -BeFalse
        @($script:sync.selectedApps) | Should -Be @("WPFInstallA", "WPFInstallB")
        $rows.Count | Should -Be 2
        [object]::ReferenceEquals($rows[0], $rowA) | Should -BeTrue
    }

    It "applies selections made before the Install tab exists when the panel is built" {
        Update-WinUtilSelections -flatJson @("WPFInstallA") -Replace
        $script:sync.Remove("selectedAppsstackPanel")
        $script:sync.Remove("WPFselectedAppsButton")
        Invoke-WPFSelectedCheckboxesUpdate Add WPFInstallB
        Invoke-WPFSelectedCheckboxesUpdate Remove WPFInstallA

        $script:sync.selectedAppsstackPanel = [Windows.Controls.StackPanel]::new()
        $script:sync.WPFselectedAppsButton = [Windows.Controls.Button]::new()
        Reset-WPFCheckBoxes
        $script:sync.WPFselectedAppsButton.Content | Should -Be "Selected Apps: 1"
        $script:sync.selectedAppsstackPanel.Children[0].Children[1].Tag | Should -Be "WPFInstallB"
    }
}
