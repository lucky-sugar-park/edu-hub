# scripts/staging/register-backend-task.ps1 — 스테이징 PC에 백엔드 실행 작업(작업 스케줄러)을 등록한다. 사람이 한 번 실행한다(D-36)
# 사용 (관리자 PowerShell, 저장소 루트에서):
#   .\scripts\staging\register-backend-task.ps1 -Root .\run\staging-backend -WebRoot .\run\staging-web [-UserId 'NT AUTHORITY\LOCAL SERVICE'] [-Java <java.exe>]
# 작업: java -jar <Root>\current.jar --spring.profiles.active=staging, 작업 폴더 <Root>(그래서 <Root>\config\application.properties를 읽는다)
# 실행 계정(-UserId):
#   서비스 계정(LOCAL SERVICE 기본, NETWORK SERVICE, SYSTEM) → 비밀번호 없이 PC 시작 때 실행
#   현재 사용자(-UserId $env:USERNAME)                         → 로그온해 있을 때만 실행(시험용, 관리자 권한 불필요)
#   그 밖의 계정                                               → 비밀번호를 물어 로그온 여부와 상관없이 실행
# 배포 러너 계정(-RunnerAccount, 기본: 러너 서비스 계정 NETWORK SERVICE)에게 이 작업을 보고·시작·중지할 권한과
#   <Root> 수정 권한을 준다. 빈 값('')이면 주지 않는다. 확인은 runner-check.yml로 한다.
# -WebRoot(화면 파일 폴더, EDUHUB_WEB_ROOT와 같은 곳)를 주면 작업 계정에게 그 폴더 읽기 권한을 준다.
# <Root>는 러너 폴더(-RunnerDir, 기본: 저장소의 run\action-runner) 밖에 둔다. 러너가 작업 폴더를 지울 수 있다.
# 이미 같은 이름의 작업이 있으면 바꾸지 않고 멈춘다.
param(
    [Parameter(Mandatory = $true)][string]$Root,
    [string]$WebRoot,
    [string]$TaskName = 'EduHubBackend',
    [string]$UserId = 'NT AUTHORITY\LOCAL SERVICE',
    [string]$RunnerAccount = 'NT AUTHORITY\NETWORK SERVICE',
    [string]$RunnerDir,
    [string]$Java
)
$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1은 [Parameter()]가 있는 스크립트의 param 기본값 계산 때 $PSScriptRoot가 비어 있으므로 본문에서 정한다
if (-not $RunnerDir) { $RunnerDir = Join-Path $PSScriptRoot '..\..\run\action-runner' }

function Get-Sid([string]$Account) {
    try { return (New-Object Security.Principal.NTAccount $Account).Translate([Security.Principal.SecurityIdentifier]).Value }
    catch { return (New-Object Security.Principal.NTAccount 'NT AUTHORITY', $Account).Translate([Security.Principal.SecurityIdentifier]).Value }
}

if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    throw "작업 $TaskName 이 이미 있다. 바꾸려면 먼저 Unregister-ScheduledTask -TaskName $TaskName 으로 지운다"
}
if (-not $Java) {
    $cmd = Get-Command java.exe -ErrorAction SilentlyContinue
    if (-not $cmd) { throw 'java.exe를 PATH에서 찾지 못했다. JDK 21 이상을 설치하거나 -Java로 경로를 준다' }
    $Java = $cmd.Source
}
if (-not (Test-Path $Java)) { throw "java.exe가 없다: $Java" }

function Resolve-Full([string]$Path) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path) }   # 상대 경로는 PowerShell 현재 위치 기준
$Root = Resolve-Full $Root
foreach ($d in $Root, (Join-Path $Root 'releases'), (Join-Path $Root 'state'), (Join-Path $Root 'config')) {
    New-Item -ItemType Directory -Force -Path $d | Out-Null
}

$serviceAccounts = @{
    'NT AUTHORITY\LOCAL SERVICE' = 'LOCAL SERVICE'; 'LOCAL SERVICE' = 'LOCAL SERVICE'
    'NT AUTHORITY\NETWORK SERVICE' = 'NETWORK SERVICE'; 'NETWORK SERVICE' = 'NETWORK SERVICE'
    'NT AUTHORITY\SYSTEM' = 'SYSTEM'; 'SYSTEM' = 'SYSTEM'
}
$isCurrentUser = ($UserId -eq $env:USERNAME) -or ($UserId -eq "$env:USERDOMAIN\$env:USERNAME")

