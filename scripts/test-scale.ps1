<#
.SYNOPSIS
    Skálázási teszt: az állapotmentes API replikaszámának módosítása, majd
    ellenőrzés, hogy a kéréseket valóban több replika szolgálja ki.
.EXAMPLE
    .\scripts\test-scale.ps1              # api: -> 3 replika
.EXAMPLE
    .\scripts\test-scale.ps1 -Replicas 2  # vissza 2-re
#>
param(
    [string]$StackName = "projekt",
    [string]$Service = "api",
    [int]$Replicas = 3,
    [int]$Requests = 30,
    [string]$BaseUrl = "http://localhost:8080"
)
$ErrorActionPreference = "Stop"
$svc = "${StackName}_$Service"

Write-Host "==> Előtte" -ForegroundColor Cyan
docker service ls --filter "name=$svc"

Write-Host "`n==> docker service scale $svc=$Replicas" -ForegroundColor Cyan
docker service scale "$svc=$Replicas"
if ($LASTEXITCODE -ne 0) { throw "A skálázás nem sikerült." }

Write-Host "`n==> Utána" -ForegroundColor Cyan
docker service ls --filter "name=$svc"
docker service ps $svc --filter "desired-state=running"

Write-Host "`n==> $Requests kérés a $BaseUrl/api/info végpontra – melyik replika válaszolt?" -ForegroundColor Cyan
$counts = @{}
for ($i = 0; $i -lt $Requests; $i++) {
    $resp = Invoke-WebRequest -UseBasicParsing -DisableKeepAlive -Uri "$BaseUrl/api/info?i=$i"
    $apiHost = [string]($resp.Headers["X-Served-By"] | Select-Object -First 1)
    $counts[$apiHost]++
}
$counts.GetEnumerator() | Sort-Object Name |
    Format-Table @{ n = "API replika (hostname)"; e = { $_.Name } }, @{ n = "Kérések"; e = { $_.Value } } -AutoSize

Write-Host "$($counts.Count) különböző API replika válaszolt (kívánt: $Replicas)." -ForegroundColor Green
