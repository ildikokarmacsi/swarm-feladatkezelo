# Feladatkezelő – Docker Swarm projekt

Egyszerű, többkonténeres feladatkezelő webalkalmazás, amely **Docker Swarm** környezetben,
`docker stack deploy` segítségével fut, és Cloudflare Quick Tunnelen keresztül nyilvánosan is elérhető.

A felhasználó feladatokat vehet fel és listázhat (adat rögzítése és visszaolvasása); a felület
szándékosan csak egy űrlap és egy lista. Minden feladatnál látszik, melyik API-replika írta az
adatbázisba, és minden API-válasz `X-Served-By` fejlécben visszaküldi a kiszolgáló replika nevét:
erre épül a skálázási és a hibatűrési teszt.

| | |
|---|---|
| **Nyilvános URL** | https://vice-funny-charleston-performs.trycloudflare.com *(a 2026-12-10-i próba címe; minden tunnel-indításkor új cím jön, a bemutató előtt frissítendő)* |
| **Repository** | https://github.com/ildikokarmacsi/swarm-feladatkezelo |
| **Image-ek** | `karmacsi/todo-web:1.0.0`, `karmacsi/todo-api:1.0.0` (Docker Hub) |
| **Részletes leírás** | [docs/LEPESROL_LEPESRE.md](docs/LEPESROL_LEPESRE.md) – minden lépés, elvekkel és várható kérdésekkel |
| **Fájltérkép, módosítás** | [docs/FAJLTERKEP_ES_MODOSITAS.md](docs/FAJLTERKEP_ES_MODOSITAS.md) – melyik fájl mit csinál, és hogyan kell egy módosítást élesíteni |
| **Interaktív áttekintés** | [docs/magyarazo.html](docs/magyarazo.html) – kattintható rendszertérkép végigvezetéssel (böngészőben megnyitva) |
| **Dokumentáció (PDF)** | [docs/dokumentacio.pdf](docs/dokumentacio.pdf) – architektúra, telepítés, teszteredmények parancskimenetekkel és képernyőképekkel (HTML-ben: [docs/dokumentacio.html](docs/dokumentacio.html)) |

---

## Architektúra

```mermaid
flowchart LR
    user([Böngésző / mobil]) -->|HTTPS| cf[Cloudflare Quick Tunnel<br/>cloudflared a hoston]
    cf -->|http://localhost:8080| ingress{{Swarm ingress<br/>routing mesh :8080}}

    subgraph swarm [Docker Swarm – stack: projekt]
        direction LR
        subgraph fe [overlay: projekt_frontend]
            web1[web.1<br/>nginx]
            web2[web.2<br/>nginx]
        end
        subgraph be [overlay: projekt_backend · internal]
            db[(db<br/>PostgreSQL 16)]
        end
        api1[api.1<br/>Flask]
        api2[api.2<br/>Flask]
        vol[(volume<br/>projekt_db-data)]
    end

    ingress --> web1 & web2
    web1 & web2 -->|/api → http://api:5000| api1 & api2
    api1 & api2 -->|db:5432| db
    db --- vol
    secret[[secret: db_password]] -.-> api1 & api2 & db
```

| Service | Image | Replika | Szerep | Hálózat | Publikált port |
|---|---|---|---|---|---|
| `web` | `todo-web:1.0.0` (saját, nginx 1.27.3) | 2 | Felhasználói felület, reverse proxy az `/api` útvonalra | frontend | **8080** (egyetlen) |
| `api` | `todo-api:1.0.0` (saját, Python 3.12 + Flask) | 2 → 3 | REST API, üzleti logika, állapotmentes | frontend, backend | – |
| `db` | `postgres:16.6-alpine` | 1 | Tartós adattárolás | backend (internal) | – |

**Fő tervezési döntések**

- **Név alapú kommunikáció:** az nginx a `http://api:5000`, az API a `db:5432` címet használja; a Swarm beépített DNS-e a service virtuális IP-jére (VIP) oldja fel, ami a replikák között osztja el a kapcsolatokat.
- **Két overlay hálózat:** a `web` csak az `api`-t látja, az adatbázis kizárólag a `backend` (internal) hálózaton érhető el, kifelé nincs forgalma.
- **Csak a frontend publikált** (8080); az API és az adatbázis kívülről nem érhető el.
- **Docker secret:** az adatbázis-jelszó a `db_password` secretben van (`/run/secrets/db_password`), a repositoryban nincs jelszó.
- **Healthcheck** mindhárom service-en; `restart_policy: any`; rolling update (`start-first`, automatikus rollback).
- **Tartós volume** (`db-data`) + `placement: node.role == manager`, így az adatbázis mindig ugyanazon a node-on, ugyanazzal a volume-mal indul.
- Swarmban nincs `depends_on`, ezért az API **újrapróbálkozással** vár az adatbázisra.

