BeforeAll {
    $repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
    . (Join-Path $repoRoot "functions\private\Get-WinUtilToggleStatus.ps1")
    . (Join-Path $repoRoot "functions\private\Invoke-WinUtilTweaks.ps1")
    $script:tweaks = Get-Content (Join-Path $repoRoot "config\tweaks.json") -Raw | ConvertFrom-Json

    function Set-WinUtilRegistry { param($Name, $Path, $Type, $Value) }
    function Write-WinUtilLog { param($Message, $Level, $Component) }
}

Describe "Sticky Keys toggle" {
    BeforeEach {
        $script:sync = @{ configs = @{ tweaks = $script:tweaks } }

        Mock Get-PSDrive { [pscustomobject]@{ Name = "HKU" } } -ParameterFilter { $Name -eq "HKU" }
        Mock Test-Path { $true }
        Mock Get-ItemProperty { [pscustomobject]@{ Flags = $script:currentFlags } }
        Mock Set-WinUtilRegistry { }
    }

    AfterEach {
        Remove-Variable -Name sync, currentFlags -Scope Script -ErrorAction SilentlyContinue
    }

    It "reads Flags <Flags> (<State>) as <Expected>" -TestCases @(
        @{ Flags = "510"; State = "Windows default, shortcut on"; Expected = $true }
        @{ Flags = "506"; State = "shortcut turned off in Settings"; Expected = $false }
        @{ Flags = "58"; State = "turned off by an older WinUtil"; Expected = $false }
    ) {
        param($Flags, $Expected)
        $script:currentFlags = $Flags

        Get-WinUtilToggleStatus "WPFToggleStickyKeys" | Should -Be $Expected
    }

    # SKF_HOTKEYACTIVE (0x4): pressing SHIFT five times turns Sticky Keys on and off
    It "writes the shortcut bit as <Expected> when undo is <Undo>" -TestCases @(
        @{ Undo = $false; Expected = $true }
        @{ Undo = $true; Expected = $false }
    ) {
        param($Undo, $Expected)

        Invoke-WinUtilTweaks "WPFToggleStickyKeys" -undo $Undo

        Should -Invoke Set-WinUtilRegistry -Times 1 -Exactly -ParameterFilter {
            $Name -eq "Flags" -and $Type -eq "String" -and [bool]([int]$Value -band 0x4) -eq $Expected
        }
    }
}
