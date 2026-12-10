<#
.SYNOPSIS
    Swarm ellenőrzése, db_password secret létrehozása (ha még nincs), stack telepítése,
    majd várakozás, amíg minden service eléri a kívánt replikaszámot.
.EXAMPLE
    .\scripts\deploy.ps1
#>
param(
    [string]$StackName = "projekt",
    [int]$TimeoutSec = 180
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot

function Invoke-Docker {
    & docker @args
    if ($LASTEXITCODE -ne 0) { throw "Sikertelen parancs: docker $($args -join ' ')" }
}

# 1. Swarm mód
$state = "$(docker info --format '{{.Swarm.LocalNodeState}}')".Trim()
if ($state -ne "active") {
    Write-Host "==> Swarm inicializálása" -ForegroundColor Cyan
    Invoke-Docker swarm init | Out-Null
}

# 2. Secret – véletlen jelszó, sosem kerül a repositoryba
$secretNames = @(docker secret ls --format '{{.Name}}')
if ($secretNames -notcontains "db_password") {
    Write-Host "==> db_password secret létrehozása (véletlen jelszó)" -ForegroundColor Cyan
    $bytes = New-Object byte[] 32
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $password = ([Convert]::ToBase64String($bytes) -replace '[^A-Za-z0-9]', '').Substring(0, 24)
    $tmp = [System.IO.Path]::GetTempFileName()
    try {
        # Sortörés nélkül írjuk ki: a PowerShell pipe CRLF-et tenne a végére.
        [System.IO.File]::WriteAllText($tmp, $password)
        Invoke-Docker secret create db_password $tmp | Out-Null
    } finally {
        Remove-Item $tmp -Force
    }
} else {
    Write-Host "db_password secret már létezik."
}

# 3. Stack telepítése (az image-eket a stack.yml-ben megadott Docker Hub repókból húzza)
Write-Host "==> docker stack deploy -c stack.yml $StackName" -ForegroundColor Cyan
Invoke-Docker stack deploy -c (Join-Path $root "stack.yml") $StackName

# 4. Várakozás a kívánt állapotra
Write-Host "==> Várakozás a replikákra (max. $TimeoutSec s)" -ForegroundColor Cyan
$deadline = (Get-Date).AddSeconds($TimeoutSec)
do {
    Start-Sleep -Seconds 3
    $lines = @(docker service ls --filter "label=com.docker.stack.namespace=$StackName" --format '{{.Name}} {{.Replicas}}')
    $pending = @($lines | Where-Object { $_ -match ' (\d+)/(\d+)' -and $Matches[1] -ne $Matches[2] })
    # Rolling update közben a replikaszám már stimmelhet, miközben a régi konténerek cseréje
    # még tart -> a service-ek frissítési állapotát (UpdateStatus) is megvárjuk.
    $updating = @()
    if ($lines.Count -gt 0) {
        $names = @($lines | ForEach-Object { ($_ -split ' ')[0] })
        $states = @(docker service inspect @names --format '{{.Spec.Name}} {{if .UpdateStatus}}{{.UpdateStatus.State}}{{end}}')
        $updating = @($states | Where-Object { $_ -match ' (updating|rollback_started)$' } | ForEach-Object { ($_ -split ' ')[0] })
    }
    $note = if ($updating.Count -gt 0) { "  (frissítés folyamatban: $($updating -join ', '))" } else { "" }
    Write-Host ("   " + ($lines -join "  |  ") + $note)
} while (($lines.Count -eq 0 -or $pending.Count -gt 0 -or $updating.Count -gt 0) -and (Get-Date) -lt $deadline)

docker stack services $StackName
if ($pending.Count -gt 0 -or $updating.Count -gt 0) {
    Write-Warning "Nem minden service érte el a kívánt replikaszámot. Hibák:"
    docker stack ps $StackName --no-trunc --filter "desired-state=shutdown"
    exit 1
}
Write-Host "`nAz alkalmazás fut: http://localhost:8080" -ForegroundColor Green
