<#
.SYNOPSIS
    Perzisztencia teszt: adat rögzítése, az adatbázis-konténer újralétrehozása
    (docker service update --force), majd az adat meglétének ellenőrzése.
.EXAMPLE
    .\scripts\test-persistence.ps1
#>
param(
    [string]$StackName = "projekt",
    [string]$BaseUrl = "http://localhost:8080",
    [int]$TimeoutSec = 120
)
$ErrorActionPreference = "Stop"
$svc = "${StackName}_db"
$label = "label=com.docker.swarm.service.name=$svc"

$title = "Perzisztencia teszt $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
$body = [System.Text.Encoding]::UTF8.GetBytes((@{ title = $title } | ConvertTo-Json))
$created = Invoke-RestMethod -Method Post -Uri "$BaseUrl/api/tasks" -ContentType "application/json; charset=utf-8" -Body $body
Write-Host "==> Rögzítve: #$($created.id) '$title'" -ForegroundColor Cyan

$oldId = "$(docker ps --filter $label --format '{{.ID}}')".Trim()
Write-Host "==> Régi DB konténer: $oldId" -ForegroundColor Cyan
Write-Host "==> docker service update --force $svc   (konténer újralétrehozása)" -ForegroundColor Yellow
docker service update --force $svc
if ($LASTEXITCODE -ne 0) { throw "A service update nem sikerült." }
$newId = "$(docker ps --filter $label --format '{{.ID}}')".Trim()
Write-Host "==> Új DB konténer:  $newId" -ForegroundColor Cyan

Write-Host "==> Várakozás, amíg az API újra eléri az adatbázist..." -ForegroundColor Cyan
$start = Get-Date
$ready = $false
do {
    try {
        Invoke-RestMethod -Uri "$BaseUrl/api/ready" | Out-Null
        $ready = $true
    } catch {
        Start-Sleep -Seconds 2
    }
} while (-not $ready -and ((Get-Date) - $start).TotalSeconds -lt $TimeoutSec)
if (-not $ready) { throw "Az adatbázis $TimeoutSec s alatt nem lett elérhető." }

$tasks = @(Invoke-RestMethod -Uri "$BaseUrl/api/tasks")
$found = $tasks | Where-Object { $_.id -eq $created.id -and $_.title -eq $title }

Write-Host "`n==> Volume: ${StackName}_db-data" -ForegroundColor Cyan
docker volume inspect "${StackName}_db-data" --format '{{.Name}}  driver={{.Driver}}  mountpoint={{.Mountpoint}}'

if ($found -and $oldId -ne $newId) {
    Write-Host "`nSIKERES: új konténer ($oldId -> $newId), a #$($created.id) feladat megmaradt." -ForegroundColor Green
} elseif ($found) {
    Write-Host "`nFIGYELEM: az adat megvan, de a konténer azonosítója nem változott." -ForegroundColor Yellow
} else {
    Write-Host "`nHIBA: az adat elveszett!" -ForegroundColor Red
    exit 1
}
