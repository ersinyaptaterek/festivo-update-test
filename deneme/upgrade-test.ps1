<#
.SYNOPSIS
  Festivo kurulum / yükseltme / kaldırma denemesi. YALNIZ GitHub'ın temiz makinesinde çalışır.

.DESCRIPTION
  Gerçek kurulum dosyalarını çalıştırır, gerçek pencereleri kullanır. Her senaryo ayrı makinede çalışır:
    kapali        eski sürüm kurulum ekranıyla kurulur, veri oluşturulur, Festivo kapalıyken yeni sürüm sessiz kurulur
    acik-sessiz   Festivo açıkken yeni sürüm sessiz kurulur (Festivo nazikçe kapanmalı)
    acik-ekranli  Festivo açıkken yeni sürüm kurulum ekranıyla kurulur
    kapanmiyor    Festivo dondurulur (kapanma isteğine yanıt veremez): sessiz → kod 7; klasik → Yeniden dene / İptal; kurulum ekranı → hata sayfası
    uygulama-ici  deneme sürümündeki "Şimdi güncelle" ile, bu deponun imzalı yeni sürüm sürümüne geçiş (indirme, doğrulama, kurulum, yeniden açılış)
    kaldirma      veriyi koruyarak (iletide Hayır ve sessiz) ve silerek (Evet) kaldırma, sistem genelinde iz denetimi
  -Seed: örnek veri klasörü. -Expected: kurulan klasörde bulunması gereken dosyalar (yol + SHA-256).
  Sonuçlar -Out altına: sonuc.json, png/, log/. "Kaldı" varsa çıkış kodu 1. "Bulgu": deneme beklentisi değil, karar bekleyen gözlem.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('kapali', 'acik-sessiz', 'acik-ekranli', 'kapanmiyor', 'kaldirma', 'uygulama-ici')][string]$Scenario,
    [Parameter(Mandatory)][string]$Setups,
    [Parameter(Mandatory)][string]$Seed,
    [Parameter(Mandatory)][string]$Expected,
    [Parameter(Mandatory)][string]$Out
)

# Geliştirici bilgisayarında kurulum yapılmaz: yalnız GitHub'ın barındırdığı, iş bitince silinen makine.
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    Write-Host 'DURDU: bu deneme yalnız GitHub Actions makinesinde çalışır. Hiçbir şey yapılmadı.'
    exit 3
}

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -Path (Join-Path $PSScriptRoot 'Desktop.cs')
Add-Type -Path (Join-Path $PSScriptRoot 'JsonDiff.cs')
# Denenen sürümler paketle birlikte gelir (New-UpgradeTrial.ps1 yazar): eski = yayımlanan, yeni = aday, uygulamaIci = güncellemeyi başlatan deneme sürümü
$versions = Get-Content (Join-Path $PSScriptRoot 'surumler.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$vOld = $versions.eski; $vNew = $versions.yeni
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms

$Out = (New-Item -ItemType Directory -Force $Out).FullName   # kaldırıcı geçici klasörden çalışır: günlük yolu tam olmalı
$png = Join-Path $Out 'png'; $logs = Join-Path $Out 'log'
New-Item -ItemType Directory -Force $png, $logs | Out-Null
$setupOld = (Resolve-Path (Join-Path $Setups "Festivo-Setup-$vOld-x64.exe")).Path
$setupNew = (Resolve-Path (Join-Path $Setups "Festivo-Setup-$vNew-x64.exe")).Path
$app = Join-Path $env:LOCALAPPDATA 'Programs\Festivo'
$data = Join-Path $env:LOCALAPPDATA 'Festivo'
$exe = Join-Path $app 'Festivo.exe'
$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{A38A9F3E-4000-45E5-BC64-313614F2E00E}_is1'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$startMenu = Join-Path ([Environment]::GetFolderPath('Programs')) 'Festivo.lnk'
$desktopLink = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Festivo.lnk'
$baseline = Join-Path $Out 'veri-once'
$uiProfile = 'Panelden kaydedilen'
$classicFallback = 'Kurulum ekranı (çıkarılamadı|başlatılamadı|açılamadı)'   # Festivo.iss RunFestivoSetupUi günlük satırları
$results = [Collections.Generic.List[object]]::new()

# ---------------------------------------------------------------- sonuç
function Add-Result([string]$Name, [string]$Status, [string]$Detail = '') {
    $results.Add([pscustomobject]@{ Senaryo = $Scenario; Denetim = $Name; Sonuc = $Status; Ayrinti = $Detail })
    Write-Host ("[{0}] {1}{2}" -f $Status, $Name, $(if ($Detail) { " — $Detail" }))
}
# Denetim: blok hata atarsa "Kaldı"; döndürdüğü metin ayrıntı olur.
function Test-That([string]$Name, [scriptblock]$Body) {
    try { Add-Result $Name 'Geçti' ((& $Body | ForEach-Object { "$_" }) -join '; ') }
    catch { Add-Result $Name 'Kaldı' $_.Exception.Message; Save-Screen "kaldi-$($results.Count)" }
}
function Assert([bool]$Ok, [string]$Message) { if (-not $Ok) { throw $Message } }
function Wait-Until([scriptblock]$Body, [int]$Seconds, [string]$What) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $r = & $Body
        if ($r) { return $r }
        if ($sw.Elapsed.TotalSeconds -ge $Seconds) { throw "$What ($Seconds sn beklendi)" }
        Start-Sleep -Milliseconds 300
    }
}

# ---------------------------------------------------------------- ekran
function Save-Screen([string]$Name, [IntPtr]$Window = [IntPtr]::Zero) {
    try {
        $b = [Windows.Forms.SystemInformation]::VirtualScreen
        if ($Window -ne [IntPtr]::Zero) {
            [Desktop]::Front($Window); Start-Sleep -Milliseconds 700
            $r = [Desktop+Rect]::new(); [void][Desktop]::GetWindowRect($Window, [ref]$r)
            $b = [Drawing.Rectangle]::Intersect($b, [Drawing.Rectangle]::FromLTRB($r.Left, $r.Top, $r.Right, $r.Bottom))
        }
        $bmp = [Drawing.Bitmap]::new($b.Width, $b.Height)
        $g = [Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size)
        $bmp.Save((Join-Path $png "$Scenario-$Name.png")); $g.Dispose(); $bmp.Dispose()
    }
    catch { Write-Host "Görüntü alınamadı ($Name): $($_.Exception.Message)" }
}

# Klasik Inno penceresi / ileti kutusu: metni eşleşen görünür pencere (metin pencerede ya da alt öğelerinde)
function Find-Dialog([string]$TextPattern, [string]$ButtonPattern) {
    foreach ($w in [Desktop]::TopLevel()) {
        if ($w.Class -like 'HwndWrapper*' -or $w.Class -in 'Shell_TrayWnd', 'Progman', 'WorkerW', 'ConsoleWindowClass', 'CabinetWClass') { continue }
        $kids = [Desktop]::Children($w.Handle)
        $all = (@($w.Text) + @($kids | ForEach-Object Text)) -join "`n"
        if ($all -notmatch $TextPattern) { continue }
        $button = $kids | Where-Object { $_.Text -match $ButtonPattern -and $_.Enabled } | Select-Object -First 1
        if ($button) { return [pscustomobject]@{ Window = $w; Button = $button; Text = $all; Buttons = @($kids | Where-Object { $_.Class -match 'Button' } | ForEach-Object Text) } }
    }
}
function Click-Dialog($Dialog) { [Desktop]::Click($Dialog.Window.Handle, $Dialog.Button.Handle) }

# WPF (kurulum ekranı ve panel): UI Automation
function Find-WpfWindow([string]$TitlePattern) {
    [Desktop]::TopLevel() | Where-Object { $_.Class -like 'HwndWrapper*' -and $_.Text -match $TitlePattern } | Select-Object -First 1
}
function Find-Element([IntPtr]$Window, [string]$NamePattern, [string]$Type) {
    $el = [Windows.Automation.AutomationElement]::FromHandle($Window)
    $cond = if ($Type) { [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::$Type) }
    else { [Windows.Automation.Condition]::TrueCondition }
    foreach ($e in $el.FindAll([Windows.Automation.TreeScope]::Descendants, $cond)) {
        try { if ($e.Current.Name -match $NamePattern -and (-not $Type -or -not $e.Current.IsOffscreen)) { return $e } } catch [Windows.Automation.ElementNotAvailableException] { }
    }
}
function Wait-Element([IntPtr]$Window, [string]$NamePattern, [string]$Type, [int]$Seconds = 20) {
    Wait-Until { Find-Element $Window $NamePattern $Type } $Seconds "Öğe bulunamadı: $NamePattern ($Type)"
}
function Invoke-Button([IntPtr]$Window, [string]$NamePattern) {
    $b = Wait-Until { $x = Find-Element $Window $NamePattern 'Button'; if ($x -and $x.Current.IsEnabled) { $x } } 20 "Etkin düğme yok: $NamePattern"
    $b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
}
function Set-Toggle([IntPtr]$Window, [string]$NamePattern, [bool]$On) {
    $p = (Wait-Element $Window $NamePattern 'CheckBox').GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)
    if (($p.Current.ToggleState -eq 'On') -ne $On) { $p.Toggle() }
}
function Open-Page([IntPtr]$Window, [string]$Name) {
    (Wait-Element $Window "^$Name$" 'RadioButton').GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    Start-Sleep -Seconds 2
}

