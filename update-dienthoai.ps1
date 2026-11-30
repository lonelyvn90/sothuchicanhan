# Lấy giá điện thoại và máy tính bảng phân khúc flagship / cận cao cấp -> dienthoai.json
# Nguồn: FPT Shop (dữ liệu JSON-LD công khai trong trang danh mục); vivo lấy từ Thế Giới Di Động vì FPT Shop không bán.
# Ảnh không tải về: app hiện ảnh trực tiếp từ trang bán hàng.
# Chạy: powershell -ExecutionPolicy Bypass -File update-dienthoai.ps1   (chạy được cả bằng pwsh)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
$ProgressPreference = 'SilentlyContinue'
function Get-Html($u) {
  Start-Sleep -Seconds 2
  $r = Invoke-WebRequest $u -UseBasicParsing -UserAgent 'Mozilla/5.0 (compatible; SoThuChi)' -TimeoutSec 90
  [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray())
}
function Clean($s) { ([System.Net.WebUtility]::HtmlDecode(($s -replace '<[^>]+>', ' ')) -replace '\s+', ' ').Trim() }

# ---------- Đọc danh sách sản phẩm ----------
function Read-Fpt($path, $brand) {
  $h = Get-Html "https://fptshop.com.vn/$path"
  foreach ($m in [regex]::Matches($h, '<script[^>]*application/ld\+json[^>]*>(.*?)</script>', 'Singleline')) {
    $j = $null; try { $j = $m.Groups[1].Value | ConvertFrom-Json } catch { continue }
    if ($j.'@type' -ne 'CollectionPage') { continue }
    foreach ($e in $j.mainEntity.itemListElement) {
      $it = $e.item; if (-not $it -or -not $it.offers.price) { continue }
      if ($it.brand.name -ne $brand) { continue }   # hãng không còn bán thì trang trả về danh sách chung
      [pscustomobject]@{ name = (Clean $it.name); brand = $brand; price = [int64]$it.offers.price; link = $it.url; src = 'fpt'
        img = ($it.image -replace '/unsafe/(?=[^/]+$)', '/unsafe/360x0/filters:format(webp):quality(75)/') }
    }
  }
}
function Read-Tgdd($path, $brand) {
  $h = Get-Html "https://www.thegioididong.com/$path"
  foreach ($b in ($h -split '<div data-product-code="' | Select-Object -Skip 1)) {
    $n = [regex]::Match($b, '<a title="([^"]+)" href="([^"]+)"'); $p = [regex]::Match($b, '<span>([\d\.]+)đ</span>'); $i = [regex]::Match($b, '<img[^>]*src="([^"]+)"')
    if (-not $n.Success -or -not $p.Success -or $n.Groups[1].Value -notmatch "^$brand\b") { continue }
    # bỏ tên màu đứng sau dung lượng
    $name = (Clean $n.Groups[1].Value) -replace '(\d+GB/\d+(GB|TB)).*$', '$1'
    [pscustomobject]@{ name = $name; brand = $brand; price = [int64]($p.Groups[1].Value -replace '\D', ''); link = 'https://www.thegioididong.com' + $n.Groups[2].Value; src = 'tgdd'; img = $i.Groups[1].Value }
  }
}

# ---------- Phân khúc: theo dòng máy và giá bán hiện tại của bản thấp nhất ----------
function Seg-Phone($n, $p) {
  $flag = $n -match '^iPhone (Duo|Air|\d+( Plus| Pro| Pro Max)?$)|Galaxy (S\d+|Z )(?!.*\bFE\b)|^Xiaomi \d+( Pro| Pro Max| Ultra)?$|^OPPO Find|^vivo X|^Honor Magic|^Nubia (Fold|Z)|RedMagic|^realme GT|^Google Pixel \d+( Pro|$)|^Huawei (Pura|Mate)'
  if (($flag -and $p -ge 17e6) -or $p -ge 25e6) { return 'flagship' }
  $near = $flag -or $n -match '^iPhone|\bFE\b|Galaxy A[5-9]\d|^Xiaomi \d+T|^OPPO Reno\d+( Pro)?$|^vivo V\d+( Pro)?$|^Honor \d+( Pro)?$|POCO F'
  $low = $n -match '^OPPO A\d|^Honor X|^vivo (Y|V\d+ FE)|Lite|^OPPO Reno\d+ F'
  if ((($near -and $p -ge 8e6) -or $p -ge 12e6) -and -not $low) { return 'near' }
}
function Seg-Tablet($n, $p) {
  $mid = $n -match '^iPad (Air|mini)|Tab S\d+ (FE|Lite)'
  if (-not $mid -and (($n -match '^iPad Pro|Galaxy Tab S\d+' -and $p -ge 15e6) -or $p -ge 20e6)) { return 'flagship' }
  if ($n -match 'Lite') { return }
  if ($mid -or ($p -ge 10e6 -and $n -notmatch '^iPad A\d+|Galaxy Tab A|^Honor Pad X|trẻ em')) { return 'near' }
}

