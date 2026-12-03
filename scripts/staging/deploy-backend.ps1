# scripts/staging/deploy-backend.ps1 — 스테이징 PC에서 백엔드 jar를 교체하고, /api/health가 응답하지 않으면 이전 버전과 이전 설정으로 되돌린다(D-36)
# 스테이징 배포 잡(.github/workflows/deploy-backend.yml)의 러너가 실행한다. 사람은 런북대로만 실행한다. 로컬 개발용이 아니다(로컬은 scripts/local/).
# 사용 (Windows PowerShell 5.1 이상, 셋 중 하나):
#   .\scripts\staging\deploy-backend.ps1 -Root .\run\staging-backend -Jar .\eduhub-1a2b3c4d5e6f.jar   # 새 버전 배포
#   .\scripts\staging\deploy-backend.ps1 -Root .\run\staging-backend -Version 1a2b3c4d5e6f            # 보관된 버전으로 배포
#   .\scripts\staging\deploy-backend.ps1 -Root .\run\staging-backend -Rollback                        # 직전 버전으로 (한 단계만)
# 설정: 환경 변수 DB_URL, DB_USERNAME, DB_PASSWORD, EDUHUB_JWT_SECRET, EDUHUB_WEB_ROOT가 모두 있으면 <Root>\config\application.properties를
#   새로 쓴다. 하나도 없으면 기존 파일을 그대로 쓴다(사람이 런북대로 실행할 때). 일부만 있으면 반쪽 설정이 되므로 아무것도 바꾸지 않고 멈춘다.
# 폴더: <Root>\current.jar(실행 중), releases\eduhub-<버전>.jar(최근 -Keep개), state\deploy-state.json(current·previous),
#   state\deploy-history.log(배포 이력), config\application.properties(.prev). 절차는 docs/runbook.md
param(
    [Parameter(Mandatory = $true)][string]$Root,
    [string]$Jar,
    [string]$Version,
    [switch]$Rollback,
    [string]$HealthUrl = 'http://localhost:8080/api/health',
    [string]$TaskName = 'EduHubBackend',
    [int]$HealthTimeoutSec = 120,
    [int]$Keep = 5
)
$ErrorActionPreference = 'Stop'

$modes = @([bool]$Jar, [bool]$Version, [bool]$Rollback) | Where-Object { $_ }
if (@($modes).Count -ne 1) { throw '-Jar, -Version, -Rollback 중 정확히 하나를 준다' }
if ($Version -and $Version -notmatch '^[0-9a-f]{12}$') { throw "-Version은 커밋 SHA 앞 12자리여야 한다: $Version" }

$Root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Root)   # 상대 경로는 PowerShell 현재 위치 기준
if ($Jar) { $Jar = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Jar) }
$releases = Join-Path $Root 'releases'
$stateDir = Join-Path $Root 'state'
$configDir = Join-Path $Root 'config'
$current = Join-Path $Root 'current.jar'
$backup = Join-Path $Root 'current.jar.bak'
$stateFile = Join-Path $stateDir 'deploy-state.json'
$historyFile = Join-Path $stateDir 'deploy-history.log'   # 배포마다 한 줄씩 덧붙인다(롤백할 버전 찾기용)
$config = Join-Path $configDir 'application.properties'
$configPrev = "$config.prev"
$configKeys = 'DB_URL', 'DB_USERNAME', 'DB_PASSWORD', 'EDUHUB_JWT_SECRET', 'EDUHUB_WEB_ROOT'

function Log([string]$Message) { Write-Host "[deploy-backend] $Message" }
function ReleasePath([string]$V) { Join-Path $releases "eduhub-$V.jar" }

function Read-State {
    if (Test-Path $stateFile) {
        $s = Get-Content $stateFile -Raw | ConvertFrom-Json
        return @{ current = [string]$s.current; previous = [string]$s.previous }
    }
    return @{ current = ''; previous = '' }
}
function Write-State([hashtable]$S) {
    New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
    $tmp = "$stateFile.tmp"
    ([pscustomobject]@{ current = $S.current; previous = $S.previous } | ConvertTo-Json) | Set-Content -Path $tmp -Encoding ASCII
    Move-Item -Path $tmp -Destination $stateFile -Force
}

