# Returns every nth matching file, so that shards 1/4, 2/4, 3/4 and 4/4 together cover each file once.
param(
    [Parameter(Mandatory)][string]$Shard,
    [Parameter(Mandatory)][string[]]$Include,
    [string]$Path = "."
)

[int]$number, [int]$total = $Shard -split "/"
$i = 0
# -Force includes .github, which PowerShell on Linux counts as hidden
(Get-ChildItem -Path $Path -Include $Include -Recurse -File -Force | Sort-Object -Property FullName |
    Where-Object { $i++ % $total -eq $number - 1 }).FullName