# ---------------------------------------------------------------- Festivo süreci
function Read-Log {
    $f = Get-ChildItem (Join-Path $data 'logs') -Filter 'festivo-*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime, Name
    if ($f) { @($f | ForEach-Object { Get-Content -LiteralPath $_.FullName -Encoding UTF8 }) } else { @() }
}
$script:logStart = 0
function Get-NewLog { @(Read-Log | Select-Object -Skip $script:logStart) }
# Yarıda kalan denetimin ya da klasik sihirbazın son sayfasının açtığı Festivo tek örnek kilidini tutmasın
function Stop-Leftover {
    foreach ($p in @(Get-Process Festivo -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe })) {
        try { $ev = [Threading.EventWaitHandle]::OpenExisting("Local\Festivo.Exit.$($p.Id)"); [void]$ev.Set(); $ev.Dispose() } catch { }
        if (-not $p.WaitForExit(20000)) { Write-Host "Açık kalan Festivo zorla kapatıldı: $($p.Id)"; $p.Kill(); $p.WaitForExit() }
    }
}
function Start-Festivo([string]$Version) {
    Stop-Leftover
    $script:logStart = @(Read-Log).Count
    $p = Start-Process -FilePath $exe -PassThru
    $null = $p.Handle   # çıkış kodu sonradan okunabilsin
    [void](Wait-Until { (Get-NewLog) -match 'Ayarlar yüklendi: ' } 60 'Festivo açılışı günlüğe yazılmadı')
    Assert ([bool]((Get-NewLog) -match "Festivo başlıyor\. Sürüm $([regex]::Escape($Version))\b")) "Açılan sürüm $Version değil"
    Assert ([bool]((Get-NewLog) -match 'Ayarlar yüklendi: "?Primary')) 'Ayarlar ana dosyadan yüklenmedi'
    $w = Wait-Until { [Desktop]::TopLevel() | Where-Object { $_.Pid -eq $p.Id -and $_.Class -like 'HwndWrapper*' -and $_.Text -eq 'Festivo' } | Select-Object -First 1 } 60 'Panel açılmadı'
    Start-Sleep -Seconds 4
    [pscustomobject]@{ Process = $p; Window = $w.Handle }
}
function Stop-Festivo($Festivo) {
    $ev = [Threading.EventWaitHandle]::OpenExisting("Local\Festivo.Exit.$($Festivo.Process.Id)")
    [void]$ev.Set(); $ev.Dispose()
    Assert $Festivo.Process.WaitForExit(20000) 'Festivo kapanma isteğine uymadı'
    Assert ($Festivo.Process.ExitCode -eq 0) "Festivo çıkış kodu $($Festivo.Process.ExitCode)"
}
function Get-LogErrors { @(Get-NewLog | Where-Object { $_ -match ' \[(ERR|FTL)\] ' }) }