# 이력 한 줄(탭 구분): 시각  방식(deploy|version|rollback)  대상 버전  from=배포 전 버전  결과  by=실행 계정  메모
# 결과: success, failed-restored(이전 버전으로 자동 복구), failed-not-recovered(복구했지만 응답 없음),
#       failed-no-previous(첫 배포라 복구할 jar 없음), refused-port-in-use(다른 프로세스가 포트 사용), failed-stop(작업을 멈추지 못함)
# 교체를 시작하기 전에 멈춘 경우(입력 오류, 반쪽 설정, 없는 버전)는 아무것도 바꾸지 않았으므로 남기지 않는다
function Write-History([string]$Result, [string]$Note = '') {
    try {
        New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
        $mode = if ($Rollback) { 'rollback' } elseif ($Version) { 'version' } else { 'deploy' }
        $from = if ($fromVersion) { $fromVersion } else { '-' }
        $by = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $line = "$((Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz'))`t$mode`t$target`tfrom=$from`t$Result`tby=$by`t$Note"
        Add-Content -Path $historyFile -Value $line -Encoding UTF8
    } catch { Log "이력을 남기지 못했다: $($_.Exception.Message)" }
}

# .properties 값: \ 는 \\ 로, ASCII 밖 문자는 \uXXXX로 바꿔 인코딩 문제를 없앤다. 줄바꿈은 허용하지 않는다
function ConvertTo-PropertyValue([string]$Value) {
    if ($Value -match "[`r`n]") { throw '설정 값에 줄바꿈이 있다' }
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $Value.ToCharArray()) {
        if ($ch -eq '\') { [void]$sb.Append('\\') }
        elseif ([int]$ch -lt 0x20 -or [int]$ch -gt 0x7e) { [void]$sb.Append(('\u{0:x4}' -f [int]$ch)) }
        else { [void]$sb.Append($ch) }
    }
    $s = $sb.ToString()
    if ($s.StartsWith(' ')) { $s = '\' + $s }   # 앞 공백이 잘리지 않게
    return $s
}

# 비밀 값이 든 파일이므로 상속을 끊고 관리자·SYSTEM·스크립트 실행 계정·작업 실행 계정만 읽게 한다
function Protect-File([string]$Path) {
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $grants = @('*S-1-5-32-544:(F)', '*S-1-5-18:(F)', "*$($me):(F)")
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task -and $task.Principal.UserId) {
        $id = $task.Principal.UserId
        try { $sid = (New-Object Security.Principal.NTAccount $id).Translate([Security.Principal.SecurityIdentifier]).Value }
        catch { $sid = (New-Object Security.Principal.NTAccount 'NT AUTHORITY', $id).Translate([Security.Principal.SecurityIdentifier]).Value }
        # /grant:r은 같은 계정의 앞선 권한을 바꿔 버린다. 작업 계정이 스크립트 실행 계정과 같으면 (F)를 (R)로 덮지 않게 건너뛴다
        if ($sid -ne $me -and $sid -ne 'S-1-5-18') { $grants += "*$($sid):(R)" }
    }
    $icaclsArgs = @($Path, '/inheritance:r') + ($grants | ForEach-Object { '/grant:r'; $_ })
    & icacls.exe @icaclsArgs | Out-Null
    if ($LASTEXITCODE) { throw "파일 권한 설정 실패: $Path" }
}

# 설정 값이 모두 넘어왔으면 true, 하나도 없으면 false, 일부만 있으면 멈춘다
function Test-ConfigProvided {
    $given = @($configKeys | Where-Object { [Environment]::GetEnvironmentVariable($_) })
    if ($given.Count -eq 0) { return $false }
    if ($given.Count -ne $configKeys.Count) {
        $missing = $configKeys | Where-Object { $given -notcontains $_ }
        throw "설정 값 일부만 넘어왔다(빠진 것: $($missing -join ', ')). 모두 주거나 모두 빼야 한다"
    }
    return $true
}

# 설정 파일을 새로 쓴다. 쓰기 전 파일은 .prev로 남긴다
function Write-Config {
    New-Item -ItemType Directory -Force -Path $configDir | Out-Null
    if (Test-Path $config) { Copy-Item $config $configPrev -Force; Protect-File $configPrev }
    elseif (Test-Path $configPrev) { Remove-Item $configPrev -Force }
    $lines = @('# scripts/staging/deploy-backend.ps1가 쓴다. 직접 고치면 다음 배포 때 덮어쓴다')
    foreach ($k in $configKeys) { $lines += "$k=$(ConvertTo-PropertyValue ([Environment]::GetEnvironmentVariable($k)))" }
    $tmp = "$config.tmp"
    Set-Content -Path $tmp -Value $lines -Encoding ASCII
    Protect-File $tmp
    Move-Item -Path $tmp -Destination $config -Force
    Log "설정 파일을 새로 썼다: $config"
}

