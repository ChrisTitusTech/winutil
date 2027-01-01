BeforeAll {
    Add-Type -AssemblyName PresentationFramework
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    . (Join-Path $script:repoRoot 'functions/private/Measure-WinUtilStep.ps1')
    . (Join-Path $script:repoRoot 'functions/public/Invoke-WPFTab.ps1')

    function Initialize-WinUtilTabContent { param($TabName, [switch]$Yield) }
    function Find-AppsByNameOrDescription { param($SearchString, $Categories) }
    function Find-TweaksByNameOrDescription { param($SearchString) }
}

Describe 'Invoke-WPFTab' {
    BeforeEach {
        [xml]$xaml = Get-Content (Join-Path $script:repoRoot 'xaml/inputXML.xaml') -Raw
        $form = [Windows.Markup.XamlReader]::Load([Xml.XmlNodeReader]::new($xaml))
        $script:sync = [hashtable]::Synchronized(@{ Form = $form })
        foreach ($node in $xaml.SelectNodes('//*[@Name]')) {
            $sync[$node.Name] = $form.FindName($node.Name)
        }
    }

    AfterEach {
        $script:sync.Form.Close()
        Remove-Variable sync -Scope Script
    }

    It 'checks only the selected header, clears all headers for AppX and restores Tweaks on return' {
        $sync.WPFSearchChipAll.IsChecked = $true
        foreach ($number in 1, 2, 3, 4, 5, 6, 2) {
            Invoke-WPFTab "WPFTab${number}BT"

            $sync.WPFTabNav.SelectedIndex | Should -Be ($number - 1)
            $sync.currentTab | Should -Be $sync.WPFTabNav.SelectedItem.Header
            foreach ($index in 1..5) {
                $sync["WPFTab${index}BT"].IsChecked | Should -Be ($index -eq $number)
            }
            $sync.WPFSearchChipAll.IsChecked | Should -BeTrue
        }
    }

    It 'restores a clicked header without changing a checkbox that shares the naming pattern' {
        $sync.WPFTab6BT = [Windows.Controls.CheckBox]::new()
        $sync.WPFTab6BT.IsChecked = $true
        Invoke-WPFTab 'WPFTab3BT'
        $sync.WPFTab3BT.IsChecked = $false
        Invoke-WPFTab 'WPFTab3BT'

        $sync.WPFTab3BT.IsChecked | Should -BeTrue
        $sync.WPFTab6BT.IsChecked | Should -BeTrue
    }
}
