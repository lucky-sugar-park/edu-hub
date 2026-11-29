# scripts/test/verify-backend-release.ps1 — 스테이징 배포 스크립트(scripts/staging/의 deploy-backend.ps1, register-backend-task.ps1)를 이 PC에서 실제로 실행해 본다(D-36)
# 사용 (일반 PowerShell, 관리자 불필요): .\scripts\test\verify-backend-release.ps1 [-Port 18089] [-JdkHome <JDK 폴더>]
# 하는 일: 임시 폴더에 Root를 만들고, /api/health만 응답하는 작은 테스트용 jar를 버전별로 빌드하고,
#   현재 사용자로 테스트 작업(EduHubBackend-Test, 로그온 중에만 실행)을 등록해 배포·롤백·자동 복구·보관 정리를 차례로 확인한다.
#   끝나면(실패해도) 테스트 작업과 임시 폴더를 지우고 결과 표를 출력한다. 실제 EduHubBackend 작업과 DB는 건드리지 않는다.
param(
    [int]$Port = 18089,
    [string]$TaskName = 'EduHubBackend-Test',
    [string]$JdkHome
)
$ErrorActionPreference = 'Stop'
$stagingDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'staging'
$deployScript = Join-Path $stagingDir 'deploy-backend.ps1'
$registerScript = Join-Path $stagingDir 'register-backend-task.ps1'
$healthUrl = "http://127.0.0.1:$Port/api/health"
$resultFile = Join-Path $env:TEMP 'eduhub-backend-release-test.md'

# --- 사전 확인 ---
if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) { throw "테스트 작업 $TaskName 이 이미 있다. 지난 실행이 남긴 것이면 Unregister-ScheduledTask -TaskName $TaskName 후 다시 실행" }
try { $l = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $Port); $l.Start(); $l.Stop() } catch { throw "포트 $Port 를 이미 쓰고 있다. -Port로 다른 포트를 준다" }
if (-not $JdkHome) {
    $javac = Get-Command javac.exe -ErrorAction SilentlyContinue
    if (-not $javac) { throw 'javac.exe를 PATH에서 찾지 못했다. -JdkHome으로 JDK 폴더를 준다' }
    $JdkHome = Split-Path (Split-Path $javac.Source -Parent) -Parent
}
$javacExe = Join-Path $JdkHome 'bin\javac.exe'; $jarExe = Join-Path $JdkHome 'bin\jar.exe'; $javaExe = Join-Path $JdkHome 'bin\java.exe'

$work = Join-Path $env:TEMP "eduhub-release-test-$(Get-Random)"
$root = Join-Path $work 'root'
$build = Join-Path $work 'build'
$jars = Join-Path $work 'jars'
New-Item -ItemType Directory -Force -Path $root, $build, $jars | Out-Null

# --- 테스트용 jar: 버전과 모드(ok/broken)를 jar 안에 담는다. broken은 바로 종료해 health가 응답하지 않는다 ---
$stubSource = @'
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Properties;

public class HealthStub {
  public static void main(String[] args) throws Exception {
    Properties meta = new Properties();
    try (InputStream in = HealthStub.class.getResourceAsStream("/stub.properties")) { meta.load(in); }
    if ("broken".equals(meta.getProperty("mode"))) { System.exit(1); }
    Properties cfg = new Properties();
    Path file = Paths.get("config", "application.properties");   // 작업 폴더(<Root>) 기준, Spring Boot와 같은 위치
    if (Files.exists(file)) { try (InputStream in = Files.newInputStream(file)) { cfg.load(in); } }
    String body = "{\"status\":\"UP\",\"version\":\"" + meta.getProperty("version")
        + "\",\"dbUrl\":\"" + json(cfg.getProperty("DB_URL", "")) + "\",\"webRoot\":\"" + json(cfg.getProperty("EDUHUB_WEB_ROOT", "")) + "\"}";
    HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", Integer.parseInt(meta.getProperty("port"))), 0);
    server.createContext("/api/health", ex -> send(ex, body));
    server.createContext("/api/v1/courses", ex -> send(ex, "[]"));
    server.start();
  }