# ---------------------------------------------------------------- dosya ve kayıt durumu
function Get-Hashes([string]$Dir, [string]$Exclude) {
    $h = [ordered]@{}
    if (Test-Path $Dir) {
        Get-ChildItem $Dir -Recurse -File -Force | Sort-Object FullName | ForEach-Object {
            $rel = $_.FullName.Substring($Dir.Length + 1)
            if (-not $Exclude -or $rel -notmatch $Exclude) { $h[$rel] = (Get-FileHash -LiteralPath $_.FullName).Hash }
        }
    }
    $h
}
function Compare-Hashes($Before, $After) {
    @(foreach ($k in @(@($Before.Keys) + @($After.Keys) | Select-Object -Unique)) { if ($Before[$k] -ne $After[$k]) { $k } })
}
function Get-DataHashes { Get-Hashes $data '^(logs\\|panel)' }
function Get-Installed {
    $r = Get-ItemProperty 'HKCU:\Software\Festivo\Installer' -ErrorAction SilentlyContinue
    $u = Get-ItemProperty $uninstallKey -ErrorAction SilentlyContinue
    "exe=$(if (Test-Path $exe) { (Get-Item $exe).VersionInfo.ProductVersion.Trim() -replace '\+[0-9a-f]+$' } else { 'yok' }) kayıt=$(if ($r) { $r.Version } else { 'yok' }) kaldırma=$(if ($u) { $u.DisplayVersion } else { 'yok' })"
}
function Test-RunEntry { [bool]($null -ne (Get-Item $runKey -ErrorAction SilentlyContinue)?.GetValue('Festivo')) }
# "Windows ile başlat": Run kaydı + Windows'un kendi açık/kapalı işareti (StartupApproved; ilk bayt tekse Windows'tan kapatılmış)
$approvedKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
$startupName = '^Windows ile başlat$'
function Get-RunValue { (Get-Item $runKey -ErrorAction SilentlyContinue)?.GetValue('Festivo') }
function Get-ApprovedText { $v = (Get-Item $approvedKey -ErrorAction SilentlyContinue)?.GetValue('Festivo'); if ($null -eq $v) { 'yok' } else { [Convert]::ToHexString([byte[]]$v) } }
# Temiz makinede Run anahtarı hiç olmayabilir
function Set-RunHere {
    if (-not (Test-Path $runKey)) { New-Item $runKey -Force | Out-Null }
    Set-ItemProperty $runKey -Name Festivo -Value "`"$exe`" --background"
}
function Set-Approved([byte]$First) {
    if (-not (Test-Path $approvedKey)) { New-Item $approvedKey -Force | Out-Null }
    Set-ItemProperty $approvedKey -Name Festivo -Type Binary -Value ([byte[]](@($First) + @(0) * 11))
}
function Get-Toggle([IntPtr]$Window, [string]$NamePattern) {
    (Wait-Element $Window $NamePattern 'CheckBox').GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Current.ToggleState -eq 'On'
}
function Assert-RunHere { Assert ((Get-RunValue) -eq "`"$exe`" --background") "Başlangıç kaydı: $(Get-RunValue)" }
# Festivo'nun Ayarlar sayfasındaki anahtar Windows'taki gerçek durumu gösteriyor mu
function Test-AppSwitch([string]$Name, [bool]$On, [string]$Shot) {
    Test-That $Name {
        $f = Start-Festivo $script:installed
        Open-Page $f.Window 'Ayarlar'
        Save-Screen $Shot $f.Window
        $is = Get-Toggle $f.Window $startupName
        Stop-Festivo $f
        Assert ($is -eq $On) "Anahtar $(if ($is) { 'açık' } else { 'kapalı' })"
        "anahtar $(if ($On) { 'açık' } else { 'kapalı' })"
    }
}
# Windows Ayarlar > Uygulamalar > Başlangıç listesinin kendisi
function Test-WindowsList([string]$Shot) {
    try {
        Start-Process 'ms-settings:startupapps'
        $w = Wait-Until { [Desktop]::TopLevel() | Where-Object { $_.Class -eq 'ApplicationFrameWindow' } | Select-Object -First 1 } 40 'Windows Ayarlar penceresi açılmadı'
        $item = Wait-Until { Find-Element $w.Handle '^Festivo(\b|$)' '' } 40 'Listede "Festivo" görünmedi'
        try { $item.GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView(); Start-Sleep 1 } catch { }
        Save-Screen $Shot $w.Handle
        Add-Result 'Windows Ayarlar > Uygulamalar > Başlangıç listesinde "Festivo" var' 'Geçti' $item.Current.Name
    }
    catch {
        Save-Screen "$Shot-olmadi"
        Add-Result 'Windows Ayarlar > Uygulamalar > Başlangıç listesi (görsel gözlem)' 'Bulgu' $_.Exception.Message
    }
    finally { Get-Process SystemSettings -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue }
}
$script:installed = $vOld
function Assert-Version([string]$Version) {
    $s = Get-Installed
    Assert ($s -eq "exe=$Version kayıt=$Version kaldırma=$Version") "Beklenen $Version, bulunan: $s"
    $s
}
function Invoke-Silent([string]$Setup, [string]$Label, [string]$Tasks = 'startmenuicon', [switch]$PreviousTasks) {
    $taskArgument = if ($PreviousTasks) { '' } else { "/TASKS=`"$Tasks`"" }   # verilmezse Inno önceki kurulumun görevlerini kullanır
    $log = Join-Path $logs "$Label.log"
    $p = Start-Process -FilePath $Setup -ArgumentList "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /NOCANCEL /LANG=tr $taskArgument /LOG=`"$log`"" -PassThru
    $null = $p.Handle
    if (-not $p.WaitForExit(300000)) { throw "$Label 5 dakikada bitmedi" }
    [pscustomobject]@{ Code = $p.ExitCode; Log = (Get-Content $log -Raw -Encoding UTF8) }
}
# Sistem genelinde adı/değeri "Festivo" içeren her şey (dosya + HKLM). Öncesiyle karşılaştırılır.
function Get-SystemTraces {
    $t = [Collections.Generic.List[string]]::new()
    # Gizli/sistem dosyaları dâhil; yalnız bağlantı noktaları (junction) atlanır, döngü olmasın
    $deep = [IO.EnumerationOptions]@{ RecurseSubdirectories = $true; IgnoreInaccessible = $true; AttributesToSkip = [IO.FileAttributes]::ReparsePoint; MatchCasing = 'CaseInsensitive' }
    foreach ($d in $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:PUBLIC, 'C:\Users\Default') {
        if (Test-Path $d) { foreach ($f in [IO.Directory]::EnumerateFileSystemEntries($d, '*Festivo*', $deep)) { $t.Add($f) } }
    }
    foreach ($d in $env:WINDIR, "$env:WINDIR\System32", "$env:WINDIR\SysWOW64", "$env:WINDIR\System32\Tasks", "$env:WINDIR\Prefetch", 'C:\') {
        Get-ChildItem $d -Force -Filter '*Festivo*' -ErrorAction SilentlyContinue | ForEach-Object { $t.Add($_.FullName) }
    }
    foreach ($hive in 'SOFTWARE', 'SYSTEM\CurrentControlSet') { foreach ($f in [RegistryScan]::Find($hive, 'Festivo')) { $t.Add($f) } }
    @($t | Select-Object -Unique)
}
# Windows'un, çalıştırılan her program için kendisinin tuttuğu kayıtlar (kurulumun yazdığı iz değildir)
$windowsOwn = '\\bam\\|AppCompat|\\Prefetch\\|Windows Defender|Windows\\WER|Diagnostics|Windows Search|\\Tracing\\|\\Microsoft\\RADAR|SrumTelemetry|FirewallRules'
function Test-SystemTraces([string]$Name, $Before) {
    Test-That $Name {
        $new = @(Get-SystemTraces | Where-Object { $_ -notin $Before })
        $new | Set-Content (Join-Path $logs "sistem-izleri-$($results.Count).txt") -Encoding utf8
        $own = @($new | Where-Object { $_ -match $windowsOwn })
        $bad = @($new | Where-Object { $_ -notmatch $windowsOwn })
        Assert ($bad.Count -eq 0) ("Sistem genelinde iz: " + ($bad -join ' | '))
        "Program Files, ProgramData, Public, Windows ve HKLM'de Festivo izi yok"
        if ($own.Count) { "Windows'un kendi çalıştırma kaydı: $($own.Count)" }
    }
}

# ---------------------------------------------------------------- ortak adımlar
function Install-Old {
    $r = Invoke-Silent $setupOld "kur-$vOld"
    Test-That "$vOld sessiz kurulum" { Assert ($r.Code -eq 0) "Çıkış kodu $($r.Code)"; Assert-Version $vOld }
}
# Ayar + profil + tasarım + fotoğraf: uygulamanın depolama koduyla önceden yazılmış örnek veri kopyalanır; kurulu eski sürüm açılır, veriyi okuduğu görülür,
# panelden bir profil daha kaydedilir ve Festivo kapatılır. Karşılaştırmanın temeli eski sürümün bıraktığı hâldir.
function New-UserData {
    if ($env:KARSILASTIRMA -eq 'panel') {
        # Festivo'nun paneli açılır, betik pencereye hiç dokunmaz: öğe araması ve görüntü yok, süsler kapalı
        if (Test-Path $data) { Remove-Item $data -Recurse -Force }
        Copy-Item $Seed $data -Recurse
        $s = Join-Path $data 'settings.json'
        [IO.File]::WriteAllText($s, [IO.File]::ReadAllText($s).Replace('"decorationsVisible": true', '"decorationsVisible": false'))
        $b = Start-Process $exe -PassThru
        Start-Sleep -Seconds 60
        $b.Refresh(); Write-Host "PANEL BITTI calisiyor=$(-not $b.HasExited) pencere=$($b.MainWindowHandle -ne 0) islemci=$([int]$b.TotalProcessorTime.TotalSeconds) sn"; exit 0
    }
    if ($env:KARSILASTIRMA -eq 'yuk') {
        # Festivo kurulu ama hiç açılmaz: aynı anda boş bir WPF penceresi açılır, aynı görüntü ve öğe arama işleri yapılır
        Set-Content (Join-Path $Out 'pencere.txt') 'acik'
        # Festivo gibi: kullanıcı klasörüne konmuş, imzasız, bu makinede ilk kez çalışan program
        $own = Join-Path $env:LOCALAPPDATA 'Programs\YeniProgram'; Copy-Item yeni $own -Recurse
        $b = Start-Process (Join-Path $own 'YeniProgram.exe') -PassThru -ArgumentList '60', '200', '2'
        $w = Wait-Until { [Desktop]::TopLevel() | Where-Object { $_.Pid -eq $b.Id -and $_.Text -eq 'Bos pencere' } | Select-Object -First 1 } 60 'Boş pencere açılmadı'
        Start-Sleep -Seconds 4
        Save-Screen 'bos-pencere' $w.Handle
        [void](Wait-Element $w.Handle '^Dugme$' 'Button')
        Save-Screen 'bos-pencere-2' $w.Handle
        [void]$b.WaitForExit(90000)
        Remove-Item (Join-Path $Out 'pencere.txt')
        Write-Host 'BOS PENCERE BITTI'; exit 0
    }
    if (Test-Path $data) { Remove-Item $data -Recurse -Force }
    Copy-Item $Seed $data -Recurse
    if ($env:KARSILASTIRMA -eq 'tam') { $s = Join-Path $data 'settings.json'; [IO.File]::WriteAllText($s, [IO.File]::ReadAllText($s).Replace('"decorationsVisible": true', '"decorationsVisible": false')) }
    Test-That "$vOld veriyi okuyor; panelden profil kaydedildi" {
        $f = Start-Festivo $vOld
        Save-Screen "panel-$vOld" $f.Window
        Open-Page $f.Window 'Profiller'
        [void](Wait-Element $f.Window 'Yükseltme profili Ağaç' '')
        (Wait-Element $f.Window '^Yeni profil adı$' 'Edit').GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($uiProfile)
        Invoke-Button $f.Window '^Yeni profil olarak kaydet$'
        [void](Wait-Element $f.Window "^$uiProfile$" '')
        Start-Sleep -Seconds 2
        Save-Screen "profiller-$vOld" $f.Window
        Stop-Festivo $f
        $e = @(Get-LogErrors); Assert ($e.Count -eq 0) ($e -join ' | ')
        "$(@(Get-ChildItem (Join-Path $data 'profiles') -Filter *.json).Count) profil, $(@(Get-ChildItem (Join-Path $data 'ornament-photos')).Count) fotoğraf"
    }
    if ($env:KARSILASTIRMA -eq 'tam') { Write-Host 'TAM BITTI'; exit 0 }
    if (Test-Path $baseline) { Remove-Item $baseline -Recurse -Force }
    New-Item -ItemType Directory $baseline | Out-Null
    foreach ($n in 'settings.json', 'profiles', 'ornament-photos') { Copy-Item (Join-Path $data $n) $baseline -Recurse }
}
# Yeni sürümün ekleyebileceği alanlar yeni-alanlar.json'dadır; silinen, değişen ya da listede olmayan her değer denemeyi düşürür.
function Test-DataContent([string]$Name) {
    Test-That $Name {
        $added = [Collections.Generic.List[string]]::new()
        $diff = @([JsonDiff]::Files((Join-Path $baseline 'settings.json'), (Join-Path $data 'settings.json'), (Join-Path $PSScriptRoot 'yeni-alanlar.json'), $added) | ForEach-Object { "settings.json$_" })
        foreach ($d in 'profiles', 'ornament-photos') { $diff += @(Compare-Hashes (Get-Hashes (Join-Path $baseline $d)) (Get-Hashes (Join-Path $data $d)) | ForEach-Object { "$d\$_ değişti" }) }
        Assert ($diff.Count -eq 0) (($diff | Select-Object -First 8) -join ' | ')
        "ayarlar, tasarım, 3 profil ve fotoğraf aynı$(if ($added.Count) { " (yeni alan: $($added -join ', '))" })"
    }
}
function Select-Hashes($Hashes, [string]$Pattern) { $h = [ordered]@{}; foreach ($k in $Hashes.Keys) { if ($k -match $Pattern) { $h[$k] = $Hashes[$k] } }; $h }
# -Subset: yalnız $Before'daki dosyalar (güncelleme kendi kayıtlarını ekler)
function Test-DataBytes([string]$Name, $Before, [switch]$SettingsMayChange, [switch]$Subset) {
    Test-That $Name {
        $now = Get-DataHashes; $diff = @(Compare-Hashes $Before $now)
        if ($Subset) { $diff = @($diff | Where-Object { $_ -in $Before.Keys }) }
        if ($SettingsMayChange) { $diff = @($diff | Where-Object { $_ -notmatch '^settings\.json(\.bak)?$' }) }
        Assert ($diff.Count -eq 0) ("Değişen dosya: " + ($diff -join ', '))
        "$($Before.Count) dosyanın SHA-256 değeri aynı$(if ($SettingsMayChange) { ' (settings.json içerik olarak denetlendi)' })"
    }
}
function Test-Opens([string]$Version, [string]$Shot) {
    Test-That "$Version açılıyor ve verileri okuyor" {
        $f = Start-Festivo $Version
        Save-Screen "$Shot-panel" $f.Window
        Open-Page $f.Window 'Profiller'
        foreach ($n in 'Yükseltme profili Ağaç', 'İkinci profil', $uiProfile) { [void](Wait-Element $f.Window $n '') }
        Save-Screen "$Shot-profiller" $f.Window
        Open-Page $f.Window 'Ağaç Stüdyosu'
        Save-Screen "$Shot-agac" $f.Window
        Save-Screen "$Shot-masaustu"
        Stop-Festivo $f
        $e = @(Get-LogErrors)
        Assert ($e.Count -eq 0) ("Günlükte hata: " + ($e -join ' | '))
        'panel açıldı, 3 profil listede, günlükte hata yok'
    }
    Test-DataContent "$Version kapandıktan sonra veriler aynı"
}
function Test-InstalledFiles {
    $list = @((Get-Content $Expected -Raw -Encoding UTF8 | ConvertFrom-Json).($script:installed))   # her sürümün kendi listesi
    Assert ($list.Count -gt 0) "Beklenen dosya listesi yok: $script:installed"
    foreach ($group in $list | Group-Object grup) {
        Test-That "Kurulan klasörde $($group.Name)" {
            $bad = @(foreach ($f in $group.Group) {
                $p = Join-Path $app $f.yol
                if (-not (Test-Path -LiteralPath $p)) { "$($f.yol) yok" }
                elseif ((Get-FileHash -LiteralPath $p).Hash -ne $f.sha256) { "$($f.yol) farklı" }
            })
            Assert ($bad.Count -eq 0) ($bad -join ' | ')
            if ($group.Count -le 4) { $group.Group.yol -join ', ' } else { "$($group.Count) dosya, içerikleri doğru" }
        }
    }
}

# Kurulum dosyasını etkileşimli açar; Festivo ekranı mı klasik sihirbaz mı geldiğini döndürür.
function Open-Setup([string]$Setup, [string]$Label) {
    $p = Start-Process -FilePath $Setup -ArgumentList "/LANG=tr /LOG=`"$(Join-Path $logs "$Label.log")`"" -PassThru
    $null = $p.Handle
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt 90) {
        $w = Find-WpfWindow 'Festivo kurulumu'
        if ($w) { return [pscustomobject]@{ Process = $p; Window = $w.Handle; Kind = 'festivo' } }
        if (Find-Dialog 'Festivo' 'kabul ediyorum') { return [pscustomobject]@{ Process = $p; Window = [IntPtr]::Zero; Kind = 'klasik' } }
        Start-Sleep -Milliseconds 500
    }
    [pscustomobject]@{ Process = $p; Window = [IntPtr]::Zero; Kind = "hiçbiri (süreç $(if ($p.HasExited) { "bitti, kod $($p.ExitCode)" } else { 'sürüyor' }))" }
}
function Stop-Setup { Get-Process 'Festivo-Setup*' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep -Seconds 2 }
# Teşhis: kurulum ekranı neden açılmadı? Uygulama değişmez; .NET başlangıç kancası atılan istisnaları dosyaya yazar.
function Get-SetupUiFailure([string]$Setup, [string]$Prefix) {
    $dll = Join-Path ([IO.Path]::GetTempPath()) 'teshis-kancasi.dll'
    if (-not (Test-Path $dll)) {
        Add-Type -OutputAssembly $dll -TypeDefinition @'
using System;
using System.IO;
internal class StartupHook
{
    [ThreadStatic] private static bool busy;
    public static void Initialize()
    {
        var file = Environment.GetEnvironmentVariable("FESTIVO_CI_TESHIS");
        void Write(string s) { if (busy) return; busy = true; try { File.AppendAllText(file, s + "\n"); } catch { } finally { busy = false; } }
        Write("BASLADI " + Environment.CommandLine);
        AppDomain.CurrentDomain.FirstChanceException += (o, e) => Write("ISTISNA " + e.Exception);
        AppDomain.CurrentDomain.ProcessExit += (o, e) => Write("CIKIS " + Environment.ExitCode);
    }
}
'@
    }
    $file = Join-Path $logs "$Prefix-teshis.txt"
    $env:FESTIVO_CI_TESHIS = $file; $env:DOTNET_STARTUP_HOOKS = $dll
    try { $again = Open-Setup $Setup "$Prefix-teshis-kurulum"; Save-Screen "$Prefix-teshis" }
    finally { $env:DOTNET_STARTUP_HOOKS = $null; $env:FESTIVO_CI_TESHIS = $null; Stop-Setup }
    $why = if (Test-Path $file) { @(Get-Content $file | Where-Object { $_ -match '^(ISTISNA|CIKIS)' }) -join ' / ' } else { 'kurulum ekranı süreci hiç başlamadı' }
    "ikinci deneme: $($again.Kind); $($why.Substring(0, [Math]::Min(900, $why.Length)))"
}

# Festivo kurulum ekranını açar, sözleşmeyi kabul eder ve kurulumu başlatır. Dönen: süreç + pencere; ekran açılmazsa $null.
function Start-SetupUi([string]$Setup, [string]$Prefix, [switch]$AllPages) {
    $o = Open-Setup $Setup "$Prefix-ekran"
    if ($o.Kind -ne 'festivo') {
        Save-Screen "$Prefix-ekran-acilmadi"
        Stop-Setup
        Add-Result "Festivo kurulum ekranı açılıyor ($Prefix)" 'Kaldı' "Gelen: $($o.Kind); $(Get-SetupUiFailure $Setup $Prefix)"
        return $null
    }
    $p = $o.Process; $w = $o.Window
    Add-Result "Festivo kurulum ekranı açılıyor ($Prefix)" 'Geçti'
    Start-Sleep -Seconds 4
    Save-Screen "$Prefix-1-karsilama" $w
    $action = '^(Kur|Güncelle)$'; $acceptHint = '^Devam etmek için lisans sözleşmesini kabul et\.$'
    if ($AllPages) {
        Test-That 'Sözleşme kabul edilmeden kurulum başlamıyor' {
            Assert (-not (Wait-Element $w $action 'Button').Current.IsEnabled) 'Kur düğmesi kabulden önce etkin'
        }
        Test-That 'Kur soluk dururken sözleşme ipucu görünüyor' { [void](Wait-Element $w $acceptHint 'Text') }
        Invoke-Button $w '^Seçenekler$'; Start-Sleep 1
        Test-That 'Seçenekler sayfasında da sözleşme ipucu görünüyor' { [void](Wait-Element $w $acceptHint 'Text') }
        Save-Screen "$Prefix-2-secenekler" $w
        Invoke-Button $w '^Geri$'; Start-Sleep 1
    }
    Invoke-Button $w '^Gizlilik ve lisans$'; Start-Sleep 1
    Save-Screen "$Prefix-3-sozlesme" $w
    if ($AllPages) {
        Test-That 'Sözleşme ekranında lisans metni ve içindekiler var' { [void](Wait-Element $w '^1\. Amaç ve kapsam$' 'ListItem') }
        Test-That 'Gizlilik sekmesi politikanın tamamını gösteriyor' {
            (Wait-Element $w '^Gizlilik$' 'TabItem').GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select(); Start-Sleep 1
            [void](Wait-Element $w '^1\. Veri sorumlusunun kimliği$' 'ListItem')
        }
        Save-Screen "$Prefix-3b-gizlilik" $w
    }
    Set-Toggle $w 'Lisans sözleşmesini okudum' $true; Start-Sleep 1
    Save-Screen "$Prefix-4-kabul" $w
    Invoke-Button $w '^Geri$'; Start-Sleep 1
    if ($AllPages) {
        Save-Screen "$Prefix-4b-kabulden-sonra" $w
        Test-That 'Kabulden sonra ipucu kalktı, Kur etkin' {
            Assert (-not (Find-Element $w $acceptHint 'Text')) 'İpucu hâlâ görünüyor'
            Assert (Wait-Element $w $action 'Button').Current.IsEnabled 'Kur düğmesi etkin değil'
        }
    }
    Invoke-Button $w $action
    [pscustomobject]@{ Process = $p; Window = $w }
}
function Complete-SetupUi($Ui, [string]$Prefix, [bool]$ExpectStartup = $false, [switch]$TurnOnStartup) {
    Start-Sleep -Seconds 2
    Save-Screen "$Prefix-5-kuruluyor" $Ui.Window
    [void](Wait-Element $Ui.Window '^Bitir$' 'Button' 240)
    Save-Screen "$Prefix-6-bitti" $Ui.Window
    # Son ekrandaki "Windows ile başlat": yeni kurulumda kapalı, yükseltmede kullanıcının seçimi; dokunulmazsa kayıt değişmez
    $is = Get-Toggle $Ui.Window $startupName
    Assert ($is -eq $ExpectStartup) "Son ekranda Windows ile başlat $(if ($is) { 'açık' } else { 'kapalı' }) geldi"
    Assert ((Test-RunEntry) -eq $ExpectStartup) 'Son ekran açılınca başlangıç kaydı beklenenden farklı'
    if ($TurnOnStartup) {
        Set-Toggle $Ui.Window $startupName $true; Start-Sleep 1; Assert-RunHere
        Set-Toggle $Ui.Window $startupName $false; Start-Sleep 1; Assert (-not (Test-RunEntry)) 'Kapatınca kayıt silinmedi'
        Set-Toggle $Ui.Window $startupName $true; Start-Sleep 1; Assert-RunHere
        Save-Screen "$Prefix-7-baslangic-acik" $Ui.Window
    }
    Set-Toggle $Ui.Window "^Festivo'yu şimdi aç$" $false
    Invoke-Button $Ui.Window '^Bitir$'
    Assert $Ui.Process.WaitForExit(30000) 'Kurulum süreci kapanmadı'
}

# Klasik sihirbaz: sözleşmeyi kabul edip ilerler. Dönen: "Festivo açık" iletisi (varsa) ya da kurulum bitince süreç.
function Step-Classic($Process, [string]$Label, [int]$Seconds = 240) {
    $sw = [Diagnostics.Stopwatch]::StartNew(); $accepted = $false; $n = 0
    while ($sw.Elapsed.TotalSeconds -lt $Seconds) {
        if ($Process.HasExited) { return [pscustomobject]@{ Process = $Process; Dialog = $null } }
        $d = Find-Dialog 'Festivo açık' '^(Retry|Yeniden dene)$'
        if ($d) { return [pscustomobject]@{ Process = $Process; Dialog = $d } }
        $accept = if (-not $accepted) { Find-Dialog 'Festivo' 'kabul ediyorum' }
        if ($accept) { Click-Dialog $accept; $accepted = $true; Start-Sleep 1; Save-Screen "$Label-sozlesme" $accept.Window.Handle }
        $next = Find-Dialog 'Festivo' '^(İleri.*|Kur|Sonraki.*|Bitti|Son|Bitir)$'
        if ($next) { $n++; Save-Screen "$Label-sayfa-$n" $next.Window.Handle; Click-Dialog $next }
        Start-Sleep -Milliseconds 1200
    }
    throw "Klasik sihirbaz $Seconds sn içinde bitmedi"
}
function Start-Classic([string]$Setup, [string]$Label) {
    $p = Start-Process -FilePath $Setup -ArgumentList "/NOFESTIVOUI /LANG=tr /LOG=`"$(Join-Path $logs "$Label.log")`"" -PassThru
    $null = $p.Handle
    Step-Classic $p $Label
}
# Etkileşimli kurulum: Festivo ekranı; açılmazsa (ayrıca "Kaldı" yazılır) kullanıcının göreceği klasik sihirbaz
function Install-Interactive($Ui, [string]$Setup, [string]$Prefix, [bool]$ExpectStartup = $false, [switch]$TurnOnStartup) {
    if ($Ui) { Complete-SetupUi $Ui $Prefix $ExpectStartup -TurnOnStartup:$TurnOnStartup; return 'Festivo kurulum ekranıyla' }
    $c = Start-Classic $Setup "$Prefix-klasik"
    Assert ($null -eq $c.Dialog) '"Festivo açık" iletisi çıktı: Festivo kapanmadı'
    Assert ($c.Process.ExitCode -eq 0) "Çıkış kodu $($c.Process.ExitCode)"
    Start-Sleep -Seconds 5; Stop-Leftover
    throw 'Festivo kurulum ekranı yerine klasik sihirbaza geçildi (kurulum bununla tamamlandı)'
}

# Kaldırıcı: ileti kutularını yanıtlar. $DeleteData → "veriler de silinsin mi" sorusuna Evet/Hayır.
function Invoke-Uninstall([bool]$DeleteData, [string]$Shot) {
    $un = Join-Path $app 'unins000.exe'
    Start-Process -FilePath $un -ArgumentList "/LOG=`"$(Join-Path $logs "$Shot.log")`"" | Out-Null
    $d = Wait-Until { Find-Dialog 'Festivo' '^(Yes|Evet)$' } 60 'Kaldırma onayı görünmedi'
    Save-Screen "$Shot-1-onay" $d.Window.Handle
    if ($d.Text -notmatch 'silinsin mi') { Click-Dialog $d }
    $d = Wait-Until { Find-Dialog 'silinsin mi' $(if ($DeleteData) { '^(Yes|Evet)$' } else { '^(No|Hayır)$' }) } 60 'Veri sorusu görünmedi'
    Save-Screen "$Shot-2-veri-sorusu" $d.Window.Handle
    Click-Dialog $d
    $d = Wait-Until { Find-Dialog 'Festivo' '^(OK|Tamam)$' } 90 'Kaldırma sonucu görünmedi'
    Save-Screen "$Shot-3-sonuc" $d.Window.Handle
    Click-Dialog $d
    Wait-Gone
}
function Wait-Gone { [void](Wait-Until { -not (Test-Path (Join-Path $app 'unins000.exe')) } 90 'Kaldırıcı bitmedi'); Start-Sleep -Seconds 3 }
function Test-Removed([string]$Name) {
    Test-That $Name {
        $left = @($app, 'HKCU:\Software\Festivo', 'HKCU:\Software\Classes\.festivo', 'HKCU:\Software\Classes\Festivo.Design', $uninstallKey, $startMenu, $desktopLink | Where-Object { Test-Path $_ })
        if (Test-RunEntry) { $left += "$runKey\Festivo" }
        if ((Get-ApprovedText) -ne 'yok') { $left += "$approvedKey\Festivo" }
        Assert ($left.Count -eq 0) ("Kalan: " + ($left -join ', '))
        'program klasörü, kısayollar, HKCU kayıtları (dosya türü dâhil) ve başlangıç kaydı silinmiş'
    }
}

# Yönetici olarak açılma (GUV-01): tam belirteç taklidiyle derlenen kurulum 7 dilde iletiyi gösterir, hiçbir şey çıkarmadan kapanır.
function Test-RunAsAdmin {
    $probe = Join-Path $PSScriptRoot 'Festivo-Setup-yonetici.exe'
    $texts = Get-Content (Join-Path $PSScriptRoot 'yonetici-iletisi.json') -Raw -Encoding utf8 | ConvertFrom-Json
    foreach ($lang in $texts.PSObject.Properties) {
        Test-That "Yönetici olarak açılınca ileti gösterip kapanıyor ($($lang.Name))" {
            # /NOFESTIVOUI bir dilde: klasik sihirbaz yolu da kapalı olmalı
            $log = Join-Path $logs "yonetici-$($lang.Name).log"
            $p = Start-Process $probe -PassThru -ArgumentList "/LANG=$($lang.Name) /LOG=`"$log`" $(if ($lang.Name -eq 'en') { '/NOFESTIVOUI' })"
            $null = $p.Handle
            try {
                $first = ($lang.Value -split "`n")[0]
                $d = Wait-Until { Find-Dialog ([regex]::Escape($first)) '.' } 30 'İleti görünmedi'
                Assert ((($d.Text -replace '\s+', ' ')).Contains(($lang.Value -replace '\s+', ' '))) "İleti eksik: $($d.Text)"
                Save-Screen "yonetici-$($lang.Name)" $d.Window.Handle
                Click-Dialog $d
                Assert ($p.WaitForExit(15000)) 'Kurulum kapanmadı'
            }
            finally { if (-not $p.HasExited) { $p.Kill($true) } }
            Assert ($p.ExitCode -eq 1) "Çıkış kodu $($p.ExitCode)"
            Assert (-not (Test-Path $app) -and -not (Test-Path 'HKCU:\Software\Festivo')) 'Kurulum iz bıraktı'
            Assert (Select-String -LiteralPath $log -Pattern 'hiçbir dosya çıkarılmadan durdu' -Quiet) 'Günlükte durma kaydı yok'
            "ileti tam, çıkış kodu 1, iz yok"
        }
    }
    Test-That 'Yönetici olarak açılan sessiz kurulum engellenmiyor' {
        $dir = Join-Path $env:TEMP 'festivo-yonetici-sessiz'
        $p = Start-Process $probe -PassThru -Wait -ArgumentList "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /PORTABLE=1 /DIR=`"$dir`" /LOG=`"$(Join-Path $logs 'yonetici-sessiz.log')`""
        Assert ($p.ExitCode -eq 0 -and (Test-Path (Join-Path $dir 'Festivo.exe'))) "Çıkış kodu $($p.ExitCode)"
        Remove-Item $dir -Recurse -Force
        'çıkış kodu 0'
    }
}

