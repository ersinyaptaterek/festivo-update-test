# Parçalı kurulum dosyalarını birleştirir (GitHub dosya sınırı 100 MB) ve SHA-256 özetlerini doğrular.
param([Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
$source = (Resolve-Path (Join-Path $PSScriptRoot '..\kurulumlar')).Path
$target = (New-Item -ItemType Directory -Force $Out).FullName
foreach ($line in Get-Content (Join-Path $source 'SHA256SUMS.txt')) {
    $hash, $name = $line -split '\s+', 2
    $file = Join-Path $target $name
    $stream = [IO.File]::Create($file)
    try { foreach ($part in Get-ChildItem $source -Filter "$name.0*" | Sort-Object Name) { $in = $part.OpenRead(); try { $in.CopyTo($stream) } finally { $in.Dispose() } } }
    finally { $stream.Dispose() }
    if ((Get-FileHash $file).Hash -ne $hash) { throw "${name}: SHA-256 tutmuyor" }
    Write-Host "$name hazır, SHA-256 doğru"
}
