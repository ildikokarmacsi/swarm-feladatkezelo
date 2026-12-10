<#
.SYNOPSIS
    Nyilvános HTTPS URL a Swarm webes belépési pontjához (Cloudflare Quick Tunnel).
    A kiírt https://....trycloudflare.com cím ideiglenes; Ctrl+C-vel leállítható.
.EXAMPLE
    .\scripts\tunnel.ps1
#>
param([int]$Port = 8080)

if (-not (Get-Command cloudflared -ErrorAction SilentlyContinue)) {
    Write-Host "A cloudflared nincs telepítve. Telepítés:" -ForegroundColor Yellow
    Write-Host "   winget install --id Cloudflare.cloudflared"
    Write-Host "Utána nyiss új PowerShell ablakot."
    exit 1
}

Write-Host "Tunnel indítása -> http://localhost:$Port  (a nyilvános URL lent jelenik meg)" -ForegroundColor Cyan
cloudflared tunnel --url "http://localhost:$Port"