function Restore-Config {
    if (Test-Path $configPrev) { Copy-Item $configPrev $config -Force; Protect-File $config; Log '이전 설정으로 되돌렸다' }
    elseif (Test-Path $config) { Remove-Item $config -Force; Log '이전 설정이 없어 새 설정 파일을 지웠다' }
}

function Get-Task {
    $t = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $t) { throw "작업 스케줄러 작업 $TaskName 이 없다 (scripts\staging\register-backend-task.ps1로 먼저 등록)" }
    return $t
}

function Stop-App {
    $t = Get-Task
    if ($t.State -eq 'Running') { Stop-ScheduledTask -TaskName $TaskName }
    # 작업이 멈추고 java가 current.jar 잠금을 풀 때까지 기다린다
    $deadline = (Get-Date).AddSeconds(60)
    while ($true) {
        $running = (Get-ScheduledTask -TaskName $TaskName).State -eq 'Running'
        $locked = $false
        if (Test-Path $current) {
            try { $fs = [IO.File]::Open($current, 'Open', 'ReadWrite', 'None'); $fs.Close() } catch { $locked = $true }
        }
        if (-not $running -and -not $locked) { break }
        if ((Get-Date) -gt $deadline) { throw "60초 안에 $TaskName 이 멈추지 않았다 (current.jar 잠금: $locked)" }
        Start-Sleep -Milliseconds 500
    }
    Log "$TaskName 을 멈췄다"
}

function Start-App { Start-ScheduledTask -TaskName $TaskName; Log "$TaskName 을 시작했다" }

# 앱을 멈춘 뒤에도 health 포트를 누가 쓰고 있으면 다른 프로그램이다. 그대로 시작하면 앱은 포트를 못 잡고 끝나는데,
# 그 프로그램이 /api/health에 200을 주면 배포가 성공한 것처럼 보이므로 여기서 멈춘다(health 주소가 이 PC일 때만 검사)
function Get-PortOwners {
    $u = [Uri]$HealthUrl
    if (@('localhost', '127.0.0.1', '[::1]', '::1') -notcontains $u.Host) { return @() }
    $ids = @(Get-NetTCPConnection -LocalPort $u.Port -State Listen -ErrorAction SilentlyContinue | ForEach-Object { $_.OwningProcess } | Sort-Object -Unique)
    return @($ids | ForEach-Object {
        $p = Get-Process -Id $_ -ErrorAction SilentlyContinue
        "PID $_ ($(if ($p) { $p.ProcessName } else { '알 수 없음' }))"
    })
}

# /api/health가 200을 줄 때까지 기다린다. 프로세스가 먼저 끝나면 바로 실패로 본다
function Wait-Healthy {
    $deadline = (Get-Date).AddSeconds($HealthTimeoutSec)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 2
        try {
            $r = Invoke-WebRequest -UseBasicParsing -Uri $HealthUrl -TimeoutSec 5
            if ($r.StatusCode -eq 200) { Log "health 응답 확인: $HealthUrl"; return $true }
        } catch { }
        if (@('Running', 'Queued') -notcontains [string](Get-ScheduledTask -TaskName $TaskName).State) { Log "$TaskName 이 응답 전에 끝났다"; return $false }
    }
    Log "$HealthTimeoutSec 초 안에 health 응답이 없다: $HealthUrl"
    return $false
}

# 보관 jar는 최근 -Keep개만 남긴다. 실행 중(current)과 롤백용(previous)은 지우지 않는다
function Remove-OldReleases([hashtable]$S) {
    $all = @(Get-ChildItem -Path $releases -Filter 'eduhub-*.jar' | Sort-Object LastWriteTime -Descending)
    $protect = @($S.current, $S.previous) | Where-Object { $_ } | ForEach-Object { "eduhub-$_.jar" }
    $all | Select-Object -Skip $Keep | Where-Object { $protect -notcontains $_.Name } | ForEach-Object {
        Remove-Item $_.FullName -Force; Log "오래된 버전 삭제: $($_.Name)"
    }
}