## Repository szerkezet

```
swarm-feladatkezelo/
├── backend/          Flask API + Dockerfile
├── frontend/         nginx.conf, statikus oldal (site/) + Dockerfile
├── scripts/          build, deploy, tesztek, tunnel (PowerShell)
├── docs/             dokumentáció, képernyőképek
└── stack.yml         Swarm stackfájl
```

## Előfeltételek

- Docker Engine Swarm módban – Windows 11-en **Docker Desktop (WSL2 backend)**, Linuxon Docker Engine 24+
- Docker Hub fiók (az image-ek registryből érhetők el)
- `cloudflared` a nyilvános eléréshez: `winget install --id Cloudflare.cloudflared`

> Windows PowerShellben a szkriptek futtatásához, ha a végrehajtási házirend tiltja:
> `powershell -ExecutionPolicy Bypass -File .\scripts\deploy.ps1`

## Build és telepítés

```powershell
# 0. Swarm (egyszer)
docker swarm init

# 1. Image-ek építése és feltöltése Docker Hubra (karmacsi/todo-web, karmacsi/todo-api)
docker login                      # vagy: Docker Desktop → Sign in
.\scripts\build.ps1 -Push

# 2. Secret + stack deploy + várakozás a replikákra
.\scripts\deploy.ps1

# 3. Állapot
docker stack services projekt
docker stack ps projekt
```

Ezután az alkalmazás elérhető: <http://localhost:8080>

A `deploy.ps1` kézi megfelelője:

```powershell
# jelszófájl sortörés nélkül, a secret létrehozása után törölhető
docker secret create db_password .\db_password.txt
docker stack deploy -c stack.yml projekt
```

## Nyilvános elérés

```powershell
.\scripts\tunnel.ps1        # = cloudflared tunnel --url http://localhost:8080
```

A kiírt `https://….trycloudflare.com` cím ideiglenes: a gépnek és a tunnelnek futnia kell, újraindításkor új címet kap. A bemutató után a tunnelt `Ctrl+C`-vel le kell állítani.

## Tesztek

| Teszt | Parancs | Elvárt eredmény |
|---|---|---|
| Funkcionális | `.\scripts\test-functional.ps1` | A létrehozott feladat visszaolvasható |
| Skálázás | `.\scripts\test-scale.ps1 -Replicas 3` | `api` 3/3, a kéréseket 3 különböző hostname szolgálja ki |
| Hibatűrés | `.\scripts\test-failover.ps1` | A „megölt” task `Failed`, a Swarm új taskot indít, újra 3/3 egészséges |
| Perzisztencia | `.\scripts\test-persistence.ps1` | Új DB-konténer azonosító, az adat megmaradt |
| Külső elérés | böngésző **mobilinternetről** a trycloudflare URL-en | Az oldal betölt, a feladatok láthatók |

A teszteredmények (parancskimenetek, képernyőképek) a [PDF-dokumentációban](docs/dokumentacio.pdf) találhatók.

## Leállítás

```powershell
docker stack rm projekt                 # service-ek és hálózatok törlése (a volume és a secret megmarad)
docker volume rm projekt_db-data        # adatok végleges törlése (csak ha tényleg kell)
docker secret rm db_password            # csak a volume-mal együtt! (a volume a régi jelszóval inicializálódott)
```

## Ismert korlátozások

- **Egy Swarm-node** (Docker Desktop): a replikáció folyamat-/konténerszintű hibatűrést ad, **node-szintű hibatűrést nem**.
- A volume **helyi** (local driver): több node esetén az adatbázis a manager node-hoz van kötve; elosztott tárolóhoz NFS/cloud volume kellene.
- Az adatbázis egyetlen példány (nincs replikáció / failover).
- A TryCloudflare URL ideiglenes, és csak addig él, amíg a gép és a `cloudflared` fut; SLA nincs.
- Nincs felhasználókezelés/hitelesítés – demóalkalmazás, csak tesztadatokkal.
- Ha a `db_password` secretet újra létrehozod, a meglévő volume a régi jelszót várja → a volume-ot is törölni kell.