  static String json(String s) {
    StringBuilder b = new StringBuilder();
    for (char c : s.toCharArray()) {
      if (c == '\\' || c == '"') { b.append('\\').append(c); }
      else if (c > 0x7e) { b.append(String.format("\\u%04x", (int) c)); }
      else { b.append(c); }
    }
    return b.toString();
  }

  static void send(HttpExchange ex, String body) throws java.io.IOException {
    byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
    ex.getResponseHeaders().add("Content-Type", "application/json; charset=utf-8");
    ex.sendResponseHeaders(200, bytes.length);
    try (OutputStream out = ex.getResponseBody()) { out.write(bytes); }
  }
}
'@
$srcDir = Join-Path $build 'src'; $classes = Join-Path $build 'classes'
New-Item -ItemType Directory -Force -Path $srcDir, $classes | Out-Null
[IO.File]::WriteAllText((Join-Path $srcDir 'HealthStub.java'), $stubSource)
& $javacExe --release 17 -encoding UTF-8 -d $classes (Join-Path $srcDir 'HealthStub.java')
if ($LASTEXITCODE) { throw '테스트용 jar 컴파일 실패' }

function New-StubJar([string]$Version, [string]$Mode = 'ok') {
    $res = Join-Path $build "res-$Version"
    New-Item -ItemType Directory -Force -Path $res | Out-Null
    [IO.File]::WriteAllText((Join-Path $res 'stub.properties'), "version=$Version`nmode=$Mode`nport=$Port`n")
    $out = Join-Path $jars "eduhub-$Version.jar"
    & $jarExe --create --file $out --main-class HealthStub -C $classes . -C $res .
    if ($LASTEXITCODE) { throw "jar 생성 실패: $Version" }
    return $out
}

$v = @{}
foreach ($n in 1, 2, 3, 5, 6, 7, 8, 9) { $v[$n] = 'a0000000000' + $n }
$broken = 'b00000000004'
$jar = @{}
foreach ($n in $v.Keys) { $jar[$n] = New-StubJar $v[$n] }
$brokenJar = New-StubJar $broken 'broken'

# 설정 값: 시험할 때마다 만든다(저장소에 비밀번호처럼 보이는 문자열을 두지 않는다, D-35). 경로는 \ 와 한글 이스케이프를 확인한다
function New-Config([int]$N) {
    $key = New-Object byte[] 32; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($key)
    return @{
        DB_URL = "jdbc:test://cfg$N"; DB_USERNAME = 'tester'; DB_PASSWORD = [guid]::NewGuid().ToString()
        EDUHUB_JWT_SECRET = [Convert]::ToBase64String($key); EDUHUB_WEB_ROOT = "C:\교육\web$N"
    }
}
$configKeys = 'DB_URL', 'DB_USERNAME', 'DB_PASSWORD', 'EDUHUB_JWT_SECRET', 'EDUHUB_WEB_ROOT'

# deploy-backend.ps1를 배포 잡과 같은 방식(env로 설정 전달)으로 부른다
function Invoke-Deploy([hashtable]$Params, [hashtable]$Config) {
    foreach ($k in $configKeys) { [Environment]::SetEnvironmentVariable($k, $null) }
    if ($Config) { foreach ($k in $Config.Keys) { [Environment]::SetEnvironmentVariable($k, $Config[$k]) } }
    $global:LASTEXITCODE = 0
    $err = $null
    try { & $deployScript -Root $root -TaskName $TaskName -HealthUrl $healthUrl -HealthTimeoutSec 30 @Params *>&1 | ForEach-Object { Write-Host "    $_" } }
    catch { $err = $_.Exception.Message; Write-Host "    (오류) $err" }
    $code = $global:LASTEXITCODE
    foreach ($k in $configKeys) { [Environment]::SetEnvironmentVariable($k, $null) }
    return @{ ok = (-not $err -and $code -eq 0); error = $err; code = $code }
}
function Get-Running {
    try { return (Invoke-WebRequest -UseBasicParsing -Uri $healthUrl -TimeoutSec 5).Content | ConvertFrom-Json } catch { return $null }
}
function Get-State {
    $f = Join-Path $root 'state\deploy-state.json'
    if (-not (Test-Path $f)) { return 'current=, previous=' }
    $s = Get-Content $f -Raw | ConvertFrom-Json
    return "current=$($s.current), previous=$($s.previous)"
}
function Get-Releases { @(Get-ChildItem (Join-Path $root 'releases') -Filter '*.jar' | ForEach-Object { $_.BaseName -replace '^eduhub-', '' } | Sort-Object) -join ',' }
function Describe($r) { if ($r) { "실행 $($r.version), $($r.dbUrl), $($r.webRoot)" } else { 'health 응답 없음' } }