# --- 배포할 버전 정하기 (여기까지는 실행 중인 앱을 건드리지 않는다) ---
$configGiven = $false
if (-not $Rollback) { $configGiven = Test-ConfigProvided }   # 반쪽 설정이면 아무것도 바꾸기 전에 멈춘다
$null = Get-Task
New-Item -ItemType Directory -Force -Path $releases | Out-Null
$state = Read-State
$fromVersion = $state.current
$addedRelease = $false
if ($Jar) {
    if (-not (Test-Path $Jar)) { throw "jar가 없다: $Jar" }
    $name = Split-Path $Jar -Leaf
    if ($name -notmatch '^eduhub-([0-9a-f]{12})\.jar$') { throw "jar 이름은 eduhub-<커밋 SHA 앞 12자리>.jar여야 한다: $name" }
    $target = $Matches[1]
    $addedRelease = -not (Test-Path (ReleasePath $target))
    Copy-Item $Jar (ReleasePath $target) -Force
} elseif ($Version) {
    $target = $Version
    if (-not (Test-Path (ReleasePath $target))) { throw "보관된 버전이 없다: $(ReleasePath $target)" }
} else {
    if (-not $state.previous) { throw '되돌릴 직전 버전이 없다 (롤백은 한 단계만 된다)' }
    $target = $state.previous
    if (-not (Test-Path (ReleasePath $target))) { throw "직전 버전 jar가 없다: $(ReleasePath $target)" }
}
(Get-Item (ReleasePath $target)).LastWriteTime = Get-Date   # 최근에 쓴 버전으로 표시(보관 정리 기준)
Log "배포 대상: $target (현재: $(if ($state.current) { $state.current } else { '없음' }))"

$configChanged = $false
if ($configGiven) {
    try { Write-Config; $configChanged = $true }
    catch {   # 설정을 쓰지 못했으면 이번에 보관에 넣은 jar도 빼고 멈춘다(앱은 아직 건드리지 않았다)
        if ($addedRelease) { Remove-Item (ReleasePath $target) -Force -ErrorAction SilentlyContinue }
        throw
    }
}
elseif (-not $Rollback) { Log '설정 값이 넘어오지 않아 기존 설정 파일을 그대로 쓴다' }

# --- 교체 ---
$owners = @()
try {
    Stop-App
    $owners = @(Get-PortOwners)
    if ($owners.Count -gt 0) {
        throw "포트 $(([Uri]$HealthUrl).Port)를 다른 프로세스가 쓰고 있다: $($owners -join ', '). 그 프로세스를 멈추거나 스테이징 포트를 바꾼 뒤 다시 배포한다"
    }
} catch {
    if ($owners.Count -gt 0) { Write-History 'refused-port-in-use' ($owners -join ', ') } else { Write-History 'failed-stop' }
    if ($configChanged) { Restore-Config }
    if ($addedRelease) { Remove-Item (ReleasePath $target) -Force -ErrorAction SilentlyContinue }
    # 멈춘 이전 버전을 다시 시작해 둔다. 포트가 막혀 있으면 뜨지 못하므로, 포트를 비운 뒤 다시 배포한다
    try { Start-App } catch { Log "이전 버전을 다시 시작하지 못했다: $($_.Exception.Message)" }
    throw
}
if (Test-Path $current) { Copy-Item $current $backup -Force } elseif (Test-Path $backup) { Remove-Item $backup -Force }
Copy-Item (ReleasePath $target) $current -Force
Start-App

if (Wait-Healthy) {
    if ($Rollback) { $state = @{ current = $target; previous = '' } }
    elseif ($target -ne $state.current) { $state = @{ current = $target; previous = $state.current } }
    Write-State $state
    if (Test-Path $backup) { Remove-Item $backup -Force }
    Remove-OldReleases $state
    Write-History 'success'
    Log "완료: $target 실행 중 (직전 버전: $(if ($state.previous) { $state.previous } else { '없음' }))"
    exit 0
}

# --- 자동 복구: 이전 jar와 이전 설정으로 되돌린다 ---
Log '새 버전이 응답하지 않아 이전 버전으로 복구한다'
Stop-App
if ($configChanged) { Restore-Config }
if ($addedRelease) { Remove-Item (ReleasePath $target) -Force; Log "응답하지 않은 버전을 보관에서 뺐다: $target" }
if (Test-Path $backup) {
    Move-Item $backup $current -Force
    Start-App
    if (Wait-Healthy) {
        Write-History 'failed-restored'
        Write-Error "배포 실패: $target 이 응답하지 않아 이전 버전($(if ($state.current) { $state.current } else { '기록 없음' }))으로 복구했다" -ErrorAction Continue
    } else {
        Write-History 'failed-not-recovered'
        Write-Error '배포 실패, 이전 버전으로 복구했지만 health 응답도 없다. 사람이 확인해야 한다' -ErrorAction Continue
    }
} else {
    Write-History 'failed-no-previous'
    Write-Error "배포 실패: $target 이 응답하지 않았고 되돌릴 이전 jar가 없다(첫 배포)" -ErrorAction Continue
}
exit 1
