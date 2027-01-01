<#
.SYNOPSIS
  Takılma izleyicisi (T-7.11). Kurulum denemesi makineyi dondurunca GitHub günlüğü saklamıyor; bu betik durumu makinenin dışına,
  denenen commit'in durum satırlarına yazar. YALNIZ GitHub'ın temiz makinesinde çalışır; uygulamaya ve yayın paketine girmez.
  Nabız 10 saniyede bir (Festivo'nun son günlük satırıyla), ölçümler 30 saniyede bir gider. Yazdıkları: süreç ve dosya ADLARI, sayılar, son denetimin adı. Klasör yolu, kullanıcı adı, komut satırı, pencere başlığı ve belirteç yazılmaz (Hide-Private).
  -Out: denemenin sonuç klasörü (cikti.txt: denemenin ekran çıktısı). -Once: bir ölçümü ekrana yazar, göndermez.
#>
param([Parameter(Mandatory)][string]$Out, [string]$Context = 'izle', [int]$StuckMinutes = 10, [switch]$Once)
if (-not $Once -and ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted')) { Write-Host 'DURDU: yalnız GitHub Actions makinesinde çalışır.'; exit 3 }

$script:failed = 0 # gönderilemeyen bildirim: suskunluk makineden mi, istek sınırından mı ayırt edilsin
$watched = '^(Runner\.|hosted-compute|pwsh$|Festivo|unins|_iu|_unins)'
# Yol → yalnız son parça; kullanıcı ve bilgisayar adı → ***; durum satırı en çok 140 karakter
function Hide-Private([string]$Text) {
    $t = $Text -replace '(?i)([a-z]:|\\)\\[^|"<>\r\n]*\\', ''
    foreach ($n in $env:USERNAME, $env:COMPUTERNAME) { if ($n) { $t = $t -replace [regex]::Escape($n), '***' } }
    $t = $t -replace '(gh[pousr]_|github_pat_)\w+', '***'
    (Get-Date).ToUniversalTime().ToString('HH:mm:ss ') + $t.Substring(0, [Math]::Min(128, $t.Length))
}
function Get-Newest([string]$Dir) { Get-ChildItem $Dir -Recurse -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1 }
# Makine: boş bellek, boş sanal bellek, işlemci, disk kuyruğu, boş disk, en çok işlemci ve disk kullanan süreç, aracının günlüğü kaç saniyedir yazılmadı
function Get-Machine {
    $os = Get-CimInstance Win32_OperatingSystem -Property FreePhysicalMemory, FreeVirtualMemory
    $disk = Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -Filter "Name='_Total'"
    $p = @(Get-CimInstance Win32_PerfFormattedData_PerfProc_Process | Where-Object { $_.Name -notin '_Total', 'Idle' })
    $cpu = $p | Sort-Object PercentProcessorTime -Descending | Select-Object -First 1
    $io = $p | Sort-Object IODataBytesPersec -Descending | Select-Object -First 1
    $agent = Get-Process Runner.Worker -ErrorAction SilentlyContinue | Select-Object -First 1
    $age = '-'
    if ($agent.Path) { $f = Get-Newest (Join-Path (Split-Path (Split-Path $agent.Path)) '_diag'); if ($f) { $age = [int]((Get-Date) - $f.LastWriteTime).TotalSeconds } }
    'bellek {0} sanal {1} MB; disk k{2} {3} GB; cpu {4} {5}%; io {6} {7} MB/s; araci {8} sn' -f [int]($os.FreePhysicalMemory / 1KB), [int]($os.FreeVirtualMemory / 1KB),
        $disk.CurrentDiskQueueLength, [int]((Get-PSDrive C).Free / 1GB), $cpu.Name, $cpu.PercentProcessorTime, $io.Name, [int]($io.IODataBytesPersec / 1MB), $age
}
# Deneme: son ekran satırı, en yeni sonuç dosyası, çalışan kurulum / kaldırma / Festivo süreçleri
function Get-Step {
    $line = Get-Content (Join-Path $Out 'cikti.txt') -Tail 1 -ErrorAction SilentlyContinue
    $new = Get-Newest $Out
    $run = @(Get-Process | Where-Object ProcessName -Match '^(Festivo|unins|_iu|_unins)' | ForEach-Object ProcessName | Select-Object -Unique) -join ','
    'surec [{0}] dosya {1} | {2}' -f $run, $(if ($new) { $new.Name } else { '-' }), $line
}
# Takılınca: izlenen her sürecin iş parçacıkları hangi nedenle bekliyor
function Get-Waits {
    foreach ($p in Get-Process | Where-Object ProcessName -Match $watched) {
        $w = try { ($p.Threads | Where-Object ThreadState -EQ 'Wait' | Group-Object WaitReason | Sort-Object Count -Descending | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ' ' } catch { 'okunamadı' }
        '{0} yanit={1} is={2} cpu={3}s {4}' -f $p.ProcessName, $p.Responding, $p.Threads.Count, [int]$p.CPU, $w
    }
}
# Nabız: ağır ölçüm yapmaz; makinenin sustuğu anı 10 saniyeye daraltır
function Get-Pulse {
    $log = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Festivo\logs') -Filter 'festivo-*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
    "calisma $([Environment]::TickCount64 / 1000 -as [int]) sn, gitmeyen $script:failed | $(if ($log) { (Get-Content -LiteralPath $log.FullName -Tail 1 -Encoding UTF8) -replace '^\S+ (\S+) \[(\w+)\] [\w.]+: ', '$1 $2 ' } else { 'Festivo günlüğü yok' })"
}
if ($Once) { Hide-Private (Get-Pulse); Hide-Private (Get-Machine); Hide-Private (Get-Step); Get-Waits | Select-Object -First 3 | ForEach-Object { Hide-Private $_ }; return }

$uri = "$env:GITHUB_API_URL/repos/$env:GITHUB_REPOSITORY/statuses/$env:GITHUB_SHA"
$head = @{ Authorization = "Bearer $env:GH_TOKEN"; Accept = 'application/vnd.github+json' }
function Send([string]$Name, [string]$Text) {
    try { $null = Invoke-RestMethod $uri -Method Post -Headers $head -TimeoutSec 15 -Body (ConvertTo-Json @{ state = 'pending'; context = "$Context-$Name"; description = (Hide-Private $Text) }) } catch { $script:failed++ }
}
$clock = [Diagnostics.Stopwatch]::StartNew(); $dumped = 0; $turn = 0
while ($true) {
    try { Send 'nabiz' (Get-Pulse) } catch { }
    if ($turn++ % 3 -eq 0) { foreach ($part in @{ adim = { Get-Step }; makine = { Get-Machine } }.GetEnumerator()) { try { Send $part.Key (& $part.Value) } catch { Send $part.Key "ölçülemedi: $($_.Exception.GetType().Name)" } } }
    if ($clock.Elapsed.TotalMinutes -ge $StuckMinutes + 3 * $dumped -and $dumped -lt 3) { $dumped++; $n = 0; foreach ($w in Get-Waits) { $n++; Send "dokum$dumped-$n" $w } }
    Start-Sleep -Seconds 10
}
