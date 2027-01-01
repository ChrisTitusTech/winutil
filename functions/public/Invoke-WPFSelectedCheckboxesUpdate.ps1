function Invoke-WPFSelectedCheckboxesUpdate ($type, $checkboxName) {
    $listName = switch -Regex ($checkboxName) {
        '^WPFInstall' { 'selectedApps' }
        '^WPFTweaks'  { 'selectedTweaks' }
        '^WPFToggle'  { 'selectedToggles' }
        '^WPFFeature' { 'selectedFeatures' }
        '^WPFAppx'    { 'selectedAppx' }
    }

    $selectionChanged = $false
    if ($type -eq "Add") {
        if ($sync.$listName -notcontains $checkboxName) {
            $sync.$listName.Add($checkboxName)
            $selectionChanged = $true
        }
    } else {
        # Imported keys are validated case-insensitively, so checkbox events must
        # use the same comparison even when the imported spelling differs.
        for ($index = $sync.$listName.Count - 1; $index -ge 0; $index--) {
            if ($sync.$listName[$index] -eq $checkboxName) {
                $sync.$listName.RemoveAt($index)
                $selectionChanged = $true
            }
        }
    }

    if ($listName -eq "selectedApps" -and $selectionChanged -and $sync.selectedAppsstackPanel) {
        $sync.WPFselectedAppsButton.Content = "Selected Apps: $($sync.selectedApps.Count)"

        # A reset can leave rows in import order. Reuse them by key, then display them in sorted order.
        $children = $sync.selectedAppsstackPanel.Children
        $rows = [hashtable]::new([StringComparer]::Ordinal)
        foreach ($row in $children) {
            $rows[$row.Tag] = $row
        }

        $children.Clear()
        foreach ($key in ($sync.selectedApps | Sort-Object)) {
            if ($rows.ContainsKey($key)) {
                [void]$children.Add($rows[$key])
                $rows.Remove($key)
            } else {
                Add-SelectedAppsMenuItem -name $sync.configs.applicationsHashtable.$key.Content -key $key
            }
        }
    }
}