$runnerFull = [IO.Path]::GetFullPath((Resolve-Full $RunnerDir)).TrimEnd('\') + '\'
if ($RunnerAccount -and ($Root.TrimEnd('\') + '\').StartsWith($runnerFull, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Root를 러너 폴더($runnerFull) 밖에 둔다 (지금: $Root)"
}

# 작업 계정은 <Root>를 읽고 실행하고, 러너 계정은 jar·상태·설정을 바꾼다(설정 파일은 deploy-backend.ps1가 따로 좁힌다)
if (-not $isCurrentUser) {
    & icacls.exe $Root /grant "*$(Get-Sid $UserId):(OI)(CI)RX" | Out-Null
    if ($LASTEXITCODE) { throw "$Root 에 $UserId 읽기 권한을 주지 못했다" }
}
if ($RunnerAccount) {
    & icacls.exe $Root /grant "*$(Get-Sid $RunnerAccount):(OI)(CI)M" | Out-Null
    if ($LASTEXITCODE) { throw "$Root 에 $RunnerAccount 수정 권한을 주지 못했다" }
}
if ($WebRoot -and -not $isCurrentUser) {
    $WebRoot = Resolve-Full $WebRoot
    New-Item -ItemType Directory -Force -Path $WebRoot | Out-Null
    & icacls.exe $WebRoot /grant "*$(Get-Sid $UserId):(OI)(CI)RX" | Out-Null
    if ($LASTEXITCODE) { throw "$WebRoot 에 $UserId 읽기 권한을 주지 못했다" }
}

$action = New-ScheduledTaskAction -Execute $Java `
    -Argument "-jar `"$(Join-Path $Root 'current.jar')`" --spring.profiles.active=staging" `
    -WorkingDirectory $Root
# 기본 실행 시간 제한(72시간)을 없애고, 비정상 종료하면 1분 뒤 세 번까지 다시 시작한다
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew `
    -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
$description = 'EduHub 백엔드(staging). scripts\staging\deploy-backend.ps1가 멈추고 current.jar를 바꾼 뒤 다시 시작한다'

if ($serviceAccounts.ContainsKey($UserId)) {
    $principal = New-ScheduledTaskPrincipal -UserId $serviceAccounts[$UserId] -LogonType ServiceAccount
    $trigger = New-ScheduledTaskTrigger -AtStartup
    Register-ScheduledTask -TaskName $TaskName -Action $action -Settings $settings -Principal $principal -Trigger $trigger -Description $description | Out-Null
} elseif ($isCurrentUser) {
    $principal = New-ScheduledTaskPrincipal -UserId $UserId -LogonType Interactive
    Register-ScheduledTask -TaskName $TaskName -Action $action -Settings $settings -Principal $principal -Description $description | Out-Null
} else {
    $cred = Get-Credential -UserName $UserId -Message "$TaskName 을 실행할 계정의 비밀번호"
    $trigger = New-ScheduledTaskTrigger -AtStartup
    Register-ScheduledTask -TaskName $TaskName -Action $action -Settings $settings -Trigger $trigger -Description $description `
        -User $UserId -Password $cred.GetNetworkCredential().Password -RunLevel Limited | Out-Null
}
# 러너 계정이 작업을 보고(GR) 시작·중지(GX)할 수 있게 작업 보안 설명자에 항목을 더한다. 수정 권한(GW)은 주지 않는다
if ($RunnerAccount) {
    $svc = New-Object -ComObject Schedule.Service
    $svc.Connect()
    $t = $svc.GetFolder('\').GetTask($TaskName)
    $sddl = $t.GetSecurityDescriptor(4)   # DACL만 ("D:..."): 뒤에 붙인 항목이 SACL로 들어가지 않게
    $t.SetSecurityDescriptor($sddl + "(A;;GRGX;;;$(Get-Sid $RunnerAccount))", 0)
    Write-Host "러너 계정 $RunnerAccount 에 작업 시작·중지 권한과 $Root 수정 권한을 줬다"
}
Write-Host "등록 완료: $TaskName ($UserId) -> $Java -jar $Root\current.jar --spring.profiles.active=staging"
Write-Host '처음에는 current.jar가 없으므로 scripts\staging\deploy-backend.ps1로 첫 배포를 하면 시작된다'