$results = New-Object System.Collections.Generic.List[object]
function Check([string]$Name, [string]$Expected, [string]$Actual, [bool]$Pass) {
    $results.Add([pscustomobject]@{ No = $results.Count + 1; Scenario = $Name; Expected = $Expected; Actual = $Actual; Result = $(if ($Pass) { 'PASS' } else { 'FAIL' }) })
    Write-Host ("[{0}] {1}" -f $(if ($Pass) { 'PASS' } else { 'FAIL' }), $Name) -ForegroundColor $(if ($Pass) { 'Green' } else { 'Red' })
}

try {
    Write-Host "== 테스트 작업 등록 ($TaskName, Root=$root)"
    & $registerScript -Root $root -TaskName $TaskName -UserId $env:USERNAME -RunnerAccount '' -Java $javaExe   # 시험은 현재 사용자가 배포하므로 러너 권한은 주지 않는다

    Write-Host '== 1. 첫 배포 v1 (설정 cfg1)'
    $r = Invoke-Deploy @{ Jar = $jar[1] } (New-Config 1); $run = Get-Running; $st = Get-State
    $acl = (Get-Acl (Join-Path $root 'config\application.properties')).AreAccessRulesProtected
    Check '첫 배포 v1 + 설정 쓰기' "성공, 실행 $($v[1]), cfg1, C:\교육\web1, current=$($v[1]) previous=없음, 설정 파일 상속 끊김" "$(if ($r.ok) {'성공'} else {"실패: $($r.error)"}), $(Describe $run), $st, 상속 끊김=$acl" `
        ($r.ok -and $run.version -eq $v[1] -and $run.dbUrl -eq 'jdbc:test://cfg1' -and $run.webRoot -eq 'C:\교육\web1' -and $st -eq "current=$($v[1]), previous=" -and $acl)

    Write-Host '== 2. 배포 v2 (설정 cfg2)'
    $r = Invoke-Deploy @{ Jar = $jar[2] } (New-Config 2); $run = Get-Running; $st = Get-State
    Check '배포 v2 + 설정 교체' "성공, 실행 $($v[2]), cfg2, current=$($v[2]) previous=$($v[1])" "$(if ($r.ok) {'성공'} else {"실패: $($r.error)"}), $(Describe $run), $st" `
        ($r.ok -and $run.version -eq $v[2] -and $run.dbUrl -eq 'jdbc:test://cfg2' -and $st -eq "current=$($v[2]), previous=$($v[1])")

    Write-Host '== 3. 롤백'
    $r = Invoke-Deploy @{ Rollback = $true } $null; $run = Get-Running; $st = Get-State
    Check '롤백 (jar만 되돌림)' "성공, 실행 $($v[1]), 설정은 cfg2 그대로, current=$($v[1]) previous=없음" "$(if ($r.ok) {'성공'} else {"실패: $($r.error)"}), $(Describe $run), $st" `
        ($r.ok -and $run.version -eq $v[1] -and $run.dbUrl -eq 'jdbc:test://cfg2' -and $st -eq "current=$($v[1]), previous=")

    Write-Host '== 4. 연속 롤백 (한 단계만 되므로 거부)'
    $r = Invoke-Deploy @{ Rollback = $true } $null; $run = Get-Running
    Check '연속 롤백 거부' "오류, 실행 $($v[1]) 그대로" "$(if ($r.ok) {'성공(잘못)'} else {"오류: $($r.error)"}), $(Describe $run)" `
        ((-not $r.ok) -and $run.version -eq $v[1])

    Write-Host '== 5. 배포 v3 (설정 값 없음 → 기존 설정 유지)'
    $r = Invoke-Deploy @{ Jar = $jar[3] } $null; $run = Get-Running; $st = Get-State
    Check '배포 v3, 설정 넘기지 않음' "성공, 실행 $($v[3]), cfg2 그대로, current=$($v[3]) previous=$($v[1])" "$(if ($r.ok) {'성공'} else {"실패: $($r.error)"}), $(Describe $run), $st" `
        ($r.ok -and $run.version -eq $v[3] -and $run.dbUrl -eq 'jdbc:test://cfg2' -and $st -eq "current=$($v[3]), previous=$($v[1])")

    Write-Host '== 6. 고장 난 버전 배포 (설정 cfg4) → 자동 복구'
    $r = Invoke-Deploy @{ Jar = $brokenJar } (New-Config 4); $run = Get-Running; $st = Get-State; $rel = Get-Releases
    Check '자동 복구 (이전 jar + 이전 설정)' "실패 코드 1, 실행 $($v[3]), cfg2로 복구, 상태 그대로, 보관에서 $broken 빠짐" "종료 코드 $($r.code)$(if ($r.error) {", 오류: $($r.error)"}), $(Describe $run), $st, 보관=$rel" `
        ((-not $r.ok) -and $r.code -eq 1 -and $run.version -eq $v[3] -and $run.dbUrl -eq 'jdbc:test://cfg2' -and $st -eq "current=$($v[3]), previous=$($v[1])" -and $rel -notmatch $broken)

    Write-Host '== 7. 설정 일부만 넘김 → 아무것도 바꾸지 않고 멈춤'
    $r = Invoke-Deploy @{ Jar = $jar[5] } @{ DB_URL = 'jdbc:test://partial' }; $run = Get-Running; $rel = Get-Releases
    Check '반쪽 설정 거부' "오류, 실행 $($v[3]) cfg2 그대로, 보관에 $($v[5]) 없음" "$(if ($r.ok) {'성공(잘못)'} else {"오류: $($r.error)"}), $(Describe $run), 보관=$rel" `
        ((-not $r.ok) -and $run.version -eq $v[3] -and $run.dbUrl -eq 'jdbc:test://cfg2' -and $rel -notmatch $v[5])

    Write-Host '== 8. 잘못된 jar 이름 → 거부'
    $badName = Join-Path $jars 'eduhub-latest.jar'; Copy-Item $jar[5] $badName
    $r = Invoke-Deploy @{ Jar = $badName } $null; $run = Get-Running
    Check '잘못된 jar 이름 거부' "오류, 실행 $($v[3]) 그대로" "$(if ($r.ok) {'성공(잘못)'} else {"오류: $($r.error)"}), $(Describe $run)" `
        ((-not $r.ok) -and $run.version -eq $v[3])

    Write-Host '== 9. 보관된 특정 버전(-Version v2)으로 배포'
    $r = Invoke-Deploy @{ Version = $v[2] } $null; $run = Get-Running; $st = Get-State
    Check '-Version v2' "성공, 실행 $($v[2]), current=$($v[2]) previous=$($v[3])" "$(if ($r.ok) {'성공'} else {"실패: $($r.error)"}), $(Describe $run), $st" `
        ($r.ok -and $run.version -eq $v[2] -and $st -eq "current=$($v[2]), previous=$($v[3])")

    Write-Host '== 10. 보관 정리 (v5~v8 배포 → 최근 5개만)'
    $allOk = $true
    foreach ($n in 5, 6, 7, 8) { Start-Sleep -Milliseconds 1100; $r = Invoke-Deploy @{ Jar = $jar[$n] } $null; $allOk = $allOk -and $r.ok }
    $run = Get-Running; $st = Get-State; $rel = Get-Releases
    $expectRel = (@($v[2], $v[5], $v[6], $v[7], $v[8]) | Sort-Object) -join ','
    Check '보관 정리 (최근 5개)' "4번 모두 성공, 실행 $($v[8]), current=$($v[8]) previous=$($v[7]), 보관=$expectRel" "$(if ($allOk) {'모두 성공'} else {'실패 있음'}), $(Describe $run), $st, 보관=$rel" `
        ($allOk -and $run.version -eq $v[8] -and $st -eq "current=$($v[8]), previous=$($v[7])" -and $rel -eq $expectRel)

    Write-Host '== 11. 다른 프로세스가 포트를 쓰는 중 → 배포 거부 (다른 앱의 health 응답에 속지 않게)'
    Stop-ScheduledTask -TaskName $TaskName
    $deadline = (Get-Date).AddSeconds(20)
    while ((Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 300 }
    $squatter = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $Port); $squatter.Start()   # 이 PowerShell이 포트를 차지한다
    try {
        $relBefore = Get-Releases
        $r = Invoke-Deploy @{ Jar = $jar[9] } $null; $st = Get-State; $rel = Get-Releases
    } finally { $squatter.Stop() }
    Start-ScheduledTask -TaskName $TaskName   # 포트를 비운 뒤 이전 버전을 다시 띄운다
    $run = $null; $deadline = (Get-Date).AddSeconds(20)
    while (-not $run -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 1; $run = Get-Running }
    Check '포트 충돌 거부' "오류(포트 $Port 사용 중), 상태 current=$($v[8]) previous=$($v[7]) 그대로, 보관에 $($v[9]) 없음, 포트를 비우면 $($v[8]) 다시 실행" "$(if ($r.ok) {'성공(잘못)'} else {"오류: $($r.error)"}), $st, 보관=$rel, 그 뒤 $(Describe $run)" `
        ((-not $r.ok) -and $r.error -match "포트 $Port" -and $st -eq "current=$($v[8]), previous=$($v[7])" -and $rel -eq $relBefore -and $run.version -eq $v[8])

    Write-Host '== 12. 배포 이력(state\deploy-history.log): 교체를 시도한 배포마다 한 줄'
    $historyFile = Join-Path $root 'state\deploy-history.log'
    $lines = @(if (Test-Path $historyFile) { Get-Content $historyFile })
    $got = ($lines | ForEach-Object { $f = $_ -split "`t"; "$($f[1]):$($f[2]):$($f[4])" }) -join ' '
    $expect = (@(
            "deploy:$($v[1]):success", "deploy:$($v[2]):success", "rollback:$($v[1]):success", "deploy:$($v[3]):success",
            "deploy:$($broken):failed-restored", "version:$($v[2]):success",
            "deploy:$($v[5]):success", "deploy:$($v[6]):success", "deploy:$($v[7]):success", "deploy:$($v[8]):success",
            "deploy:$($v[9]):refused-port-in-use") -join ' ')
    $fromOk = $lines.Count -ge 2 -and ($lines[1] -split "`t")[3] -eq "from=$($v[1])"
    Check '배포 이력 기록' "11줄(방식:버전:결과) $expect, 2번째 줄 from=$($v[1])" "$($lines.Count)줄 $got, 2번째 줄 $(if ($lines.Count -ge 2) { ($lines[1] -split "`t")[3] })" `
        ($got -eq $expect -and $fromOk)
} finally {
    Write-Host '== 정리: 테스트 작업과 임시 폴더 삭제'
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
        Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    }
    Start-Sleep -Seconds 1
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
    foreach ($k in $configKeys) { [Environment]::SetEnvironmentVariable($k, $null) }
}

$lines = @('| # | 시나리오 | 기대 | 실제 | 결과 |', '|---|---|---|---|---|')
foreach ($x in $results) { $lines += "| $($x.No) | $($x.Scenario) | $($x.Expected) | $($x.Actual) | $($x.Result) |" }
[IO.File]::WriteAllLines($resultFile, $lines, (New-Object Text.UTF8Encoding $false))
Write-Host ''
$lines | ForEach-Object { Write-Host $_ }
$failed = @($results | Where-Object { $_.Result -eq 'FAIL' }).Count
Write-Host ''
Write-Host "결과: $($results.Count - $failed) / $($results.Count) 통과. 표 파일: $resultFile"
if ($failed) { exit 1 }