# ---------- Gộp các phiên bản (dung lượng, WiFi/5G) của cùng một mẫu ----------
$tok = '\d+(?:GB|TB)(?:/\d+(?:GB|TB))?|\b(?i:Wi-?Fi)\b|\b[45]G\b|\bNano\b'
function Group-Models($rows, $kind) {
  $map = [ordered]@{}
  foreach ($r in $rows) {
    $bundle = ''; $n = $r.name; if ($n -match '^(.*?) - (Kèm .*)$') { $n = $Matches[1]; $bundle = $Matches[2] }
    $n = $n -replace '^oppo\b', 'OPPO' -replace '^vivo\b', 'vivo' -replace '^(iPad .*) 2025\b', '$1' -replace '\bpoco\b', 'POCO' -replace ' inch\b', ''
    $base = (($n -replace $tok, ' ') -replace '\s+', ' ').Trim()
    $t = @([regex]::Matches($n, $tok) | ForEach-Object { $_.Value })
    $conn = @($t | Where-Object { $_ -notmatch 'GB|TB' }); $mem = @($t | Where-Object { $_ -match 'GB|TB' }) -join '/'
    if ($kind -eq 'phone') { $conn = @() }
    $ver = @(@($conn + $mem) | Where-Object { $_ }) -join ' · '
    $k = $base.ToLower()
    if (-not $map.Contains($k)) { $map[$k] = [ordered]@{ name = $base; brand = $r.brand; seg = ''; price = [int64]0; img = $r.img; link = $r.link; src = $r.src; variants = @() } }
    if (-not @($map[$k].variants | Where-Object { $_.name -eq $ver -and $_.colors -eq $bundle }).Count) { $map[$k].variants += [ordered]@{ name = $ver; colors = $bundle; price = $r.price } }
  }
  foreach ($x in $map.Values) {
    $x.variants = @($x.variants | Sort-Object { $_.price })
    $x.price = [int64]$x.variants[0].price
    $x.seg = if ($kind -eq 'phone') { Seg-Phone $x.name $x.price } else { Seg-Tablet $x.name $x.price }
    if ($x.seg) { $x }
  }
}

$old = $null; if (Test-Path dienthoai.json) { $old = [IO.File]::ReadAllText("$PWD/dienthoai.json", [Text.Encoding]::UTF8) | ConvertFrom-Json }
$srcs = @{
  phone  = @(@('apple-iphone', 'Apple'), @('samsung', 'Samsung'), @('xiaomi', 'Xiaomi'), @('oppo', 'Oppo'), @('honor', 'Honor'), @('nubia', 'Nubia'))
  tablet = @(@('apple-ipad', 'Apple'), @('samsung', 'Samsung'), @('xiaomi', 'Xiaomi'), @('oppo', 'Oppo'), @('lenovo', 'Lenovo'), @('huawei', 'Huawei'), @('honor', 'Honor'))
}
$out = [ordered]@{ updated = (Get-Date -Format 'yyyy-MM-dd') }
foreach ($kind in 'phone', 'tablet') {
  $dir = if ($kind -eq 'phone') { 'dien-thoai' } else { 'may-tinh-bang' }
  $items = @()
  $jobs = @($srcs[$kind] | ForEach-Object { , @('fpt', "$dir/$($_[0])", $_[1]) })
  if ($kind -eq 'phone') { $jobs += , @('tgdd', 'dtdd-vivo', 'vivo') }
  foreach ($s in $jobs) {
    $got = @()
    try {
      if ($s[0] -eq 'fpt') { $rows = @(Read-Fpt $s[1] $s[2]) } else { $rows = @(Read-Tgdd $s[1] $s[2]) }
      if (-not $rows.Count) { throw 'không có sản phẩm' }
      $got = @(Group-Models $rows $kind)
    } catch {
      # Một hãng lỗi thì giữ giá lần trước của hãng đó
      Write-Warning "$kind $($s[2]): $($_.Exception.Message)"
      if ($old) { $got = @($old.$kind.items | Where-Object { $_.brand -eq $s[2] }) }
    }
    $items += $got; "$kind $($s[2]): $($got.Count) mẫu"
  }
  if ($items.Count -lt 8) { throw "Lấy được quá ít mẫu ($kind $($items.Count)) - trang có thể đã đổi cấu trúc" }
  $out[$kind] = [ordered]@{ items = @($items) }
}
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'dienthoai.json'), ($out | ConvertTo-Json -Depth 6 -Compress), (New-Object Text.UTF8Encoding($false)))
"Điện thoại: $($out.phone.items.Count), máy tính bảng: $($out.tablet.items.Count) -> dienthoai.json"
