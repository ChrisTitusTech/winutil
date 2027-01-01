BeforeAll {
    Add-Type -AssemblyName PresentationFramework
    . "$PSScriptRoot/../functions/public/Initialize-WPFUI.ps1"
    . "$PSScriptRoot/../functions/private/Add-SelectedAppsMenuItem.ps1"
    function Invoke-WPFUIElements { param($configVariable, $targetGridName, $columncount) }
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
}
