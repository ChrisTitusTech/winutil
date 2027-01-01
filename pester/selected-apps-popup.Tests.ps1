BeforeAll {
    Add-Type -AssemblyName PresentationFramework
    . "$PSScriptRoot/../functions/public/Initialize-WPFUI.ps1"
    . "$PSScriptRoot/../functions/private/Add-SelectedAppsMenuItem.ps1"
    . "$PSScriptRoot/../functions/public/Invoke-WPFSelectedCheckboxesUpdate.ps1"
    function Invoke-WPFUIElements {}
}

Describe 'Selected Apps popup' {
    It 'scrolls the last remove button into view and clears the matching checkbox' {
        $sync = @{
            configs = @{ appnavigation = @{} }
            Form = [Windows.Controls.Grid]::new()
            WPFselectedAppsButton = [Windows.Controls.Button]::new()
            WPFInstallTest50 = [Windows.Controls.CheckBox]::new()
        }
        $sync.WPFInstallTest50.IsChecked = $true
        Initialize-WPFUI -TargetGridName 'appscategory'
        foreach ($id in 1..50) {
            $null = Add-SelectedAppsMenuItem -name "App $id" -key "WPFInstallTest$id"
        }

        # Lay out the popup content without opening a window.
        $border = $sync.selectedAppsPopup.Child
        $border.MaxHeight | Should -BeLessOrEqual ([Windows.SystemParameters]::WorkArea.Height)
        $border.Measure([Windows.Size]::new(200, 720))
        $border.Arrange([Windows.Rect]::new($border.DesiredSize))
        $border.UpdateLayout()
        $scroll = $sync.selectedAppsstackPanel.Parent
        $scroll.ComputedVerticalScrollBarVisibility | Should -Be ([Windows.Visibility]::Visible)

        $remove = $sync.selectedAppsstackPanel.Children[49].Children[1]
        $remove.BringIntoView()
        $border.UpdateLayout()
        $scroll.VerticalOffset | Should -BeGreaterThan 0
        $top = $remove.TranslatePoint([Windows.Point]::new(0, 0), $scroll).Y
        $top | Should -BeGreaterOrEqual 0
        ($top + $remove.ActualHeight) | Should -BeLessOrEqual ($scroll.ViewportHeight + 0.01)
        $remove.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        $sync.WPFInstallTest50.IsChecked | Should -BeFalse
    }

    It 'keeps focus on the next button, the preceding button or the empty list after removal' {
        $sync = @{
            configs = @{ appnavigation = @{}; applicationsHashtable = @{} }
            Form = [Windows.Controls.Grid]::new()
            WPFselectedAppsButton = [Windows.Controls.Button]::new()
            selectedApps = [Collections.Generic.List[string]]::new()
        }
        Initialize-WPFUI -TargetGridName 'appscategory'
        # Use a logical focus scope to test the click handler without showing a window.
        $border = $sync.selectedAppsPopup.Child
        [Windows.Input.FocusManager]::SetIsFocusScope($border, $true)
        $sync.selectedAppsPopup = @{ IsOpen = $true }
        foreach ($key in 'WPFInstallA', 'WPFInstallB', 'WPFInstallC') {
            $sync.configs.applicationsHashtable[$key] = @{ Content = $key }
            $sync[$key] = [Windows.Controls.CheckBox]::new()
            $sync[$key].Tag = $key
            $sync[$key].IsChecked = $true
            $sync[$key].Add_Unchecked({ Invoke-WPFSelectedCheckboxesUpdate Remove $this.Tag })
            $null = Invoke-WPFSelectedCheckboxesUpdate Add $key
        }

        $panel = $sync.selectedAppsstackPanel
        $click = {
            param($index)
            [Windows.Input.FocusManager]::SetFocusedElement($border, $null)
            $remove = $panel.Children[$index].Children[1]
            $remove.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        }

        & $click 1
        [Windows.Input.FocusManager]::GetFocusedElement($border).Tag | Should -Be 'WPFInstallC'
        & $click 1
        [Windows.Input.FocusManager]::GetFocusedElement($border).Tag | Should -Be 'WPFInstallA'
        & $click 0
        $panel.Children.Count | Should -Be 0
        [Windows.Input.FocusManager]::GetFocusedElement($border) | Should -Be $panel.Parent
    }
}
