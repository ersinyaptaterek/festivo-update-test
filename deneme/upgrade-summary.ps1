# Senaryo sonuçlarını (sonuc.json) tek tabloda toplar: iş özeti (GITHUB_STEP_SUMMARY) ve -Out dosyası.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Results, [Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
$scenarios = 'kapali', 'acik-sessiz', 'acik-ekranli', 'kapanmiyor', 'kaldirma', 'uygulama-ici'
$rows = @(Get-ChildItem $Results -Recurse -Filter 'sonuc.json' | ForEach-Object { Get-Content $_.FullName -Raw -Encoding utf8 | ConvertFrom-Json })
foreach ($s in $scenarios) {
    if (-not ($rows | Where-Object Senaryo -eq $s)) { $rows += [pscustomobject]@{ Senaryo = $s; Denetim = 'Senaryo'; Sonuc = 'Denetlenemedi'; Ayrinti = 'Sonuç dosyası oluşmadı' } }
}
# Bu makinede denenemeyenler: "geçti" sanılmasın diye her raporda yazılır.
$rows += @(
    @('Windows 10 ve Windows 11 istemcisi', 'GitHub makinesi Windows Server'),
    @('Standart kullanıcıda yönetici izni penceresi çıkmaması', 'Makinenin kullanıcısı hep yönetici yetkisiyle çalışır; yalnız kurulumun asInvoker bildirimi denetlendi'),
    @('SmartScreen uyarısı (imzasız kurulum)', 'Dosyalar internetten indirilmiş işareti taşımıyor'),
    @('Türkçe Windows''ta ileti düğmelerinin Türkçe görünmesi', 'Düğme yazısını Windows verir; makine İngilizce'),
    @('Gerçek ekran kartı, yüksek DPI, birden çok ekran', 'Sanal makine, tek ekran')
) | ForEach-Object { [pscustomobject]@{ Senaryo = '-'; Denetim = $_[0]; Sonuc = 'Denetlenemedi'; Ayrinti = $_[1] } }
$order = @{ 'kapali' = 0; 'acik-sessiz' = 1; 'acik-ekranli' = 2; 'kapanmiyor' = 3; 'kaldirma' = 4; 'uygulama-ici' = 5; '-' = 6 }
$cell = { param($t) "$t".Replace('|', '\|').Replace("`r", '').Replace("`n", ' ') }
$md = [Collections.Generic.List[string]]::new()
$v = Get-Content (Join-Path $PSScriptRoot 'surumler.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$md.Add("# Yükseltme denemesi: $($v.eski) → $($v.yeni)"); $md.Add('')
$md.Add((@($rows | Group-Object Sonuc | Sort-Object Name | ForEach-Object { "$($_.Name): $($_.Count)" }) -join ' · ')); $md.Add('')
$md.Add('| Senaryo | Denetim | Sonuç | Ayrıntı |'); $md.Add('|---|---|---|---|')
foreach ($g in $rows | Group-Object Senaryo | Sort-Object { $order[$_.Name] }) {
    foreach ($r in $g.Group) { $md.Add("| $($r.Senaryo) | $(& $cell $r.Denetim) | $($r.Sonuc) | $(& $cell $r.Ayrinti) |") }
}
$md | Set-Content $Out -Encoding utf8
if ($env:GITHUB_STEP_SUMMARY) { $md | Add-Content $env:GITHUB_STEP_SUMMARY -Encoding utf8 }
$md | Out-Host
