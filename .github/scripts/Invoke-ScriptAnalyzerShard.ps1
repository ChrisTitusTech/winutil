# Installs PSScriptAnalyzer and runs it on one shard of the PowerShell files, such as 1/2.
# Diagnostics are reported but do not fail the job.
param([Parameter(Mandatory)][string]$Shard)

Install-PSResource -Name PSScriptAnalyzer -Version 1.20.0 -Repository PSGallery -TrustRepository
Import-Module PSScriptAnalyzer -RequiredVersion 1.20.0

$files = & "$PSScriptRoot/Get-ShardFile.ps1" -Shard $Shard -Include *.ps1, *.psm1, *.psd1
$results = $files | ForEach-Object { Invoke-ScriptAnalyzer -Path $_ -Settings ./lint/PSScriptAnalyser.ps1 }
if ($results) {
    $results | Format-Table -AutoSize | Out-String -Width 4096 | Write-Host
} else {
    Write-Host "PSScriptAnalyzer found no diagnostics."
}
