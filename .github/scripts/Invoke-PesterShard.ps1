# Installs Pester and runs one shard of the tests, such as 1/4.
param([Parameter(Mandatory)][string]$Shard)

Install-PSResource -Name Pester -Version 6.2.0 -Repository PSGallery -TrustRepository
Import-Module Pester -RequiredVersion 6.2.0

# Load the real WPF types before a test file can define stand-ins for them
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$files = & "$PSScriptRoot/Get-ShardFile.ps1" -Shard $Shard -Path pester -Include *.Tests.ps1
Invoke-Pester -Path $files -Output Detailed -CI
