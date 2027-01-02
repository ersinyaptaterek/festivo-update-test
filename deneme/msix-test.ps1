<#
.SYNOPSIS
  Festivo MSIX paketinin gerçek kurulum denemesi. YALNIZ GitHub'ın silinen makinesinde çalışır.
.DESCRIPTION
  Yayımlanmış taşınabilir paketin dosyalarından MSIX üretir, makinede doğup makineyle silinen sertifikayla imzalar ve dener:
    paket   kurulum, açılış, veri yeri, "Windows ile başlat", güncelleme sayfası, .festivo dosyası, yükseltme, kaldırma
    appinstaller  web MSIX: .appinstaller dosyasından kurulum ve Windows'un kendi yaptığı güncelleme
    kanal   web kurulumu varken mağaza paketi: tek örnek, ayar ve profiller, çift başlangıç
    wack    Windows App Certification Kit raporu
    oturum  ikinci kullanıcı, gerçek uzak masaüstü oturumu: oturum açılınca başlama (web ve MSIX) ve uzak oturumda kare hızı
  -Zips: Festivo-Portable-<sürüm>.zip dosyaları. -Extra: kanal ve sürüm başına bildirim, logolar ve kaynak dizini (New-MsixTrial.ps1 üretir).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('paket', 'appinstaller', 'kanal', 'wack', 'oturum')][string]$Scenario,
    [Parameter(Mandatory)][string]$Zips,
    [Parameter(Mandatory)][string]$Extra,
    [Parameter(Mandatory)][string]$Seed,
    [string]$Setup,
    [string]$OldVersion = '1.4.0',
    [string]$NewVersion = '1.4.1',
    [Parameter(Mandatory)][string]$Out
)
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') { Write-Host 'DURDU: yalnız GitHub Actions makinesinde çalışır.'; exit 3 }
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -Path (Join-Path $PSScriptRoot 'Desktop.cs')
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms
Import-Module Appx -UseWindowsPowerShell -WarningAction SilentlyContinue
# Ortak işlevler upgrade-test.ps1'den alınır (yalnız işlev tanımları; betiğin kendisi çalışmaz)
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'upgrade-test.ps1'), [ref]$null, [ref]$null)
foreach ($f in $ast.FindAll({ $args[0] -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }

$Out = (New-Item -ItemType Directory -Force $Out).FullName
$png = Join-Path $Out 'png'; $logs = Join-Path $Out 'log'; New-Item -ItemType Directory -Force $png, $logs | Out-Null
$results = [Collections.Generic.List[object]]::new()
$work = (New-Item -ItemType Directory -Force (Join-Path $env:RUNNER_TEMP 'msix')).FullName
$realData = Join-Path $env:LOCALAPPDATA 'Festivo'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$startupName = '^Windows ile başlat$'
$volatile = '^(logs\\|panel)'
$script:logStart = 0

function Find-Tool([string]$Name) {
    $t = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\$Name" -ErrorAction SilentlyContinue | Sort-Object FullName | Select-Object -Last 1
    if (-not $t) { throw "$Name bulunamadı" }
    $t.FullName
}
function New-Package([string]$Version, [string]$Channel) {
    $layout = Join-Path $work "$Channel-$Version"
    Expand-Archive (Join-Path $Zips "Festivo-Portable-$Version.zip") $layout -Force
    $layout = (Get-ChildItem $layout -Recurse -Filter Festivo.exe | Select-Object -First 1).DirectoryName
    foreach ($n in 'portable.flag', 'FestivoData') { if (Test-Path (Join-Path $layout $n)) { Remove-Item (Join-Path $layout $n) -Recurse -Force } }
    if ($Channel -eq 'store') { Get-ChildItem $layout -Filter 'Festivo.Updater.*' | Remove-Item -Force }
    Copy-Item (Join-Path $Extra "$Channel-$Version\*") $layout -Recurse -Force
    $msix = Join-Path $work "Festivo-$Channel-$Version.msix"
    $o = & (Find-Tool makeappx.exe) pack /o /d $layout /p $msix 2>&1
    if ($LASTEXITCODE -ne 0) { throw ($o | Select-Object -Last 5 | Out-String) }
    $o = & (Find-Tool signtool.exe) sign /fd SHA256 /s My /sha1 $script:cert.Thumbprint /q $msix 2>&1
    if ($LASTEXITCODE -ne 0) { throw ($o | Out-String) }
    $msix
}
function Get-Package { Get-AppxPackage | Where-Object Name -like 'Festivo.*' | Select-Object -First 1 }
function Use-Package {
    $script:pkg = Get-Package
    Assert ($null -ne $script:pkg) 'Paket kurulu değil'
    $script:exe = Join-Path $script:pkg.InstallLocation 'Festivo.exe'
    $script:store = Join-Path $env:LOCALAPPDATA "Packages\$($script:pkg.PackageFamilyName)"
    $script:virtual = Join-Path $script:store 'LocalCache\Local\Festivo'
    $script:taskKey = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData\$($script:pkg.PackageFamilyName)\FestivoStartup"
}
# Başlat menüsünün yaptığı gibi açar: süreç paket kimliğini kesin alır
function Start-Packaged([switch]$NoPanel) {
    $before = @(Get-Process Festivo -ErrorAction SilentlyContinue).Id
    Start-Process explorer.exe "shell:AppsFolder\$($script:pkg.PackageFamilyName)!Festivo"
    $p = Wait-Until { Get-Process Festivo -ErrorAction SilentlyContinue | Where-Object { $_.Id -notin $before } | Select-Object -First 1 } 60 'Festivo süreci başlamadı'
    $null = $p.Handle
    if ($NoPanel) { return $p }
    $w = Wait-Until { [Desktop]::TopLevel() | Where-Object { $_.Pid -eq $p.Id -and $_.Class -like 'HwndWrapper*' -and $_.Text -eq 'Festivo' } | Select-Object -First 1 } 60 'Panel açılmadı'
    Start-Sleep -Seconds 6
    [pscustomobject]@{ Process = $p; Window = $w.Handle }
}
# Windows'un tuttuğu başlangıç görevi durumu: 0 kapalı, 1 kullanıcı kapattı, 2 açık
function Get-TaskState {
    $v = (Get-Item $script:taskKey -ErrorAction SilentlyContinue)?.GetValue('State')
    if ($null -eq $v) { 'yok' } else { [int]$v }
}
function Get-ProfileCount([string]$Dir) { @(Get-ChildItem (Join-Path $Dir 'profiles') -Filter *.json -ErrorAction SilentlyContinue).Count }
function Get-Presence([string]$Path) { if (Test-Path $Path) { 'var' } else { 'yok' } }

try {
    Test-That 'Makine' { "$((Get-CimInstance Win32_OperatingSystem).Caption) $([Environment]::OSVersion.Version)" }
    $subject = ([xml](Get-Content (Join-Path $Extra "store-$NewVersion\AppxManifest.xml") -Raw -Encoding UTF8)).Package.Identity.Publisher
    $script:cert = New-SelfSignedCertificate -Type Custom -Subject $subject -KeyUsage DigitalSignature -KeyExportPolicy NonExportable -CertStoreLocation Cert:\CurrentUser\My `
        -NotAfter (Get-Date).AddDays(1) -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
    $cer = Join-Path $work 'deneme.cer'
    Export-Certificate -Cert $script:cert -FilePath $cer | Out-Null
    Import-Certificate $cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null

    switch ($Scenario) {
        'paket' {
            $old = New-Package $OldVersion 'web-msix'; $new = New-Package $NewVersion 'web-msix'
            Test-That "MSIX $OldVersion kuruldu" { Add-AppxPackage -Path $old; Use-Package; "$($script:pkg.PackageFullName), imza $($script:pkg.SignatureKind)" }
            Use-Package
            New-Item -ItemType Directory -Force (Split-Path $script:virtual) | Out-Null
            Copy-Item $Seed $script:virtual -Recurse
            $f = Start-Packaged
            Test-That 'Paketten açıldı, paneli geldi' {
                Save-Screen 'panel' $f.Window
                Assert ($f.Process.Path -like "$($script:pkg.InstallLocation)*") $f.Process.Path
                Split-Path $f.Process.Path
            }
            Test-That 'Veri yeri' {
                $n = Get-ChildItem $script:virtual -Recurse -File | Sort-Object LastWriteTime | Select-Object -Last 1
                Assert ($n.LastWriteTime -gt $f.Process.StartTime) 'Paket klasörüne yazılmadı'
                "yazılan: Packages\<paket>\LocalCache\Local\Festivo; %LOCALAPPDATA%\Festivo $(Get-Presence $realData)"
            }
            Test-That 'REQ-15-02 Güncellemeler sayfası: Windows yönetiyor, kendi indirmesi yok' {
                Open-Page $f.Window 'Güncellemeler'; Save-Screen 'guncellemeler' $f.Window
                [void](Wait-Element $f.Window 'Güncellemeleri Windows yönetir' '')
                $b = Find-Element $f.Window '^(Şimdi denetle|Şimdi güncelle|İndir|Kur ve yeniden başlat)' 'Button'
                Assert (-not $b) 'İndirme ya da denetleme düğmesi var'
                'metin doğru, indirme düğmesi yok'
            }
            Test-That 'REQ-11-05 Windows ile başlat: açma ve kapatma Windows başlangıç görevine yansıyor' {
                Open-Page $f.Window 'Ayarlar'; $s = @(Get-TaskState)
                Set-Toggle $f.Window $startupName $true; Start-Sleep 2; $s += Get-TaskState; Save-Screen 'baslangic-acik' $f.Window
                $ui = Get-Toggle $f.Window $startupName; $run = (Get-Item $runKey -ErrorAction SilentlyContinue)?.GetValue('Festivo')
                Set-Toggle $f.Window $startupName $false; Start-Sleep 2; $s += Get-TaskState
                $text = "durum $($s -join ' → ') (2 = açık), anahtar $ui, Run kaydı '$run'"
                Assert ($s[1] -eq 2 -and $ui -and $s[2] -ne 2 -and -not $run) $text
                $text
            }
            Test-That 'REQ-11-05 Kullanıcı Windows ayarlarından kapattıysa anahtar kapalı kalıyor ve nedeni yazılıyor' {
                Set-Toggle $f.Window $startupName $true; Start-Sleep 2; Stop-Festivo $f
                Set-ItemProperty $script:taskKey State 1
                $script:second = Start-Packaged; Open-Page $script:second.Window 'Ayarlar'; $a = Get-Toggle $script:second.Window $startupName
                Set-Toggle $script:second.Window $startupName $true; Start-Sleep 2; $b = Get-Toggle $script:second.Window $startupName
                Save-Screen 'baslangic-engelli' $script:second.Window
                [void](Wait-Element $script:second.Window 'Görev Yöneticisi' 'Text')
                Assert (-not $a -and -not $b) "anahtar: $a, $b"
                "anahtar kapalı, durum $(Get-TaskState), açıklama görünüyor"
            }
            foreach ($x in $f, $script:second) { if ($x -and -not $x.Process.HasExited) { Stop-Festivo $x } }
            $before = Get-Hashes $script:virtual $volatile
            Test-That "MSIX yükseltmesi $OldVersion → $NewVersion veriyi değiştirmedi" {
                Add-AppxPackage -Path $new; Use-Package
                Assert ("$($script:pkg.Version)" -eq "$NewVersion.0") "$($script:pkg.Version)"
                $d = @(Compare-Hashes $before (Get-Hashes $script:virtual $volatile)); Assert ($d.Count -eq 0) ($d -join ', ')
                "$($script:pkg.Version), $($before.Count) dosya aynı"
            }
            $f = Start-Packaged
            Test-That "Yükseltilen $NewVersion verileri okuyor" {
                Open-Page $f.Window 'Profiller'; [void](Wait-Element $f.Window 'Yükseltme profili Ağaç' ''); Save-Screen 'yeni-profiller' $f.Window
                'profiller listede'
            }
            Test-That '.festivo dosyası pakete bağlı' {
                $scene = (Get-Content (Join-Path $Seed 'settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 60 -AsHashtable).scene
                foreach ($o in $scene.objects) { if ($o.ornaments) { $o.ornaments.pins = @() } }
                $tmp = Join-Path $work 'tasarim'; New-Item -ItemType Directory -Force $tmp | Out-Null
                [IO.File]::WriteAllText("$tmp\scene.json", ($scene | ConvertTo-Json -Depth 60))
                [IO.File]::WriteAllText("$tmp\festivo.json", '{"format":"festivo-design","formatVersion":1,"name":"Çift tıklanan tasarım","app":"1.4.0"}')
                Compress-Archive "$tmp\*" "$tmp.zip" -Force; $design = Join-Path $work 'Deneme.festivo'; Move-Item "$tmp.zip" $design -Force
                $n = Get-ProfileCount $script:virtual; Start-Process $design
                [void](Wait-Until { (Get-ProfileCount $script:virtual) -eq $n + 1 } 60 'Profil eklenmedi')
                "$n → $(Get-ProfileCount $script:virtual) profil"
            }
            Stop-Festivo $f
            Test-That 'Kaldırma paketi ve verisini sildi' {
                Remove-AppxPackage -Package $script:pkg.PackageFullName; Start-Sleep 3
                Assert ($null -eq (Get-Package)) 'Paket duruyor'
                Assert (-not (Test-Path $script:virtual)) 'Paketin veri klasörü duruyor'
                "paket klasörü $(Get-Presence $script:store), %LOCALAPPDATA%\Festivo $(Get-Presence $realData)"
            }
        }
        'appinstaller' {
            # Yayındaki şablonun aynısı; yalnız iki değer değişir: bekleme 24 saat değil 0, onay penceresi kapalı (denemede basacak kimse yok)
            $share = (New-Item -ItemType Directory -Force (Join-Path $work 'paylasim')).FullName
            # App Installer parçalı indirme (Range) ister; makinenin kendi içindeki küçük sunucu bunu karşılar
            [IO.File]::WriteAllText("$work\sunucu.ps1", @'
param($Dir)
$l = [Net.HttpListener]::new(); $l.Prefixes.Add('http://localhost:8123/'); $l.Start()
while ($true) {
    $c = $l.GetContext(); $q = $c.Response
    try {
        $f = Join-Path $Dir ([IO.Path]::GetFileName($c.Request.Url.LocalPath))
        [IO.File]::AppendAllText("$Dir\..\sunucu.log", "$(Get-Date -Format HH:mm:ss) $($c.Request.HttpMethod) $($c.Request.Url.LocalPath) $($c.Request.Headers['Range'])" + [Environment]::NewLine)
        if (-not (Test-Path $f -PathType Leaf)) { $q.StatusCode = 404; continue }
        $s = [IO.File]::Open($f, 'Open', 'Read', 'ReadWrite'); $from = 0L; $to = $s.Length - 1
        if ($c.Request.Headers['Range'] -match 'bytes=(\d+)-(\d*)') {
            $from = [long]$Matches[1]; if ($Matches[2]) { $to = [Math]::Min([long]$Matches[2], $to) }
            $q.StatusCode = 206; $q.Headers['Content-Range'] = "bytes $from-$to/$($s.Length)"
        }
        $q.Headers['Accept-Ranges'] = 'bytes'; $q.ContentType = if ($f -like '*.appinstaller') { 'application/appinstaller' } else { 'application/msixbundle' }
        $q.ContentLength64 = $to - $from + 1
        if ($c.Request.HttpMethod -ne 'HEAD') {
            $s.Position = $from; $left = $to - $from + 1; $b = [byte[]]::new(1MB)
            while ($left -gt 0) { $n = $s.Read($b, 0, [int][Math]::Min($left, $b.Length)); if ($n -le 0) { break }; $q.OutputStream.Write($b, 0, $n); $left -= $n }
        }
    }
    catch { [IO.File]::AppendAllText("$Dir\..\sunucu.log", "  $($_.Exception.Message)" + [Environment]::NewLine) }
    finally { if ($s) { $s.Dispose(); $s = $null }; try { $q.Close() } catch { } }
}
'@)
            $server = Start-Process pwsh -ArgumentList '-NoProfile', '-File', "$work\sunucu.ps1", $share -WindowStyle Hidden -PassThru
            function Publish-Trial([string]$Version) {
                $in = (New-Item -ItemType Directory -Force (Join-Path $work "bundle-$Version")).FullName
                Copy-Item (New-Package $Version 'web-msix') (Join-Path $in 'Festivo-x64.msix')
                $bundle = Join-Path $share "Festivo-$Version.msixbundle"
                $o = & (Find-Tool makeappx.exe) bundle /o /d $in /bv "$Version.0" /p $bundle 2>&1
                if ($LASTEXITCODE -ne 0) { throw ($o | Select-Object -Last 5 | Out-String) }
                $o = & (Find-Tool signtool.exe) sign /fd SHA256 /s My /sha1 $script:cert.Thumbprint /q $bundle 2>&1
                if ($LASTEXITCODE -ne 0) { throw ($o | Out-String) }
                $x = [IO.File]::ReadAllText((Resolve-Path (Join-Path $Extra 'Festivo.appinstaller')))
                $x = $x.Replace('$APPINSTALLER_URI$', 'http://localhost:8123/Festivo.appinstaller').Replace('$BUNDLE_URI$', "http://localhost:8123/Festivo-$Version.msixbundle").Replace('$MSIX$', "$Version.0")
                $x = $x.Replace('HoursBetweenUpdateChecks="24" ShowPrompt="true"', 'HoursBetweenUpdateChecks="0" ShowPrompt="false"')
                Assert ($x -notmatch '\$[A-Z_]+\$' -and $x -match 'HoursBetweenUpdateChecks="0"') 'Şablon doldurulamadı'
                [IO.File]::WriteAllText((Join-Path $share 'Festivo.appinstaller'), $x)
            }
            Publish-Trial $OldVersion
            Test-That "REQ-15-02 .appinstaller dosyasından $OldVersion kuruldu" {
                Add-AppxPackage -AppInstallerFile 'http://localhost:8123/Festivo.appinstaller'; Use-Package
                Assert ($script:pkg.Version -eq "$OldVersion.0") $script:pkg.Version
                "$($script:pkg.PackageFullName)"
            }
            Use-Package
            New-Item -ItemType Directory -Force (Split-Path $script:virtual) | Out-Null; Copy-Item $Seed $script:virtual -Recurse
            $f = Start-Packaged; Stop-Festivo $f; $profiles = Get-ProfileCount $script:virtual
            Publish-Trial $NewVersion
            Copy-Item "$work\sunucu.log" $logs
            Test-That "REQ-15-02 Windows $NewVersion sürümünü kendisi kurdu" {
                $n = 0
                while ((Get-Package).Version -ne "$NewVersion.0") {
                    $n++; Copy-Item "$work\sunucu.log" $logs -Force; Assert ($n -le 4) "4 açılıştan sonra hâlâ $((Get-Package).Version)"
                    $f = Start-Packaged; Start-Sleep 25; Stop-Festivo $f
                    $until = (Get-Date).AddSeconds(45); while ((Get-Date) -lt $until -and (Get-Package).Version -ne "$NewVersion.0") { Start-Sleep 3 }
                }
                Copy-Item "$work\sunucu.log" $logs -Force
                "$n. açılış ve kapanıştan sonra $((Get-Package).Version)"
            }
            Use-Package; $f = Start-Packaged
            Test-That 'REQ-15-02 Güncellemeden sonra açılıyor, profiller duruyor, sayfa Windows diyor' {
                Open-Page $f.Window 'Güncellemeler'; Save-Screen 'appinstaller' $f.Window
                [void](Wait-Element $f.Window 'Güncellemeleri Windows yönetir' '')
                Assert ((Get-ProfileCount $script:virtual) -eq $profiles) "profil $profiles → $(Get-ProfileCount $script:virtual)"
                "sürüm $($script:pkg.Version), profil $profiles"
            }
            Stop-Festivo $f; $server.Kill()
        }
        'kanal' {
            $msix = New-Package $NewVersion 'store'
            $r = Invoke-Silent (Resolve-Path $Setup).Path 'kur-web'; if ($r.Code -ne 0) { throw "Kurulum kodu $($r.Code)" }
            if (Test-Path $realData) { Remove-Item $realData -Recurse -Force }
            Copy-Item $Seed $realData -Recurse; $data = $realData
            $webExe = Join-Path $env:LOCALAPPDATA 'Programs\Festivo\Festivo.exe'; $script:exe = $webExe
            $web = Start-Festivo $NewVersion
            Open-Page $web.Window 'Ayarlar'; Set-Toggle $web.Window $startupName $true; Start-Sleep 2
            Test-That 'Mağaza paketi web kurulumunun yanına kuruldu' { Add-AppxPackage -Path $msix; Use-Package; $script:pkg.PackageFullName }
            Use-Package
            Test-That 'REQ-13-05 İkinci kanal açılmadı, çalışan örnek sürdü' {
                $p = Start-Packaged -NoPanel; Assert $p.WaitForExit(30000) 'İkinci örnek kapanmadı'
                $run = @(Get-Process Festivo); Assert ($run.Count -eq 1 -and $run[0].Id -eq $web.Process.Id) "çalışan: $($run.Id -join ',')"
                'tek süreç, web kurulumu'
            }
            Stop-Festivo $web
            $before = Get-Hashes $realData $volatile
            $s = Start-Packaged
            Test-That 'REQ-13-05 Mağaza paketi web kurulumunun ayar ve profillerini görüyor' {
                Open-Page $s.Window 'Profiller'; Save-Screen 'magaza-profiller' $s.Window
                [void](Wait-Element $s.Window 'Yükseltme profili Ağaç' ''); 'profiller listede'
            }
            Test-That 'REQ-15-02 Güncellemeler sayfası Microsoft Store diyor' {
                Open-Page $s.Window 'Güncellemeler'; Save-Screen 'magaza-guncelleme' $s.Window
                [void](Wait-Element $s.Window 'Güncellemeleri Microsoft Store yönetir' ''); 'metin doğru'
            }
            Test-That 'REQ-13-05 Çift başlangıç durumu' {
                Open-Page $s.Window 'Ayarlar'; Save-Screen 'magaza-ayarlar' $s.Window; $sees = Get-Toggle $s.Window $startupName
                Set-Toggle $s.Window $startupName $true; Start-Sleep 2
                "web Run kaydı $(if ((Get-Item $runKey).GetValue('Festivo')) { 'duruyor' } else { 'yok' }), mağaza anahtarı önce $sees, başlangıç görevi $(Get-TaskState)"
            }
            Stop-Festivo $s
            Test-That 'Mağaza paketinin yazdıkları' {
                $d = @(Compare-Hashes $before (Get-Hashes $realData $volatile))
                $v = @(Get-ChildItem $script:virtual -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName.Substring($script:virtual.Length + 1) })
                "web klasöründe değişen: $(if ($d) { $d -join ', ' } else { 'yok' }); paket klasöründe: $(if ($v) { $v -join ', ' } else { 'yok' })"
            }
            Test-That 'REQ-13-05 Paket kaldırılınca web kurulumu verisiyle çalışıyor' {
                Remove-AppxPackage -Package $script:pkg.PackageFullName; $script:exe = $webExe
                $web = Start-Festivo $NewVersion; Open-Page $web.Window 'Profiller'
                [void](Wait-Element $web.Window 'Yükseltme profili Ağaç' ''); Save-Screen 'web-geri' $web.Window; Stop-Festivo $web
                'profiller yerinde'
            }
        }
        'wack' {
            $msix = New-Package $NewVersion 'store'
            $appcert = "${env:ProgramFiles(x86)}\Windows Kits\10\App Certification Kit\appcert.exe"
            Test-That 'Windows App Certification Kit var' { Assert (Test-Path $appcert) 'appcert.exe yok'; (Get-Item $appcert).VersionInfo.ProductVersion }
            $report = Join-Path $Out 'wack.xml'
            & $appcert reset | Out-Null
            & $appcert test -appxpackagepath $msix -reportoutputpath $report | Tee-Object (Join-Path $logs 'wack.txt') | Out-Host
            Test-That 'REQ-13-07 WACK raporu' {
                Assert (Test-Path $report) 'Rapor yok'
                $x = [xml](Get-Content $report -Raw)
                $bad = @($x.SelectNodes('//TEST') | Where-Object { $_.RESULT.InnerText -ne 'PASS' } | ForEach-Object { "$($_.RESULT.InnerText) $($_.NAME)" })
                $text = "genel $($x.REPORT.OVERALL_RESULT); geçmeyen: $($bad -join ' | ')"
                Assert ($x.REPORT.OVERALL_RESULT -eq 'PASS') $text
                $text
            }
        }
        'oturum' {
            # Silinen makinede, makineyle birlikte yok olan kullanıcı; parola rastgele ve günlüğe yazılmaz
            $user = 'festivodeneme'; $box = 'C:\festivo-oturum'; $userLogs = Join-Path (Split-Path $env:USERPROFILE) "$user\AppData\Local\Festivo\logs"
            $pass = [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(18)) + 'aA1!'
            Write-Host "::add-mask::$pass"
            New-LocalUser $user -Password (ConvertTo-SecureString $pass -AsPlainText -Force) -PasswordNeverExpires | Out-Null
            Add-LocalGroupMember -Group 'Users' -Member $user -ErrorAction SilentlyContinue
            Add-LocalGroupMember -Group 'Remote Desktop Users' -Member $user
            New-Item -ItemType Directory -Force $box, "$box\out" | Out-Null; icacls $box /grant "${user}:(OI)(CI)M" | Out-Null
            Copy-Item (New-Package $NewVersion 'store') "$box\store.msix"; Copy-Item (Resolve-Path $Setup).Path "$box\kur.exe"; Copy-Item $Seed "$box\veri" -Recurse
            Copy-Item (Join-Path $PSScriptRoot 'Desktop.cs'), (Join-Path $PSScriptRoot 'upgrade-test.ps1'), (Join-Path $PSScriptRoot 'msix-test.ps1') $box
            Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' fDenyTSConnections 0
            foreach ($k in 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE') { New-Item $k -Force | Out-Null; Set-ItemProperty $k DisablePrivacyExperience 1 }
            New-Item 'HKCU:\Software\Microsoft\Terminal Server Client' -Force | Out-Null
            Set-ItemProperty 'HKCU:\Software\Microsoft\Terminal Server Client' AuthenticationLevelOverride 0
            cmdkey /generic:TERMSRV/127.0.0.2 /user:$user /pass:$pass | Out-Null

            function Get-SessionId { (Get-Process explorer -IncludeUserName -ErrorAction SilentlyContinue | Where-Object UserName -like "*\$user" | Select-Object -First 1).SessionId }
            function Get-UserFestivo { @(Get-Process Festivo -IncludeUserName -ErrorAction SilentlyContinue | Where-Object UserName -like "*\$user") }
            function Open-Session {
                $script:rdp = Start-Process mstsc -ArgumentList '/v:127.0.0.2 /w:1280 /h:800' -PassThru
                $id = Wait-Until { Get-SessionId } 120 'Uzak oturum açılmadı'; Start-Sleep 10; $id
            }
            function Close-Session {
                $id = Get-SessionId; if ($id) { logoff $id }; [void](Wait-Until { -not (Get-SessionId) } 60 'Oturum kapanmadı')
                if (-not $script:rdp.HasExited) { Stop-Process -Id $script:rdp.Id -Force -ErrorAction SilentlyContinue }; Start-Sleep 5
            }
            # Betiği uzak oturumun içinde çalıştırır; çıktısını döndürür
            function Invoke-InSession([string]$Name, [string]$Code) {
                $done = "$box\out\$Name.txt"
                [IO.File]::WriteAllText("$box\$Name.ps1", "`$ErrorActionPreference = 'Stop'; `$box = '$box'; `$r = try { & {`n$Code`n} *>&1 | Out-String } catch { 'HATA ' + `$_.Exception.Message + ' ' + `$_.InvocationInfo.ScriptLineNumber }; [IO.File]::WriteAllText('$done', `$r)", [Text.UTF8Encoding]::new($true))
                $a = New-ScheduledTaskAction -Execute (Get-Command pwsh).Source -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $box\$Name.ps1"
                Register-ScheduledTask "festivo-$Name" -Action $a -Principal (New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive) -Force | Out-Null
                Start-ScheduledTask "festivo-$Name"
                [void](Wait-Until { Test-Path $done } 240 "Oturum içi adım bitmedi: $Name"); Start-Sleep 1
                $t = (Get-Content $done -Raw -Encoding UTF8); Copy-Item $done $logs; if ($t -match '^HATA') { throw $t }; "$t".Trim()
            }
            $look = @'
Add-Type -Path "$box\Desktop.cs"; Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$b = [Windows.Forms.SystemInformation]::VirtualScreen; $i = [Drawing.Bitmap]::new($b.Width, $b.Height); $g = [Drawing.Graphics]::FromImage($i); $g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size); $i.Save("$box\out\NAME.png")
$w = @([Desktop]::TopLevel() | Where-Object { $_.Class -like 'HwndWrapper*' -and $_.Text -eq 'Festivo' }).Count
$k = @([Desktop]::TopLevel() | Where-Object { $_.Class -eq 'FestivoOverlayWindow' }).Count
"uzak=$([Windows.Forms.SystemInformation]::TerminalServerSession) panel=$w katman=$k surec=$(@(Get-Process Festivo -ErrorAction SilentlyContinue | Where-Object SessionId -eq (Get-Process -Id $PID).SessionId | ForEach-Object { if ($_.Path -like '*WindowsApps*') { 'magaza' } else { 'web' } }) -join ',')"
'@
            try {
                Test-That 'Uzak masaüstü oturumu açıldı' { "oturum $(Open-Session)" }
                $r = Invoke-InSession 'kur' @'
$p = Start-Process "$box\kur.exe" -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LANG=tr /TASKS="startup"' -PassThru -Wait; "kurulum $($p.ExitCode)"
Get-Process Festivo -ErrorAction SilentlyContinue | Where-Object SessionId -eq (Get-Process -Id $PID).SessionId | Stop-Process -Force; Start-Sleep 2
$d = "$env:LOCALAPPDATA\Festivo"; if (Test-Path $d) { Remove-Item $d -Recurse -Force }; Copy-Item "$box\veri" $d -Recurse
"kayıt: $((Get-Item HKCU:\Software\Microsoft\Windows\CurrentVersion\Run).GetValue('Festivo'))"
'@
                Write-Host $r; Close-Session
                Test-That 'REQ-11-05 Web kurulumu: oturum açılınca arka planda başladı' {
                    [void](Open-Session); [void](Wait-Until { Get-UserFestivo } 180 'Festivo başlamadı'); Start-Sleep 75
                    $t = Invoke-InSession 'bak-web' $look.Replace('NAME', 'oturum-web'); Assert ($t -match 'panel=0 katman=[1-9]\d* surec=web$') $t; $t
                }
                Test-That 'REQ-16-10 Uzak masaüstünde kare hızı 10''a iniyor' {
                    $l = @(Get-ChildItem "$userLogs\festivo-*.log" | ForEach-Object { Get-Content $_ -Encoding UTF8 } | Where-Object { $_ -match 'Katman \S*DISPLAY.*hedef' })
                    $l | Set-Content (Join-Path $logs 'uzak-katman.txt'); Assert ($l.Count -gt 0) 'Katman satırı yok'
                    Assert ($l[-1] -match 'hedef 10/') $l[-1]; $l[-1] -replace '^.*INF ', ''
                }
                # Mağaza paketi aynı kullanıcıda: anahtar uygulamanın kendi Ayarlar sayfasından açılır (Windows görevi yalnız uygulama isteyince etkinleştirir)
                $r = Invoke-InSession 'msix' @'
Add-Type -Path "$box\Desktop.cs"; Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms
Import-Module Appx -UseWindowsPowerShell -WarningAction SilentlyContinue
foreach ($n in 'upgrade-test.ps1', 'msix-test.ps1') { $ast = [Management.Automation.Language.Parser]::ParseFile("$box\$n", [ref]$null, [ref]$null); foreach ($f in $ast.FindAll({ $args[0] -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) } }
$startupName = '^Windows ile başlat$'; $png = "$box\out"; $Scenario = 'oturum'
foreach ($p in Get-Process Festivo | Where-Object SessionId -eq (Get-Process -Id $PID).SessionId) { $null = $p.Handle; Stop-Festivo ([pscustomobject]@{ Process = $p }) }
Add-AppxPackage -Path "$box\store.msix"; Use-Package
$s = Start-Packaged; Open-Page $s.Window 'Ayarlar'; Set-Toggle $s.Window $startupName $true; Start-Sleep 3; Save-Screen 'msix-anahtar' $s.Window
"paket $($script:pkg.PackageFullName), anahtar $(Get-Toggle $s.Window $startupName), görev durumu $(Get-TaskState)"; Stop-Festivo $s
'@
                Write-Host $r; Close-Session
                Test-That 'REQ-13-05 İki sürüm de başlangıçta açık: tek süreç; panel durumu' {
                    [void](Open-Session); [void](Wait-Until { Get-UserFestivo } 180 'Festivo başlamadı'); Start-Sleep 60
                    $t = Invoke-InSession 'bak-iki' $look.Replace('NAME', 'oturum-iki'); Assert ($t -match 'surec=(web|magaza)$') $t; $t
                }
                $r = Invoke-InSession 'web-kaldir' "Remove-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Run -Name Festivo; 'web başlangıç kaydı silindi'"
                Write-Host $r; Close-Session
                Test-That 'REQ-11-05 MSIX: oturum açılınca arka planda başladı' {
                    [void](Open-Session); [void](Wait-Until { Get-UserFestivo } 180 'Festivo başlamadı'); Start-Sleep 40
                    $t = Invoke-InSession 'bak-msix' $look.Replace('NAME', 'oturum-msix'); Assert ($t -match 'panel=0 katman=[1-9]\d* surec=magaza$') $t; $t
                }
            }
            finally {
                Save-Screen 'oturum-son'; Copy-Item "$box\out\*.png" $png -ErrorAction SilentlyContinue
                Copy-Item $userLogs (Join-Path $logs 'festivo-uzak') -Recurse -ErrorAction SilentlyContinue
                cmdkey /delete:TERMSRV/127.0.0.2 | Out-Null
            }
        }
    }
}
catch { Add-Result 'Senaryo tamamlandı' 'Kaldı' "$($_.Exception.Message) (satır $($_.InvocationInfo.ScriptLineNumber))"; Save-Screen 'hata' }
finally {
    $i = 0
    foreach ($d in $realData, $script:virtual) { $i++; if ($d -and (Test-Path "$d\logs")) { Copy-Item "$d\logs" (Join-Path $logs "festivo-$i") -Recurse -Force -ErrorAction SilentlyContinue } }
    $results | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $Out 'sonuc.json') -Encoding utf8
}
$failed = @($results | Where-Object Sonuc -eq 'Kaldı').Count
Write-Host "Toplam $($results.Count), kalan $failed"
exit ([int]($failed -gt 0))
