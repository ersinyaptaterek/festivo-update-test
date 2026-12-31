<#
.SYNOPSIS
  Kurulu Festivo'yu gerçek masaüstünde, gerçek fare ve klavye olaylarıyla dener (REQUIREMENTS "uygulandı ancak doğrulanmadı" maddeleri).
.DESCRIPTION
  Yalnız GitHub Actions'ın silinen makinesinde çalışır. Kurulum deneme deposundaki parçalardan gelir. Her denetim uygulamanın ayar dosyasına,
  pencere durumuna ya da ekran görüntüsündeki farka bakar; görüntüler ayrıca gözle incelenmek üzere saklanır.
  Ortak işlevler upgrade-test.ps1'den alınır (yalnız işlev tanımları; betiğin kendisi çalışmaz).
#>
[CmdletBinding()]
param([Parameter(Mandatory)][ValidateSet('acilis', 'fare', 'kabuk', 'gece', 'panel', 'bos-tema', 'bos-kucult', 'bos-ikisi')][string]$Scenario, [Parameter(Mandatory)][string]$Setups, [Parameter(Mandatory)][string]$Seed, [Parameter(Mandatory)][string]$Out)
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') { Write-Host 'DURDU: yalnız GitHub Actions makinesinde çalışır.'; exit 3 }
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -Path (Join-Path $PSScriptRoot 'Desktop.cs')
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms
$null = [Drawing.Bitmap]::new(1, 1)
$refs = @([AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -match '^(System\.Drawing\.(Common|Primitives)|System\.Private\.Windows\..+)$' } | ForEach-Object Location)
Add-Type -Path (Join-Path $PSScriptRoot 'Input.cs') -ReferencedAssemblies ($refs + 'System.Runtime.InteropServices', 'System.Threading.Thread')
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'upgrade-test.ps1'), [ref]$null, [ref]$null)
foreach ($f in $ast.FindAll({ $args[0] -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }

$vNew = (Get-Content (Join-Path $PSScriptRoot 'surumler.json') -Raw -Encoding UTF8 | ConvertFrom-Json).yeni
$Out = (New-Item -ItemType Directory -Force $Out).FullName
$png = Join-Path $Out 'png'; $logs = Join-Path $Out 'log'; New-Item -ItemType Directory -Force $png, $logs | Out-Null
$app = Join-Path $env:LOCALAPPDATA 'Programs\Festivo'; $data = Join-Path $env:LOCALAPPDATA 'Festivo'; $exe = Join-Path $app 'Festivo.exe'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$results = [Collections.Generic.List[object]]::new()
$settingsFile = Join-Path $data 'settings.json'
$script:phase = 1

function Read-Settings { Get-Content $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 60 }
# Örnek veri + denemenin istediği değişiklik; Festivo kapalıyken yazılır
function Set-Data([scriptblock]$Edit) {
    Stop-Leftover
    if (Test-Path (Join-Path $data 'logs')) { Copy-Item (Join-Path $data 'logs') (Join-Path $logs "festivo-$($script:phase++)") -Recurse -Force }
    if (Test-Path $data) { Remove-Item $data -Recurse -Force }
    Copy-Item $Seed $data -Recurse
    $s = Get-Content $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 60 -AsHashtable
    & $Edit $s
    [IO.File]::WriteAllText($settingsFile, ($s | ConvertTo-Json -Depth 60))
}
function New-Decor([string]$Model, [double]$X, [double]$Y, [double]$Height) {
    # Tür alanı ($type) dosyada ilk sırada olmalı
    [ordered]@{ '$type' = 'decor'; kind = 'decor'; modelId = $Model; heightDip = $Height; id = [Guid]::NewGuid().ToString(); monitorId = 'primary'; x = $X; y = $Y; layer = 20; visible = $true; opacity = 1; scale = 1 }
}
function Get-Overlay { [Desktop]::TopLevel() | Where-Object { $_.Class -eq 'FestivoOverlayWindow' } | Select-Object -First 1 }
function Hide-Panel($F) { [Native2]::Post($F.Window, 0x0010); Start-Sleep -Seconds 2 }   # WM_CLOSE: panel gizlenir, uygulama sürer
function Get-Shot([Drawing.Rectangle]$R) {
    $b = [Drawing.Bitmap]::new($R.Width, $R.Height); $g = [Drawing.Graphics]::FromImage($b); $g.CopyFromScreen($R.Location, [Drawing.Point]::Empty, $R.Size); $g.Dispose(); $b
}
function Get-Diff($A, $B) { [Native2]::Different($A, $B) }
$screen = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $work = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
# Ağacın çizildiği yer (örnek sahnede x=0,885)
$treeBox = [Drawing.Rectangle]::new([int]($screen.Width * 0.885) - 90, $work.Bottom - 400, 180, 380)
function Test-TreeShown($Bare) { (Get-Diff $Bare (Get-Shot $treeBox)) -gt 0.25 }
function Wait-Tree($Bare, [bool]$Shown, [int]$Seconds, [string]$What) { [void](Wait-Until { (Test-TreeShown $Bare) -eq $Shown } $Seconds $What) }
function Show-Desktop { (New-Object -ComObject Shell.Application).MinimizeAll(); Start-Sleep -Seconds 2 }

try {
    Test-That 'Makine' { "$((Get-CimInstance Win32_OperatingSystem).Caption) $([Environment]::OSVersion.Version), ekran $($screen.Width)x$($screen.Height), iş alanı alt=$($work.Bottom)" }
    Show-Desktop
    $bare = Get-Shot $treeBox
    $setup = (Resolve-Path (Join-Path $Setups "Festivo-Setup-$vNew-x64.exe")).Path
    $r = Invoke-Silent $setup "kur-$vNew"; if ($r.Code -ne 0) { throw "Kurulum kodu $($r.Code)" }

    switch ($Scenario) {
        'acilis' {
            Set-Data { param($s) $s.theme = 'system' }
            # Tasarım dosyası: örnek sahneden paket
            $design = Join-Path $env:TEMP 'Deneme tasarımı.festivo'; $tmp = Join-Path $env:TEMP 'tasarim'
            New-Item -ItemType Directory -Force $tmp | Out-Null
            $scene = (Get-Content (Join-Path $Seed 'settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 60 -AsHashtable).scene
            foreach ($o in $scene.objects) { if ($o.ornaments) { $o.ornaments.pins = @() } }
            [IO.File]::WriteAllText("$tmp\scene.json", ($scene | ConvertTo-Json -Depth 60))
            [IO.File]::WriteAllText("$tmp\festivo.json", '{"format":"festivo-design","formatVersion":1,"name":"Çift tıklanan tasarım","app":"1.4.0"}')
            Compress-Archive "$tmp\*" "$tmp.zip" -Force; Move-Item "$tmp.zip" $design -Force
            $count = { @(Get-ChildItem (Join-Path $data 'profiles') -Filter *.json).Count }
            Test-That 'REQ-01-04 Festivo kapalıyken .festivo dosyası açılınca tasarım profillere eklendi' {
                $n = & $count; Start-Process $design
                [void](Wait-Until { (& $count) -eq $n + 1 } 60 'Profil eklenmedi'); Start-Sleep 3; Save-Screen 'dosya-kapali'
                "$n → $(& $count) profil"
            }
            Test-That 'REQ-01-04 Festivo açıkken açılan dosya çalışan örneğe gitti' {
                $n = & $count; $ids = @(Get-Process Festivo).Id; Start-Process $design
                [void](Wait-Until { (& $count) -eq $n + 1 } 60 'Profil eklenmedi'); Start-Sleep 3
                Assert (@(Get-Process Festivo).Id -join ',' -eq ($ids -join ',')) 'Süreç değişti'; "$n → $(& $count) profil, tek süreç"
            }
            Stop-Leftover
            $f = Start-Festivo $vNew
            Test-That 'REQ-12-10 Windows teması değişince panel kendiliğinden uyuyor' {
                $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
                $r1 = [Desktop+Rect]::new(); [Desktop]::Front($f.Window); [void][Desktop]::GetWindowRect($f.Window, [ref]$r1)
                $box = [Drawing.Rectangle]::new($r1.Left + 20, $r1.Top + 20, 160, 300); $light = @()
                foreach ($v in 0, 1, 0) {
                    Set-ItemProperty $key AppsUseLightTheme $v; [Native2]::BroadcastTheme(); Start-Sleep 3
                    Save-Screen "tema-$v-$($light.Count)" $f.Window; $light += [Native2]::Brightness((Get-Shot $box))
                }
                Assert ($light[1] -gt $light[0] + 0.2 -and [Math]::Abs($light[2] - $light[0]) -lt 0.1) "parlaklık: $light"; "parlaklık koyu/açık/koyu: $($light | ForEach-Object { $_.ToString('0.00') })"
            }
            Test-That 'REQ-05-37 Küçült düğmesi görev çubuğuna indiriyor, geri geliyor' {
                Invoke-Button $f.Window '^Simge durumuna küçült$'; Start-Sleep 2
                Assert ([Native2]::IsIconic($f.Window)) 'Pencere simge durumunda değil'
                $p = [Native2]::Placement($f.Window); Save-Screen 'kucultulmus'
                Assert ($p.Left -le -30000) "Masaüstünde şerit var: $($p.Left),$($p.Top)"
                [Native2]::Restore($f.Window); Start-Sleep 2; Assert (-not [Native2]::IsIconic($f.Window)) 'Geri gelmedi'; 'görev çubuğunda, masaüstünde şerit yok'
            }
            Test-That 'REQ-12-26 Ctrl+Alt+M sesi açıp kapatıyor' {
                $a = (Read-Settings).soundEnabled; [Native2]::Chord(@(0x11, 0x12), 0x4D); [void](Wait-Until { (Read-Settings).soundEnabled -ne $a } 15 'Ayar değişmedi')
                [Native2]::Chord(@(0x11, 0x12), 0x4D); [void](Wait-Until { (Read-Settings).soundEnabled -eq $a } 15 'Ayar geri dönmedi'); "$a → $(-not $a) → $a"
            }
            Test-That 'REQ-12-29 Stüdyoda gerçek tuşlarla Ctrl+D, Delete, Ctrl+Z, Ctrl+Y' {
                Open-Page $f.Window 'Tasarım Stüdyosu'; Start-Sleep 2
                (Wait-Until { $l = @([Windows.Automation.AutomationElement]::FromHandle($f.Window).FindAll('Descendants', [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::ListItem))); if ($l.Count -ge 5) { $l[4] } } 20 'Katman listesi gelmedi').GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select(); Start-Sleep 1
                [Desktop]::Front($f.Window)
                $objects = { (Read-Settings).scene.objects.Count }; $n = & $objects; $steps = @($n)
                # Ağaç kendi ışık zinciriyle birlikte kopyalanır: iki nesne
                foreach ($k in @(@(0x11), 0x44, 2), @(@(), 0x2E, 0), @(@(0x11), 0x5A, 2), @(@(0x11), 0x59, 0)) {
                    $want = $n + $k[2]; [Native2]::Chord($k[0], $k[1]); [void](Wait-Until { (& $objects) -eq $want } 15 "Tuş $($k[1].ToString('X')): beklenen $want nesne, bulunan $(& $objects)"); $steps += (& $objects)
                }
                Save-Screen 'studyo-tuslar' $f.Window; $steps -join ' → '
            }
            Test-That 'REQ-12-17 Windows animasyonları kapatılınca hareket azalıyor, açılınca geri geliyor' {
                Open-Page $f.Window 'Noel Baba'
                $seen = { [bool](Find-Element $f.Window 'Hareketi azalt" açık' 'Text') }; $steps = @()
                foreach ($on in $false, $true) { [Native2]::SetAnimations($on); [void](Wait-Until { (& $seen) -eq (-not $on) } 20 "Animasyon=$on yansımadı"); $steps += "animasyon=$on azaltılmış=$(-not $on)" }
                $steps -join '; '
            }
            Test-That 'REQ-11-05 Windows ile başlat kaydının komutu paneli açmadan arka planda başlatıyor' {
                Open-Page $f.Window 'Ayarlar'; Set-Toggle $f.Window '^Windows ile başlat$' $true
                $cmd = Wait-Until { (Get-Item $runKey).GetValue('Festivo') } 15 'Kayıt yazılmadı'
                Stop-Festivo $f; Show-Desktop
                Assert ($cmd -match '^"([^"]+)" --background$') $cmd; [void](Start-Process $Matches[1] -ArgumentList '--background' -PassThru)
                [void](Wait-Until { Get-Overlay } 60 'Katman açılmadı'); Start-Sleep 5; Save-Screen 'arka-planda'
                $panel = [Desktop]::TopLevel() | Where-Object { $_.Class -like 'HwndWrapper*' -and $_.Text -eq 'Festivo' }
                Assert (-not $panel) 'Panel açıldı'; Assert ($cmd -match '--background$') $cmd; $cmd
            }
        }
        'fare' {
            $fire = New-Decor 'fireplace' 0.3 0.985 260
            $edit = { param($s) $s.festivoRightClickMenu = $true; $s.scene.snow.enabled = $false; $s.scene.objects += $fire }
            Set-Data $edit; $f = Start-Festivo $vNew; Hide-Panel $f; Show-Desktop
            Wait-Tree $bare $true 30 'Ağaç masaüstünde görünmüyor'; Save-Screen 'masaustu'
            $tx = [int]($screen.Width * 0.885); $ty = $work.Bottom - 150
            $menus = { @([Desktop]::TopLevel() | Where-Object { $_.Class -eq '#32768' -or ($_.Class -like 'HwndWrapper*' -and $_.Pid -eq $f.Process.Id -and $_.Text -ne 'Festivo') -or $_.Class -like '*PopupWindowSiteBridge*' -or $_.Class -like 'Microsoft.UI.Content*' }) }
            $rightClick = { [Native2]::Move($tx, $ty); Start-Sleep 1; [Native2]::Button($true); Start-Sleep 2 }
            Test-That 'REQ-03-29 Ayar açıkken süse sağ tık Festivo menüsünü açıyor' {
                & $rightClick; Save-Screen 'sag-tik-festivo'
                $m = & $menus; [Native2]::Chord(@(), 0x1B); Start-Sleep 1
                Assert (@($m | Where-Object Pid -eq $f.Process.Id).Count -gt 0) "Menü Festivo'nun değil: $($m | ForEach-Object Class)"; "$(@($m).Count) menü penceresi, Festivo'ya ait"
            }
            Stop-Festivo $f
            Set-Data { param($s) $s.festivoRightClickMenu = $false; $s.scene.snow.enabled = $false; $s.scene.objects += $fire }
            $f = Start-Festivo $vNew; Hide-Panel $f; Show-Desktop; Wait-Tree $bare $true 30 'Ağaç görünmüyor'
            Test-That 'REQ-03-29 Ayar kapalıyken süse sağ tık Windows menüsünü açıyor' {
                & $rightClick; Save-Screen 'sag-tik-windows'
                $m = & $menus; [Native2]::Chord(@(), 0x1B); Start-Sleep 1
                Assert (@($m | Where-Object Pid -eq $f.Process.Id).Count -eq 0) 'Festivo menüsü açıldı'; Assert (@($m).Count -gt 0) 'Windows menüsü görünmedi'; ($m | ForEach-Object Class) -join ', '
            }
            $clickThrough = { [Native2]::ClickThrough((Get-Overlay).Handle) }
            Test-That 'REQ-04-12 Düzenlemede süs gerçek fareyle başka dala taşınıyor ve saklanıyor' {
                [Native2]::Chord(@(0x11, 0x12), 0x45); Start-Sleep 2
                [Native2]::Move($tx, $ty); [void](Wait-Until { -not (& $clickThrough) } 10 'Düzenleme açılmadı')
                $pins = { ConvertTo-Json @((Read-Settings).scene.objects[0].ornaments.pins) -Depth 9 -Compress }
                $before = & $pins; $x0 = (Read-Settings).scene.objects[0].x; $try = 0; $moved = $false
                # Örnek sahnedeki süslerin yerleri (1024x768 ekran): kırmızı top, altın çan, fotoğraflı süs
                foreach ($p in @(815, 475), @(882, 470), @(921, 530)) {
                    if ($moved) { continue }; $try++
                    [Native2]::Drag($p[0], $p[1], 850, 400); Start-Sleep -Milliseconds 2500; $moved = (& $pins) -ne $before
                }
                Save-Screen 'sus-tasindi'; Assert $moved "$try sürüklemede süs yakalanmadı"
                $x1 = (Read-Settings).scene.objects[0].x; Assert ($x0 -eq $x1) "Ağaç da oynadı: $x0 → $x1"; "$try. sürüklemede süs taşındı ve kaydedildi, ağaç yerinde"
            }
            Test-That 'REQ-03-22 Masaüstünde boş yere tıklayınca düzenleme bitiyor' {
                [Native2]::Move($tx, $ty); [void](Wait-Until { -not (& $clickThrough) } 10 'Düzenleme açık değil (katman tıklamayı yakalamıyor)')
                [Native2]::Move([int]($screen.Width * 0.6), 200); Start-Sleep 1; [Native2]::Button($false); Start-Sleep 2
                [Native2]::Move($tx, $ty); Start-Sleep 2; Save-Screen 'duzenleme-bitti'
                Assert (& $clickThrough) 'Katman hâlâ tıklamayı yakalıyor'; 'süsün üstünde tıklama yeniden arkaya geçiyor'
            }
            Stop-Festivo $f
            Set-Data { param($s) $s.mode = 'Interactive'; $s.scene.snow.enabled = $false; $s.scene.objects += $fire }
            $f = Start-Festivo $vNew; Hide-Panel $f; Show-Desktop; Wait-Tree $bare $true 30 'Ağaç görünmüyor'
            Test-That 'REQ-09-08 Etkileşim kipinde şömineye tıklayınca ateş sönüyor, yeniden tıklayınca yanıyor' {
                $box = [Drawing.Rectangle]::new([int]($screen.Width * 0.3) - 60, $work.Bottom - 150, 120, 130); $warm = @()
                foreach ($i in 0..2) { if ($i) { [Native2]::Move([int]($screen.Width * 0.3), $work.Bottom - 80); Start-Sleep 1; [Native2]::Button($false); Start-Sleep 4 }; $b = Get-Shot $box; $warm += [Native2]::Warmth($b); $b.Save((Join-Path $png "somine-$i.png")) }
                Assert ($warm[1] -lt $warm[0] * 0.7 -and $warm[2] -gt $warm[1] * 1.3) "sıcak renk: $warm"; "sıcak renk oranı: $(($warm | ForEach-Object { $_.ToString('0.000') }) -join ' → ')"
            }
            Stop-Festivo $f
            Set-Data { param($s) $s.scene.snow = @{ enabled = $true; density = 200; speed = 2; size = 1.4; wind = 0; turbulence = 0; opacity = 1; depth = $true; style = 'Mixed'; pile = @{ enabled = $true; surfaces = 'ScreenBottom'; depthDip = 60; fillMinutes = 0.5; meltMinutes = 60; sweep = $true } } }
            $f = Start-Festivo $vNew; Hide-Panel $f; Show-Desktop; [Native2]::Move(400, 100)
            Test-That 'REQ-09-06 Birikmiş karı gerçek fare küreyerek açıyor' {
                Start-Sleep 60; Save-Screen 'kar-once'
                $box = [Drawing.Rectangle]::new(120, $work.Bottom - 40, 260, 36); $a = [Native2]::Brightness((Get-Shot $box))
                foreach ($i in 1..3) { for ($x = 80; $x -lt 420; $x += 6) { [Native2]::Move($x, $work.Bottom - 18); Start-Sleep -Milliseconds 12 } }
                $b = [Native2]::Brightness((Get-Shot $box)); Save-Screen 'kar-sonra'; Assert ($b -lt $a - 0.03) "parlaklık $a → $b"; "birikinti bölgesinin parlaklığı $($a.ToString('0.00')) → $($b.ToString('0.00'))"
            }
            Stop-Festivo $f
        }
        'kabuk' {
            Set-Data { param($s) $s.scene.snow.enabled = $false; $s.automation.apps = @(@{ exe = 'notepad.exe'; action = 'Hide' }) }
            $f = Start-Festivo $vNew; Hide-Panel $f; Show-Desktop; Wait-Tree $bare $true 30 'Ağaç görünmüyor'
            Test-That 'REQ-03-13 Listedeki program öne gelince süsler gizleniyor, kapanınca dönüyor' {
                $n = Start-Process notepad -PassThru; Start-Sleep 2
                # Pencere ağacın yerini örtebilir: gizlenme katman penceresinden okunur
                try { [void](Wait-Until { -not (Get-Overlay) } 20 'Süsler gizlenmedi'); Save-Screen 'program-onde' } finally { Get-Process notepad -ErrorAction SilentlyContinue | Stop-Process }
                Show-Desktop; Wait-Tree $bare $true 20 'Süsler dönmedi'; 'gizlendi ve döndü'
            }
            Test-That 'REQ-03-11 Tam ekran program açılınca süsler gizleniyor, kapanınca dönüyor' {
                $w = [Windows.Forms.Form]::new(); $w.FormBorderStyle = 'None'; $w.StartPosition = 'Manual'; $w.Bounds = $screen; $w.BackColor = 'Black'
                try {
                    $w.Show(); [Desktop]::Front($w.Handle)
                    # Gerçek tıklama pencereyi öne getirir (SetForegroundWindow tek başına yetmeyebilir)
                    foreach ($i in 1..3) { [Windows.Forms.Application]::DoEvents(); [Native2]::Move(500, 400); [Native2]::Button($false); Start-Sleep -Milliseconds 300 }
                    $hidden = Wait-Until { [Windows.Forms.Application]::DoEvents(); if (-not (Get-Overlay)) { 'gizlendi' } } 20 'Katman gizlenmedi'
                } finally { $w.Close(); $w.Dispose(); [Windows.Forms.Application]::DoEvents() }
                Show-Desktop; Wait-Tree $bare $true 20 'Süsler dönmedi'; "$hidden; kapanınca döndü"
            }
            foreach ($round in 1, 2) {
                Test-That "REQ-03-14 Explorer yeniden başlayınca süsler masaüstünde kalıyor ($round)" {
                    $old = @(Get-Process explorer).Id; Stop-Process -Name explorer -Force
                    [void](Wait-Until { Get-Process explorer -ErrorAction SilentlyContinue | Where-Object { $_.Id -notin $old } } 40 'Explorer dönmedi'); Start-Sleep 8; Show-Desktop
                    Wait-Tree $bare $true 30 'Süsler görünmüyor'; Save-Screen "explorer-$round"
                    Assert (-not $f.Process.HasExited) 'Festivo kapandı'; $e = @(Get-LogErrors); Assert ($e.Count -eq 0) ($e -join ' | '); 'görünür, günlükte hata yok'
                }
            }
            Stop-Festivo $f
            Set-Data { param($s)
                $s.scene.shell = @{ taskbar = @{ enabled = $true }; window = @{ enabled = $true } }
                $s.scene.snow = @{ enabled = $true; density = 200; speed = 2; size = 1.2; wind = 0.2; turbulence = 0.2; opacity = 1; depth = $true; style = 'Mixed'; pile = @{ enabled = $true; surfaces = 'All'; depthDip = 26; fillMinutes = 0.5; meltMinutes = 60; sweep = $true } } }
            $f = Start-Festivo $vNew; Hide-Panel $f; Show-Desktop
            Test-That 'REQ-07-03, REQ-09-05 Görev çubuğu, pencere ve simgelerin üstünde süs ve kar yüzeyleri' {
                $n = Start-Process mspaint -PassThru -ErrorAction SilentlyContinue; if (-not $n) { $n = Start-Process notepad -PassThru }
                Start-Sleep 70; Save-Screen 'kabuk-pencere'
                $s = @([Desktop]::TopLevel() | Where-Object Class -eq 'FestivoShellDecor'); Show-Desktop; Start-Sleep 3; Save-Screen 'kabuk-masaustu'
                Assert ($s.Count -ge 2) "Yüzey sayısı $($s.Count)"; "$($s.Count) yüzey; görüntüler gözle incelenir"
            }
            Test-That 'REQ-07-03 Görev çubuğu otomatik gizlenince süs yüzeyi onunla gidiyor' {
                [Native2]::AutoHide($true); [Native2]::Move(400, 200); Start-Sleep 5; Save-Screen 'cubuk-gizli'; [Native2]::Move(500, $screen.Height - 1); Start-Sleep 3; Save-Screen 'cubuk-geldi'
                [Native2]::AutoHide($false); Start-Sleep 2; 'görüntüler gözle incelenir'
            }
            Test-That 'Günlük temiz' { $e = @(Get-LogErrors); Assert ($e.Count -eq 0) ($e -join ' | '); 'hata yok' }
            Stop-Festivo $f
        }
        'panel' {
            # Panelin sayfa alanı hiçbir geçişte boş kalmamalı
            Set-Data { param($s) $s.theme = 'dark' }; $f = Start-Festivo $vNew
            $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
            $steps = [ordered]@{
                'açılıştan sonra' = { }
                'küçültüp geri getirince' = { Invoke-Button $f.Window '^Simge durumuna küçült$'; Start-Sleep 2; [Native2]::Restore($f.Window); Start-Sleep 2 }
                'Ctrl+Alt+M sonrası' = { [Native2]::Chord(@(0x11, 0x12), 0x4D); Start-Sleep 2; [Native2]::Chord(@(0x11, 0x12), 0x4D); Start-Sleep 1 }
                'Windows teması değişince' = { foreach ($v in 0, 1, 0) { Set-ItemProperty $key AppsUseLightTheme $v; [Native2]::BroadcastTheme(); Start-Sleep 1 } }
            }
            $n = 0
            foreach ($s in $steps.GetEnumerator()) {
                $n++
                Test-That "Panel sayfaları doluyor: $($s.Key)" {
                    & $s.Value; $bad = @(); $low = 1.0
                    foreach ($page in 'Tasarım Stüdyosu', 'Noel Baba', 'Ayarlar', 'Ses ve Müzik', 'Dekorlar', 'Genel Bakış') {
                        [Desktop]::Front($f.Window); Open-Page $f.Window $page
                        $r1 = [Desktop+Rect]::new(); [void][Desktop]::GetWindowRect($f.Window, [ref]$r1)
                        $box = [Drawing.Rectangle]::new([Math]::Max(0, $r1.Left) + 260, 60, 460, 560)
                        $d = [Native2]::Detail((Get-Shot $box)); $low = [Math]::Min($low, $d)
                        if ($d -lt 0.01) { Save-Screen "bos-$n-$page"; Start-Sleep 5; $d2 = [Native2]::Detail((Get-Shot $box)); Save-Screen "bos-$n-$page-5sn"; $bad += "$page ($($d.ToString('0.000')), 5 sn sonra $($d2.ToString('0.000')))" }
                    }
                    Save-Screen "panel-$n"; Assert ($bad.Count -eq 0) ($bad -join ', '); "6 sayfa, en düşük doluluk $($low.ToString('0.000'))"
                }
            }
            Stop-Festivo $f
        }
        { $_ -like 'bos-*' } {
            # Boş kalan paneli yakalar: hangi adım tetikliyor, o anda arayüz iş parçacığı ne yapıyor (dotnet-dump; döküm makinede kalır, yalnız metin raporu saklanır)
            dotnet tool install --global dotnet-dump 2>&1 | Out-Host; $tool = Join-Path $env:USERPROFILE '.dotnet\tools\dotnet-dump.exe'
            $report = { param($name)
                $dmp = Join-Path $env:TEMP "$name.dmp"; & $tool collect -p $f.Process.Id --type Full -o $dmp 2>&1 | Out-Null
                $ask = { param([string[]]$commands) $a = @($commands | ForEach-Object { '-c'; $_ }); & $tool analyze $dmp @a -c 'exit' 2>&1 | ForEach-Object { "$_" } }
                $find = { param($type) & $ask "dumpheap -type $type -short" | Where-Object { $_ -match '^\s*[0-9a-f]{8,16}\s*$' } | ForEach-Object { $_.Trim() } }
                $lines = @()
                $layout = & $ask @(& $find 'System.Windows.ContextLayoutManager' | Select-Object -First 1 | ForEach-Object { "dumpobj $_" })
                $ui = ($layout | Where-Object { $_ -match '_dispatcher$' -and $_ -match 'instance ([0-9a-f]{16})' } | Select-Object -First 1) -replace '.*instance ([0-9a-f]{16}).*', '$1'
                $lines += "#### UI dispatcher $ui"; $lines += $layout
                $contexts = @(& $find 'System.Windows.Media.MediaContext')
                foreach ($a in $contexts) {
                    $o = & $ask "dumpobj $a"
                    if (-not ($o -match 'Name:\s+System\.Windows\.Media\.MediaContext$') -or -not ($o -match "$ui _dispatcher")) { continue }
                    $lines += "#### UI MediaContext $a"; $lines += $o
                    foreach ($field in '_currentRenderOp', '_invokeOnRenderCallbacks', '_promoteRenderOpToInput', '_promoteRenderOpToRender', '_estimatedNextVSyncTimer', '_inputMarkerOp', 'Rendering') {
                        $v = ($o | Where-Object { $_ -match "instance ([0-9a-f]{16}) $field`$" } | Select-Object -First 1) -replace '.*instance ([0-9a-f]{16}).*', '$1'
                        if ($v -and $v -notmatch '^0+$') { $lines += "#### $field $v"; $lines += & $ask "dumpobj $v" }
                    }
                }
                $lines += "#### Dispatcher"; $lines += & $ask "dumpobj $ui"
                foreach ($q in '_measureQueue', '_arrangeQueue') {
                    $v = ($layout | Where-Object { $_ -match "instance ([0-9a-f]{16}) $q`$" }) -replace '.*instance ([0-9a-f]{16}).*', '$1'
                    $node = ((& $ask "dumpobj $v") | Where-Object { $_ -match 'instance ([0-9a-f]{16}) _head$' }) -replace '.*instance ([0-9a-f]{16}).*', '$1'
                    foreach ($n in 1..12) {
                        if (-not $node -or $node -match '^0+$') { break }
                        $r = & $ask "dumpobj $node"
                        $target = ($r | Where-Object { $_ -match 'instance ([0-9a-f]{16}) Target$' }) -replace '.*instance ([0-9a-f]{16}).*', '$1'
                        $lines += "$q $target " + ((& $ask "dumpobj $target") | Where-Object { $_ -match '^Name:' })
                        $node = ($r | Where-Object { $_ -match 'instance ([0-9a-f]{16}) Next$' }) -replace '.*instance ([0-9a-f]{16}).*', '$1'
                    }
                }
                $lines += & $ask 'dumpheap -type Exception -stat'
                $lines | Set-Content (Join-Path $logs "$name.txt"); Remove-Item $dmp -Force
            }
            $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
            Set-ItemProperty $key AppsUseLightTheme 0
            $script:caught = $false
            foreach ($i in 1..9) {
                if ($script:caught) { break }
                Set-Data { param($s) $s.theme = 'system' }; $f = Start-Festivo $vNew; [Desktop]::Front($f.Window)
                Test-That "Tur $i ($Scenario)" {
                    $look = { param($n) $r1 = [Desktop+Rect]::new(); [void][Desktop]::GetWindowRect($f.Window, [ref]$r1); $d = [Native2]::Detail((Get-Shot ([Drawing.Rectangle]::new([Math]::Max(0, $r1.Left) + 260, 60, 460, 560)))); if ($d -lt 0.01) { Save-Screen "tur$i-$n" }; $d }
                    if ($Scenario -ne 'bos-kucult') { foreach ($v in 0, 1, 0) { Set-ItemProperty $key AppsUseLightTheme $v; [Native2]::BroadcastTheme(); Start-Sleep 2 } }
                    if ($Scenario -ne 'bos-tema') { Invoke-Button $f.Window '^Simge durumuna küçült$'; Start-Sleep 2; [Native2]::Restore($f.Window); Start-Sleep 2 }
                    $d0 = & $look 'once'; Open-Page $f.Window 'Tasarım Stüdyosu'; Start-Sleep 2; $d1 = & $look 'sonra'
                    if ($d1 -lt 0.01) { & $report "dokum-bos-$i"; $script:caught = $true } elseif ($i -eq 1) { & $report 'dokum-saglam' }
                    Assert ($d0 -ge 0.01 -and $d1 -ge 0.01) "doluluk önce $($d0.ToString('0.000')), sonra $($d1.ToString('0.000'))"; "önce $($d0.ToString('0.000')), sonra $($d1.ToString('0.000'))"
                }
                Stop-Leftover
            }
        }
        'gece' {
            Set-Data { param($s) }
            $f = Start-Festivo $vNew
            Test-That 'REQ-10-06 "Baştan sona izle" yılbaşı gecesini gerçek masaüstünde oynatıyor, saat değişmiyor' {
                $t0 = [DateTime]::UtcNow; $sw = [Diagnostics.Stopwatch]::StartNew()
                Open-Page $f.Window 'Geri Sayım'; Invoke-Button $f.Window '^Baştan sona izle$'; Start-Sleep 1; Hide-Panel $f; Show-Desktop
                $shots = @(); foreach ($i in 0..13) { Save-Screen ('gece-{0:00}' -f $i); $shots += Get-Shot ([Drawing.Rectangle]::new(0, 0, $screen.Width, $work.Bottom)); Start-Sleep 5 }
                $change = 1..13 | ForEach-Object { Get-Diff $shots[$_ - 1] $shots[$_] }
                $drift = [Math]::Abs((([DateTime]::UtcNow - $t0) - $sw.Elapsed).TotalSeconds); Assert ($drift -lt 1) "Saat kaydı $drift"
                Assert (($change | Measure-Object -Maximum).Maximum -gt 0.05) "Ekran değişmedi: $change"; "14 görüntü, en büyük fark %$([int](($change | Measure-Object -Maximum).Maximum * 100))"
            }
            Test-That 'REQ-03-27 Tepsi simgesine sağ tık menüyü açıyor' {
                Show-Desktop
                $root = [Windows.Automation.AutomationElement]::RootElement; $tray = $null
                $name = { param($e) try { $e.Current.Name } catch { '' } }
                # Simge gizli bölümdeyse önce ok düğmesi açılır; taşma penceresi UI Automation kökünden bulunur
                $find = {
                    foreach ($top in $root.FindAll('Children', [Windows.Automation.Condition]::TrueCondition)) {
                        if ($top.Current.ClassName -notmatch 'Tray|Overflow') { continue }
                        foreach ($e in $top.FindAll('Descendants', [Windows.Automation.Condition]::TrueCondition)) { if ((& $name $e) -match '^Festivo' -and $e.Current.BoundingRectangle.Width -gt 0 -and $e.Current.ClassName -notmatch 'TaskList') { return $e } }
                    }
                }
                $tray = & $find
                if (-not $tray) {
                    $bar = ([Desktop]::TopLevel() | Where-Object Class -eq 'Shell_TrayWnd' | Select-Object -First 1).Handle; $c = Find-Element $bar 'Show Hidden Icons|hidden icons|Gizli simge' ''; Assert ([bool]$c) 'Gizli simgeler düğmesi yok'
                    $r2 = $c.Current.BoundingRectangle; [Native2]::Move([int]($r2.X + $r2.Width / 2), [int]($r2.Y + $r2.Height / 2)); [Native2]::Button($false); Start-Sleep 2; $tray = & $find
                    if (-not $tray) { foreach ($top in $root.FindAll('Children', [Windows.Automation.Condition]::TrueCondition)) { Write-Host "$($top.Current.ClassName) | $($top.Current.Name)"; if ($top.Current.ClassName -match 'Overflow') { foreach ($e in $top.FindAll('Descendants', [Windows.Automation.Condition]::TrueCondition)) { Write-Host "    $($e.Current.ClassName) | $(& $name $e)" } } } }
                }
                Assert ([bool]$tray) 'Tepsi simgesi bulunamadı'
                $r2 = $tray.Current.BoundingRectangle; [Native2]::Move([int]($r2.X + $r2.Width / 2), [int]($r2.Y + $r2.Height / 2)); Start-Sleep 1; [Native2]::Button($true); Start-Sleep 3; Save-Screen 'tepsi-menusu'
                $m = [Desktop]::TopLevel() | Where-Object { $_.Pid -eq $f.Process.Id -and $_.Class -like 'HwndWrapper*' -and $_.Text -ne 'Festivo' } | Select-Object -First 1; Assert ([bool]$m) 'Menü açılmadı'
                $items = @([Windows.Automation.AutomationElement]::FromHandle($m.Handle).FindAll('Descendants', [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::MenuItem)) | ForEach-Object { $_.Current.Name })
                [Native2]::Chord(@(), 0x1B); Assert ($items.Count -ge 12 -and -not ($items | Where-Object { -not $_ })) "Öğeler: $($items -join ', ')"; "$($items.Count) öğe, hepsinin adı var"
            }
            Stop-Festivo $f
        }
    }
}
catch { Write-Host $_.ScriptStackTrace; Add-Result 'Senaryo yarıda kaldı' 'Kaldı' $_.Exception.Message; Save-Screen 'yarida-kaldi' }
finally {
    if (Test-Path (Join-Path $data 'logs')) { Copy-Item (Join-Path $data 'logs') (Join-Path $logs 'festivo') -Recurse -Force -ErrorAction SilentlyContinue }
    ConvertTo-Json -InputObject $results.ToArray() -Depth 3 | Set-Content (Join-Path $Out 'sonuc.json') -Encoding utf8
}
exit [int](@($results | Where-Object Sonuc -eq 'Kaldı').Count -gt 0)
