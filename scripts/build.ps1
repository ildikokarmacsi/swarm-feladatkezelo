<#
.SYNOPSIS
    A saját image-ek megépítése, opcionálisan feltöltése Docker Hubra.
.EXAMPLE
    .\scripts\build.ps1                                  # csak helyi build: karmacsi/todo-api:1.0.0, karmacsi/todo-web:1.0.0
.EXAMPLE
    .\scripts\build.ps1 -Push                            # build + feltöltés Docker Hubra (előtte: bejelentkezés)
.EXAMPLE
    .\scripts\build.ps1 -Only web -Version 1.0.1 -Push   # csak a frontend, új verzióval
#>
param(
    [string]$RegistryUser = $(if ($env:REGISTRY_USER) { $env:REGISTRY_USER } else { "karmacsi" }),
    [string]$Version = "1.0.0",
    [ValidateSet("all", "web", "api")]
    [string]$Only = "all",
    [switch]$Push
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot

function Invoke-Docker {
    & docker @args
    if ($LASTEXITCODE -ne 0) { throw "Sikertelen parancs: docker $($args -join ' ')" }
}

$images = @(
    @{ Key = "api"; Name = "todo-api"; Context = (Join-Path $root "backend") },
    @{ Key = "web"; Name = "todo-web"; Context = (Join-Path $root "frontend") }
) | Where-Object { $Only -eq "all" -or $_.Key -eq $Only }

foreach ($img in $images) {
    $tag = "$RegistryUser/$($img.Name):$Version"
    Write-Host "==> Build: $tag" -ForegroundColor Cyan
    Invoke-Docker build -t $tag $img.Context
    if ($Push) {
        Write-Host "==> Push: $tag" -ForegroundColor Cyan
        Invoke-Docker push $tag
    }
}

Write-Host "Kész." -ForegroundColor Green
docker image ls --filter "reference=$RegistryUser/todo-*"
