<#
.SYNOPSIS
    Hibatűrési teszt: egy állapotmentes task konténerének leállítása (kill),
    majd annak igazolása, hogy a Swarm új taskkal pótolja.
.EXAMPLE
    .\scripts\test-failover.ps1
.EXAMPLE
    .\scripts\test-failover.ps1 -Service web
#>
param(
    [string]$StackName = "projekt",
    [string]$Service = "api",
    [int]$TimeoutSec = 90
)
$ErrorActionPreference = "Stop"
$svc = "${StackName}_$Service"
$label = "label=com.docker.swarm.service.name=$svc"

$desired = [int]"$(docker service inspect $svc --format '{{.Spec.Mode.Replicated.Replicas}}')".Trim()
$before = @(docker ps --filter $label --format '{{.ID}}  {{.Names}}  {{.Status}}')
if ($before.Count -eq 0) { throw "Nem fut konténer a(z) $svc service-hez." }

Write-Host "==> Futó konténerek ($svc, kívánt replika: $desired)" -ForegroundColor Cyan
$before | ForEach-Object { Write-Host "   $_" }

$victim = ($before[0] -split '\s+')[0]
Write-Host "`n==> docker kill $victim   (összeomlás szimulálása)" -ForegroundColor Yellow
docker kill $victim | Out-Null
$start = Get-Date

Write-Host "==> Várakozás, hogy a Swarm pótolja a taskot..." -ForegroundColor Cyan
do {
    Start-Sleep -Seconds 2
    $healthy = @(docker ps --filter $label --filter "health=healthy" --format '{{.ID}}')
    $replaced = ($healthy -notcontains $victim) -and ($healthy.Count -ge $desired)
} while (-not $replaced -and ((Get-Date) - $start).TotalSeconds -lt $TimeoutSec)

$elapsed = [math]::Round(((Get-Date) - $start).TotalSeconds)
Write-Host "`n==> docker service ps $svc  (a leállított task Failed/Shutdown, helyette új Running)" -ForegroundColor Cyan
docker service ps $svc
Write-Host ""
docker ps --filter $label --format 'table {{.ID}}\t{{.Names}}\t{{.Status}}'

if ($replaced) {
    Write-Host "`nSIKERES: a Swarm kb. $elapsed s alatt helyreállította a $desired/$desired egészséges replikát." -ForegroundColor Green
} else {
    Write-Host "`nHIBA: $TimeoutSec s alatt nem állt helyre a kívánt állapot." -ForegroundColor Red
    exit 1
}