# ---------------------------------------------------------------- senaryolar
try {
    [void][Desktop]::SetProcessDPIAware()
    Write-Host "Çözünürlük değişikliği: $([Desktop]::SetResolution(1920, 1080)) (0 = tamam) → $([Windows.Forms.SystemInformation]::VirtualScreen)"
    (New-Object -ComObject Shell.Application).MinimizeAll(); Start-Sleep 1
    Save-Screen 'baslangic'
    $os = Get-CimInstance Win32_OperatingSystem
    "$($os.Caption) $($os.Version), kullanıcı $env:USERNAME, dil $((Get-UICulture).Name)" | Tee-Object (Join-Path $logs 'makine.txt') | Write-Host
    Test-That 'Temiz makine (Festivo kurulu değil)' {
        Assert (-not (Test-Path $app) -and -not (Test-Path $data) -and -not (Test-Path 'HKCU:\Software\Festivo')) 'Önceden Festivo izi var'
        "$($os.Caption) $($os.Version)"
    }

    switch ($Scenario) {
        'kapali' {
            $traces = @(Get-SystemTraces)
            Test-That 'Kurulum dosyaları yönetici izni istemiyor (bildirim asInvoker)' {
                foreach ($s in $setupOld, $setupNew) {
                    $levels = @([regex]::Matches([Text.Encoding]::Latin1.GetString([IO.File]::ReadAllBytes($s)), 'requestedExecutionLevel\s+level="(\w+)"') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
                    Assert (($levels -join ',') -eq 'asInvoker') "$(Split-Path $s -Leaf): $($levels -join ',')"
                }
                'asInvoker'
            }
            Test-RunAsAdmin
            $ui = Start-SetupUi $setupOld 'kurulum' -AllPages
            Test-That 'Hep yönetici yetkisiyle çalışan makinede kurulum engellenmiyor' {
                Assert ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) 'Deneme kullanıcısı yükseltilmiş yönetici değil'
                $lua = Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' EnableLUA
                Assert (Select-String -LiteralPath (Join-Path $logs 'kurulum-ekran.log') -Pattern 'Yetki belirteci türü: 1$' -Quiet) 'Belirteç türü 1 değil'
                Assert ($null -ne $ui) 'Kurulum ekranı açılmadı'
                "EnableLUA=$lua, belirteç türü 1 (varsayılan), Festivo ekranı açıldı"
            }
            Test-That "$vOld etkileşimli kuruldu" { Install-Interactive $ui $setupOld 'kurulum' -TurnOnStartup; Assert-Version $vOld }
            Test-That 'Son ekrandaki Windows ile başlat: varsayılan kapalı, açınca kayıt oluştu' {
                Assert-RunHere
                $v = (Get-Item $exe).VersionInfo
                Assert ($v.FileDescription -eq 'Festivo') "Listede görünecek ad: $($v.FileDescription)"
                Assert ($null -ne [Drawing.Icon]::ExtractAssociatedIcon($exe)) 'Festivo.exe simgesi yok'
                'kapalı geldi, kayıt yoktu; aç-kapa-aç denendi; ad "Festivo", simge var'
            }
            Test-WindowsList 'windows-baslangic-listesi'
            Test-InstalledFiles
            Test-SystemTraces 'Kurulumdan sonra sistem genelinde iz yok' $traces
            New-UserData
            Test-AppSwitch 'Kurulumda açılan başlangıç Festivo ayarında açık görünüyor' $true 'ayar-acik'
            Set-Approved 3   # Windows Ayarlar'da anahtarı kapatmanın yaptığı iş
            Test-AppSwitch 'Windows''tan kapatılınca Festivo ayarı kapalı gösteriyor' $false 'ayar-windowstan-kapali'
            Set-Approved 2
            Test-AppSwitch 'Windows''tan yeniden açılınca Festivo ayarı açık gösteriyor' $true 'ayar-yeniden-acik'
            foreach ($n in 'settings.json', 'profiles', 'ornament-photos') { Remove-Item (Join-Path $baseline $n) -Recurse -Force; Copy-Item (Join-Path $data $n) $baseline -Recurse }
            $before = Get-DataHashes
            $r = Invoke-Silent $setupNew "yukselt-$vNew" -PreviousTasks
            $script:installed = $vNew
            Test-That 'Yükseltme açık başlangıç seçimini korudu' { Assert-RunHere; Assert ((Get-ApprovedText) -eq '020000000000000000000000') (Get-ApprovedText); 'kayıt aynı' }
            Test-That "Festivo kapalıyken $vNew sessiz yükseltme" { Assert ($r.Code -eq 0) "Çıkış kodu $($r.Code)"; 'çıkış kodu 0'; Assert-Version $vNew }
            Test-DataBytes 'Yükseltmeden sonra veriler birebir aynı' $before
            Test-InstalledFiles
            Test-That '.festivo dosyaları kurulu Festivo ile açılıyor' {
                $type = (Get-Item 'HKCU:\Software\Classes\.festivo' -ErrorAction SilentlyContinue)?.GetValue('')
                $command = (Get-Item 'HKCU:\Software\Classes\Festivo.Design\shell\open\command' -ErrorAction SilentlyContinue)?.GetValue('')
                Assert ($type -eq 'Festivo.Design' -and $command -eq "`"$exe`" `"%1`"") "tür: $type, komut: $command"; $command
            }
            Test-Opens $vNew 'yukseltme-sonrasi'
        }
        'acik-sessiz' {
            Install-Old
            New-UserData
            $before = Get-DataHashes
            $f = Start-Festivo $vOld
            Set-RunHere; Set-Approved 3
            $r = Invoke-Silent $setupNew "yukselt-$vNew"
            Test-That 'Windows''tan kapatılmış başlangıç yükseltmede kapalı kaldı' { Assert-RunHere; Assert ((Get-ApprovedText) -eq '030000000000000000000000') (Get-ApprovedText); 'Windows işareti (03) aynı' }
            Remove-ItemProperty $runKey -Name Festivo; Remove-ItemProperty $approvedKey -Name Festivo
            Test-That "Festivo açıkken $vNew sessiz yükseltme" { Assert ($r.Code -eq 0) "Çıkış kodu $($r.Code)"; 'çıkış kodu 0'; Assert-Version $vNew }
            Test-That 'Festivo nazikçe kapandı' {
                Assert $f.Process.WaitForExit(5000) 'Festivo hâlâ açık'
                Assert ($f.Process.ExitCode -eq 0) "Çıkış kodu $($f.Process.ExitCode) (zorla kapatılmış olabilir)"
                Assert ($r.Log -match 'Festivo sürecine kapanma isteği gönderildi') 'Kurulum günlüğünde kapanma isteği yok'
                Assert ([bool]((Get-NewLog) -match 'Festivo kapanıyor\.')) 'Uygulama günlüğünde temiz kapanış yok'
                'kapanma isteği gönderildi, uygulama kendi kapandı (kod 0)'
            }
            Test-DataBytes 'Yükseltmeden sonra profiller ve fotoğraf birebir aynı' $before -SettingsMayChange
            Test-DataContent 'Yükseltmeden sonra ayarlar ve tasarım aynı'
            Test-Opens $vNew 'yukseltme-sonrasi'
        }
        'acik-ekranli' {
            Install-Old
            New-UserData
            $before = Get-DataHashes
            $f = Start-Festivo $vOld
            $ui = Start-SetupUi $setupNew 'guncelleme'
            Test-That "Festivo açıkken etkileşimli $vNew yükseltmesi" { Install-Interactive $ui $setupNew 'guncelleme'; Assert-Version $vNew }
            Test-That 'Kapalı başlangıç seçimi ekranlı yükseltmede kapalı kaldı' { Assert (-not (Test-RunEntry)) 'Başlangıç kaydı oluştu'; 'kayıt yok' }
            Test-That 'Festivo nazikçe kapandı' {
                Assert $f.Process.WaitForExit(5000) 'Festivo hâlâ açık'
                Assert ($f.Process.ExitCode -eq 0) "Çıkış kodu $($f.Process.ExitCode) (zorla kapatılmış olabilir)"
                Assert ([bool]((Get-NewLog) -match 'Festivo kapanıyor\.')) 'Uygulama günlüğünde temiz kapanış yok'
                'uygulama kendi kapandı (kod 0)'
            }
            Test-DataBytes 'Yükseltmeden sonra profiller ve fotoğraf birebir aynı' $before -SettingsMayChange
            Test-DataContent 'Yükseltmeden sonra ayarlar ve tasarım aynı'
            Test-That 'Kurulum günlüğü %TEMP% klasöründe (gizlilik politikası 4.1)' {
                $l = @(Get-ChildItem ([IO.Path]::GetTempPath()) -Filter 'Festivo-Setup-*.log'); Assert ($l.Count -gt 0) 'Günlük yok'
                $l | Copy-Item -Destination $logs; $l.Name
            }
            Test-Opens $vNew 'yukseltme-sonrasi'
        }
        'kapanmiyor' {
            Install-Old
            New-UserData
            $before = Get-DataHashes; $appBefore = Get-Hashes $app
            function Test-OldIntact([string]$When) {
                Test-That "$When eski sürüm bozulmadı" {
                    $diff = @(Compare-Hashes $appBefore (Get-Hashes $app))
                    Assert ($diff.Count -eq 0) ("Değişen program dosyası: " + ($diff -join ', '))
                    "$($appBefore.Count) program dosyası aynı"; Assert-Version $vOld
                }
                Test-DataBytes "$When veriler aynı" $before -SettingsMayChange
            }
            # Gerçek Festivo süreci dondurulur: kapanma isteğini alır ama yanıtlayamaz.
            $f = Start-Festivo $vOld
            Assert ([Desktop]::Suspend($f.Process.Handle) -eq 0) 'Süreç dondurulamadı'

            $r = Invoke-Silent $setupNew 'sessiz-kapanmiyor'
            Test-That 'Kapanmayan Festivo: sessiz kurulum kod 7 ile durdu' {
                Assert ($r.Code -eq 7) "Çıkış kodu $($r.Code)"
                Assert ($r.Log -match 'Festivo kapanmadı; sessiz kurulum dosyalara dokunmadan durdu') 'Günlükte beklenen satır yok'
                Assert (-not $f.Process.HasExited) 'Festivo zorla kapatılmış'
                'çıkış kodu 7, Festivo zorla kapatılmadı'
            }
            Test-OldIntact 'Sessiz kurulum durunca'

            # Klasik sihirbaz: ileti kutusunda Yeniden dene / İptal
            Test-That 'Kapanmayan Festivo: klasik kurulumda Yeniden dene / İptal görünüyor' {
                $c = Start-Classic $setupNew 'klasik-iptal'
                Assert ($null -ne $c.Dialog) 'Klasik sihirbazda "Festivo açık" iletisi görünmedi'
                Save-Screen 'klasik-iletisi' $c.Dialog.Window.Handle
                $b = @($c.Dialog.Buttons)
                Assert ([bool]($b -match '^(Retry|Yeniden dene)$') -and [bool]($b -match '^(Cancel|İptal)$')) "Düğmeler: $($b -join ', ')"
                "düğmeler: $($b -join ' / ') (Windows dilinde)"
                Click-Dialog (Find-Dialog 'Festivo açık' '^(Cancel|İptal)$')
                Start-Sleep -Seconds 3
                Save-Screen 'klasik-iptal-sonrasi'
                $sw = [Diagnostics.Stopwatch]::StartNew()
                while (-not $c.Process.WaitForExit(1000) -and $sw.Elapsed.TotalSeconds -lt 60) {
                    $q = Find-Dialog 'Festivo' '^(Yes|Evet)$'
                    if (-not $q) { $q = Find-Dialog 'Festivo' '^(Cancel|İptal|Kapat|Bitti|Son|Bitir)$' }
                    if ($q) { Click-Dialog $q }
                }
                Assert $c.Process.HasExited 'İptalden sonra kurulum kapanmadı'
                "iptal çıkış kodu $($c.Process.ExitCode)"
            }
            Test-OldIntact 'Klasik kurulum iptal edilince'

            # Festivo'nun kendi kurulum ekranı: hata sayfası
            $ui = Start-SetupUi $setupNew 'ekran-kapanmiyor'
            $c = $null
            if (-not $ui) {
                Add-Result 'Kapanmayan Festivo: kurulum ekranı hata sayfasını gösteriyor' 'Kaldı' 'Kurulum ekranı yerine klasik sihirbaza geçildi'
                $c = Start-Classic $setupNew 'klasik-yeniden-dene'
            }
            else { Test-That 'Kapanmayan Festivo: kurulum ekranı hata sayfasını gösteriyor' {
                [void](Wait-Element $ui.Window '^Yeniden dene$' 'Button' 60)
                Save-Screen 'ekran-hata' $ui.Window
                [void](Wait-Element $ui.Window 'Festivo kapatılamadı' '')
                [void](Wait-Element $ui.Window '^Kapat$' 'Button')
                'düğmeler: Yeniden dene / Kapat'
            } }
            Test-OldIntact 'Kurulum ekranı durunca'

            # Engel kalkınca aynı ekrandan Yeniden dene
            Test-That 'Festivo çözülünce temiz kapandı' {
                Assert ([Desktop]::Resume($f.Process.Handle) -eq 0) 'Süreç çözülemedi'
                Assert $f.Process.WaitForExit(30000) 'Festivo kapanmadı'
                Assert ($f.Process.ExitCode -eq 0) "Çıkış kodu $($f.Process.ExitCode)"
                'bekleyen kapanma isteğine uydu (kod 0)'
            }
            Test-DataContent 'Durdurulan kurulumlardan sonra ayarlar ve tasarım aynı'
            Test-That "Yeniden dene ile $vNew kuruldu" {
                if ($ui) {
                    Invoke-Button $ui.Window '^Yeniden dene$'; Start-Sleep 1
                    Invoke-Button $ui.Window '^(Kur|Güncelle)$'
                    Complete-SetupUi $ui 'yeniden-dene'
                }
                else {
                    Click-Dialog $c.Dialog; Start-Sleep 2
                    $e = Step-Classic $c.Process 'klasik-yeniden-dene-2'
                    Assert ($null -eq $e.Dialog -and $c.Process.ExitCode -eq 0) 'Yeniden denemeden sonra kurulum bitmedi'
                    Start-Sleep -Seconds 5; Stop-Leftover
                    throw 'Festivo kurulum ekranı yerine klasik sihirbaza geçildi (kurulum bununla tamamlandı)'
                }
                Assert-Version $vNew
            }
            Test-Opens $vNew 'yukseltme-sonrasi'
        }
        'uygulama-ici' {
            $old = $versions.uygulamaIci
            $r = Invoke-Silent (Resolve-Path (Join-Path $Setups "Festivo-Setup-$old-x64.exe")).Path "kur-$old"
            Test-That "$old deneme sürümü kuruldu" { Assert ($r.Code -eq 0) "Çıkış kodu $($r.Code)"; Assert-Version $old }
            if (Test-Path $data) { Remove-Item $data -Recurse -Force }
            Copy-Item $Seed $data -Recurse
            $f = Start-Festivo $old; Stop-Festivo $f   # karşılaştırma temeli: eski sürümün bıraktığı hâl
            New-Item -ItemType Directory $baseline | Out-Null
            foreach ($n in 'settings.json', 'profiles', 'ornament-photos') { Copy-Item (Join-Path $data $n) $baseline -Recurse }
            $before = Get-DataHashes
            $f = Start-Festivo $old
            Open-Page $f.Window 'Güncellemeler'
            Test-That 'Denetim yeni sürümü buluyor ve "Şimdi güncelle" sunuyor' {
                # GitHub'ın kimliksiz istek sınırı makinenin ortak adresinde dolmuş olabilir: birkaç kez denenir
                foreach ($try in 1..6) {
                    Invoke-Button $f.Window '^Güncellemeleri denetle$'
                    try { [void](Wait-Element $f.Window '^Şimdi güncelle$' 'Button' 20); break } catch { if ($try -eq 6) { throw }; Start-Sleep 30 }
                }
                Save-Screen 'guncelleme-hazir' $f.Window
                [void](Wait-Element $f.Window ([regex]::Escape($vNew)) '')
                "$try. denemede bulundu"
            }
            Test-That 'Şimdi güncelle: indirme yüzdesi görünüyor, Festivo kendisi kapanıyor' {
                Invoke-Button $f.Window '^Şimdi güncelle$'
                $seen = [Collections.Generic.List[string]]::new(); $sw = [Diagnostics.Stopwatch]::StartNew()
                while (-not $f.Process.HasExited -and $sw.Elapsed.TotalSeconds -lt 300) {
                    try { $e = Find-Element $f.Window '^%\d+$' 'Text'; if ($e -and -not $seen.Contains($e.Current.Name)) { $seen.Add($e.Current.Name); if ($seen.Count -in 1, 4) { Save-Screen "indiriliyor-$($seen.Count)" $f.Window } } } catch { }
                    Start-Sleep -Milliseconds 100
                }
                Save-Screen 'kurulum-basladi'
                Assert $f.Process.HasExited 'Festivo kapanmadı'
                Assert ($f.Process.ExitCode -eq 0) "Çıkış kodu $($f.Process.ExitCode)"
                Assert ($seen.Count -gt 0) 'Yüzde hiç görünmedi'
                "görülen: $($seen -join ' ')"
            }
            Test-That "$vNew üzerine kuruldu ve Festivo yeniden açıldı" {
                Start-Sleep 1; Save-Screen 'kurulum-suruyor'
                $p = Wait-Until { Get-Process Festivo -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe -and $_.Id -ne $f.Process.Id } | Select-Object -First 1 } 240 'Festivo yeniden açılmadı'
                [void](Wait-Until { (Get-NewLog) -match 'Festivo başlıyor\. Sürüm ' + [regex]::Escape($vNew) + '\b' } 60 "Yeniden açılan sürüm $vNew değil")
                Start-Sleep 5; Save-Screen 'yeniden-acildi'
                Assert-Version $vNew
                Stop-Leftover
                'yeniden açıldı'
            }
            Get-ChildItem (Join-Path $data 'updates') -Filter 'setup-*.log' -ErrorAction SilentlyContinue | Copy-Item -Destination $logs
            Test-That 'Güncelleme geçmişinde başarılı kayıt var, bekleyen işlem yok' {
                Assert ([bool]((Get-NewLog) -match 'Önceki güncelleme sonucu: "?Succeeded')) 'Günlükte başarılı sonuç yok'
                'Succeeded'
            }
            Test-DataBytes 'Güncellemeden sonra profiller ve fotoğraf birebir aynı' (Select-Hashes $before '^(profiles|ornament-photos)\\') -Subset
            $e = Get-NewLog | Where-Object { $_ -match ' \[(ERR|FTL)\] ' }
            Test-That 'Güncelleme boyunca günlükte hata yok' { Assert (@($e).Count -eq 0) (@($e) -join ' | ') ; 'temiz' }
        }
        'kaldirma' {
            $traces = @(Get-SystemTraces)
            $tasks = 'startmenuicon,desktopicon,startup'
            $r = Invoke-Silent $setupOld "kur-$vOld" $tasks
            Test-That "$vOld kurulumu (Başlat, masaüstü, başlangıç kaydı açık)" {
                Assert ($r.Code -eq 0) "Çıkış kodu $($r.Code)"; Assert-Version $vOld
                foreach ($p in $startMenu, $desktopLink) { Assert (Test-Path $p) "Kısayol yok: $p" }
                Assert (Test-RunEntry) 'Başlangıç kaydı yok'
            }
            New-UserData
            Remove-ItemProperty $runKey -Name Festivo   # kullanıcı kurulumdan sonra Festivo ayarından kapattı
            $r = Invoke-Silent $setupNew "yukselt-$vNew" -PreviousTasks
            Test-That "$vNew yükseltmesi" { Assert ($r.Code -eq 0) "Çıkış kodu $($r.Code)"; Assert-Version $vNew }
            Test-That 'Kurulumda açılıp sonra kapatılan başlangıç yükseltmede geri gelmedi' { Assert (-not (Test-RunEntry)) 'Kayıt geri geldi'; 'kayıt yok' }
            Set-RunHere; Set-Approved 2   # kaldırma ikisini de temizlemeli
            $before = Get-DataHashes

            Test-That 'Kaldırma, iletide "Hayır" (veriyi koru)' { Invoke-Uninstall $false 'kaldir-koru'; 'tamamlandı' }
            Test-Removed 'Koruyarak kaldırınca program izi kalmadı'
            Test-DataBytes 'Koruyarak kaldırınca veriler birebir duruyor' $before
            $r = Invoke-Silent $setupNew 'yeniden-kur' $tasks
            Test-That 'Yeniden kurulum' { Assert ($r.Code -eq 0) "Çıkış kodu $($r.Code)"; Assert-Version $vNew }
            Test-Opens $vNew 'yeniden-kurulum'

            $before = Get-DataHashes
            Test-That 'Sessiz kaldırma' {
                $p = Start-Process (Join-Path $app 'unins000.exe') -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -PassThru
                $null = $p.Handle; [void]$p.WaitForExit(120000); Wait-Gone; "çıkış kodu $($p.ExitCode)"
            }
            Test-Removed 'Sessiz kaldırınca program izi kalmadı'
            Test-DataBytes 'Sessiz kaldırınca veriler birebir duruyor' $before
            $r = Invoke-Silent $setupNew 'son-kurulum' $tasks

            Test-That 'Kaldırma, iletide "Evet" (veriyi sil)' { Assert ($r.Code -eq 0) "Kurulum kodu $($r.Code)"; Invoke-Uninstall $true 'kaldir-sil'; 'tamamlandı' }
            Test-Removed 'Silerek kaldırınca program izi kalmadı'
            Test-That 'Silerek kaldırınca veri klasörü silindi' {
                Assert (-not (Test-Path $data)) ("Kalan: " + ((Get-ChildItem $data -Recurse -Force -ErrorAction SilentlyContinue).FullName -join ', ')); $data
            }
            Test-SystemTraces 'Kaldırmadan sonra sistem genelinde iz yok (Program Files, HKLM)' $traces
        }
    }
}
catch {
    Write-Host $_.ScriptStackTrace
    Add-Result 'Senaryo yarıda kaldı; sonraki adımlar denetlenemedi' 'Kaldı' $_.Exception.Message
    Save-Screen 'yarida-kaldi'
}
finally {
    # Hangi yolla olursa olsun: kurulum günlüğü klasik sihirbaza geçildiğini yazıyorsa deneme kalır (/NOFESTIVOUI ile bilerek açılan sihirbaz bunu yazmaz)
    Test-That 'Hiçbir kurulum klasik sihirbaza geçmedi' {
        $files = @(Get-ChildItem $logs -Filter *.log)
        Assert ($files.Count -gt 0) 'Kurulum günlüğü yok'
        $back = @($files | Select-String -Pattern $classicFallback)
        Assert ($back.Count -eq 0) (($back | ForEach-Object { "$($_.Filename): $($_.Line.Trim())" }) -join ' | ')
        "$($files.Count) kurulum günlüğünde geçiş kaydı yok"
    }
    if (Test-Path (Join-Path $data 'logs')) { Copy-Item (Join-Path $data 'logs') (Join-Path $logs 'festivo') -Recurse -Force -ErrorAction SilentlyContinue }
    ConvertTo-Json -InputObject $results.ToArray() -Depth 3 | Set-Content (Join-Path $Out 'sonuc.json') -Encoding utf8
}
$failed = @($results | Where-Object Sonuc -eq 'Kaldı').Count
Write-Host "`n$Scenario : $($results.Count) denetim, $failed kaldı"
exit [int]($failed -gt 0)
