<#
.SYNOPSIS
    Funkcionális teszt: egy feladat rögzítése és visszaolvasása a webes belépési ponton át.
.EXAMPLE
    .\scripts\test-functional.ps1
.EXAMPLE
    .\scripts\test-functional.ps1 -BaseUrl https://valami.trycloudflare.com
#>
param([string]$BaseUrl = "http://localhost:8080")
$ErrorActionPreference = "Stop"

$title = "Funkcionalis teszt $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
$body = [System.Text.Encoding]::UTF8.GetBytes((@{ title = $title } | ConvertTo-Json))

Write-Host "==> POST $BaseUrl/api/tasks  ('$title')" -ForegroundColor Cyan
$created = Invoke-RestMethod -Method Post -Uri "$BaseUrl/api/tasks" -ContentType "application/json; charset=utf-8" -Body $body
$created | Format-List

Write-Host "==> GET $BaseUrl/api/tasks" -ForegroundColor Cyan
$tasks = @(Invoke-RestMethod -Uri "$BaseUrl/api/tasks")
$found = $tasks | Where-Object { $_.id -eq $created.id -and $_.title -eq $title }
$tasks | Select-Object -First 5 | Format-Table id, title, created_by -AutoSize

if ($found) {
    Write-Host "SIKERES: a #$($created.id) feladat visszaolvasható." -ForegroundColor Green
} else {
    Write-Host "HIBA: a létrehozott feladat nem található." -ForegroundColor Red
    exit 1
}
