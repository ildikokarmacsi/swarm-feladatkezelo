# Docker Swarm projekt – lépésről lépésre (tanulási napló)

> Ez a napló nem kattintásokat rögzít, hanem azt, **mit csináltunk, miért, és mi az elv mögötte**, hogy a védésen / ZH-n vissza tudd adni.
> Minden lépés végén: **„Ha rákérdeznek”** – a valószínű kérdések rövid válaszokkal.
> Kapcsolódó jegyzet: [gyak/JEGYZET_gyak.md](../../gyak/JEGYZET_gyak.md) – 02 Docker, 03 Compose, 04 Swarm, P projektfeladat.

**Állapot:** 1–9. lépés kész és tesztelve (2026-11-27) · 10. Docker Hub kész: a felület végleges (csak űrlap + lista), a két image a Hubon, a Swarm onnan futtatja (2026-12-10) · 11. tunnel kész, mobilnetről tesztelve (2026-12-10) · 12. GitHub, PDF-dokumentáció és bemutató diák kész (2026-12-10) · 13. próbamódosítás 1.0.1-re és vissza gyakorolva (2026-12-10).

> **Melyik fájl mit csinál, és hogyan teljesíts egy módosítási kérést a védésen?** → [FAJLTERKEP_ES_MODOSITAS.md](FAJLTERKEP_ES_MODOSITAS.md)
>
> **Kattintgatós áttekintés (mi micsoda, miért kell, végigvezetéssel):** [magyarazo.html](magyarazo.html) – böngészőben megnyitható, internet nélkül is működik · online (csak neked látszik): https://claude.ai/artifact/Mjhu6Mb29wJowMymxyUjEV

---

## 0. A nagy kép – mit építünk?

Egy **feladatkezelő webalkalmazást** (feladat felvétele és listázása), amely **3 különböző, együttműködő Swarm-service**-ből áll:

```
  Böngésző / mobil
        │  HTTPS
        ▼
  Cloudflare Quick Tunnel  (cloudflared a saját gépen; kifelé nyit kapcsolatot)
        │  http://localhost:8080
        ▼
  Swarm INGRESS routing mesh :8080   ← EGYETLEN publikált port
        │  (szétosztja a web replikák között)
        ▼
  ┌──────────── overlay: frontend ────────────┐
  │  web.1 (nginx)    web.2 (nginx)           │   statikus oldal + reverse proxy
  │        │ /api/…  →  http://api:5000       │
  │        ▼                                  │
  │  api.1 (Flask)  api.2 (Flask) [api.3]     │   állapotmentes REST API
  └────────┼──────────────────────────────────┘
  ┌────────┼─── overlay: backend (internal) ──┐
  │        ▼  db:5432                         │
  │  db (PostgreSQL 16) ── volume: db-data    │   állapottartó, 1 replika
  └───────────────────────────────────────────┘
  secret: db_password → api + db (/run/secrets/db_password)
```

### Fogalomtár (ezeket biztosan tudni kell)

| Fogalom | Jelentés egy mondatban |
|---|---|
| **Image** | Csak olvasható, rétegekből álló sablon (pl. `karmacsi/todo-api:1.0.0`). |
| **Konténer** | Egy image futó példánya; a host kerneljét használja (nem saját OS, mint a VM). |
| **Node** | Egy Docker Engine, ami a Swarm tagja (nálunk 1 db: `docker-desktop`). |
| **Manager / Worker** | Manager: tárolja a klaszter állapotát (Raft), ütemez. Worker: csak futtatja a taskokat. |
| **Leader** | A managerek közül az, amelyik éppen dönt (Raft konszenzus). |
| **Service** | A *kívánt állapot* leírása: „ebből az image-ből fusson 2 replika így és így”. |
| **Task** | A service egy replikájának ütemezési egysége; egy task = egy konténer. |
| **Stack** | Több összetartozó service + hálózat + volume + secret, egy YAML fájlból telepítve. |
| **Desired state reconciliation** | A manager folyamatosan összeveti a kívánt és a tényleges állapotot, és javítja az eltérést. |
| **Overlay network** | Több node-ot átívelő virtuális hálózat (VXLAN); a service-ek név alapján látják egymást. |
| **Ingress routing mesh** | A publikált port **minden** node-on él; bármelyikre jön a kérés, a Swarm továbbítja egy futó taskhoz. |
| **VIP (virtual IP)** | Minden service kap egy virtuális IP-t; a belső DNS a service nevét erre oldja fel, és a kapcsolatokat a replikák közt osztja szét (IPVS). |
| **Volume** | A konténertől független élettartamú tárhely → az adat túléli a konténer törlését. |
| **Secret** | Titkos adat (jelszó), a Swarm titkosítva tárolja, és csak az arra jogosult konténerbe csatolja fájlként. |
| **Healthcheck** | Rendszeres parancs a konténerben; ha többször hibázik → „unhealthy” → a Swarm lecseréli. |

---

## 1. lépés – Környezet: kell-e hozzá Linux?

**Mit csináltunk:** Windows 11-re feltettük a **WSL2**-t (`wsl --install`) és a **Docker Desktopot** (`winget install Docker.DockerDesktop`). Ellenőrzés:

```powershell
docker info --format '{{.OSType}}'    # → linux
```

**Az elv:**
- A konténer **nem virtuális gép**: nincs saját kernele, a **host kernelét** használja (namespace-ek + cgroupok izolálják). → Egy Linuxos image-hez (postgres, nginx, python) **Linux kernel** kell.
- Windowson ezt a **WSL2** adja: egy kis, beépített Linux-kernel egy könnyű VM-ben. A Docker Desktop erre épül: a `docker` parancsot Windowsból adod ki, a konténerek a WSL2-es Linux VM-ben futnak.
- Ezért a válasz: *„Linux kernel kell, de nem kell külön Linuxot telepíteni – a WSL2 adja.”*

**Ha rákérdeznek:**
- *Mi a különbség VM és konténer között?* – A VM teljes vendég-OS-t futtat hypervisoron; a konténer csak a folyamatot és a függőségeit csomagolja, a host kernelét osztja → kisebb, gyorsabban indul. (jegyzet: 02 „Konténer vs. VM”)
- *Miért írta ki a `docker info`, hogy `linux`?* – Mert Linux-konténereket futtatunk a WSL2 VM-ben.

---

## 2. lépés – Swarm inicializálása

```powershell
docker swarm init
docker node ls
```

Kimenet (lényeg):
```
ID                            HOSTNAME         STATUS    AVAILABILITY   MANAGER STATUS
sj8z3g3o799u8rpoqr85qt7qb *   docker-desktop   Ready     Active         Leader
```

**Az elv:**
- A `swarm init` a gépet **managerré** teszi, és mivel egyedül van, ő a **Leader** is.
- A managerek **Raft konszenzussal** tartják közös, elosztott állapottárban a klaszter állapotát (service-ek, secretek, hálózatok).
- Kiírt egy `docker swarm join --token SWMTKN-… <ip>:2377` parancsot – ezzel csatlakozhatna egy **worker**. A token **titok** (aki ismeri, beléphet a klaszterbe), ezért nem tesszük a repóba/doksiba. A **2377** a Swarm kezelő portja.
- A Swarm a Docker Engine **beépített** része, nem kell külön telepíteni.
- **Egy node is elfogadható** a feladatban; korlát: node-szintű hibatűrést így nem tudunk mutatni.

**Ha rákérdeznek:**
- *Mi a manager és a worker?* – Manager: állapot (Raft) + ütemezés + API; worker: taskok futtatása. Egy manager egyben worker is lehet (nálunk ez van).
- *Hány manager ajánlott?* – Páratlan szám (3, 5), mert a Raft többséget (kvórumot) igényel.

---

## 3. lépés – Az alkalmazás megtervezése (3 réteg)

| Service | Mit csinál | Állapot | Replika | Kívülről elérhető? |
|---|---|---|---|---|
| `web` | nginx: UI kiszolgálása + `/api` továbbítása | állapotmentes | 2 | **igen, csak ez (8080)** |
| `api` | Flask REST API: üzleti logika | **állapotmentes** | 2 → 3 | nem |
| `db` | PostgreSQL: tartós tárolás | **állapottartó** | 1 | nem |

**Az elv:**
- **Állapotmentes** (stateless) service: nem tárol helyben adatot → bármelyik replika kiszolgálhatja a kérést → **szabadon skálázható és cserélhető**. (web, api)
- **Állapottartó** (stateful) service: adatot tárol → nem lehet csak úgy több példányban futtatni ugyanazon az adaton → **1 replika + tartós volume**. (db)
- A kiírás szerint **3 különböző** service kell; 3 replika ugyanabból vagy a tunnel nem számít bele.

**Ha rákérdeznek:**
- *Miért nem skálázod az adatbázist?* – Mert állapottartó: két Postgres ugyanazon az adatkönyvtáron adatsérülést okozna; adatbázis-replikációhoz külön megoldás kellene (pl. streaming replication).

---

## 4. lépés – Backend: Flask API + saját Dockerfile

Fájlok: [backend/app.py](../backend/app.py), [backend/Dockerfile](../backend/Dockerfile), [backend/requirements.txt](../backend/requirements.txt)

### Végpontok
| Metódus + út | Feladat |
|---|---|
| `GET /api/health` | **liveness**: él-e a folyamat (ezt használja a healthcheck) |
| `GET /api/ready` | **readiness**: eléri-e az adatbázist |
| `GET /api/info` | hostname + verzió (a `test-scale.ps1` ezt hívja) |
| `GET/POST /api/tasks` | feladatok listázása / létrehozása |

*(Eredetileg volt kész-jelölés (`PATCH`) és törlés (`DELETE`) is – a 10.3 lépésben kivettük, lásd ott.)*

### Fontos tervezési döntések (és miért)
1. **Minden válaszban `X-Served-By: <hostname>` fejléc.** A konténer hostname-je = a konténer rövid ID-ja → a teszt-szkript meg tudja számolni, *melyik replika* hány kérést szolgált ki → így **mérhető a terheléselosztás és a skálázás**. (A felületen a feladat „létrehozta” mezője is ezt a nevet mutatja.)
2. **A jelszót fájlból olvassa** (`DB_PASSWORD_FILE=/run/secrets/db_password`), nem környezeti változóból. A környezeti változó kilátszik pl. a `docker inspect`-ben; a secret nem.
3. **Újrapróbálkozás induláskor (`init_db`, 30×2 s).** Swarmban **nincs `depends_on`** (a stack deploy figyelmen kívül hagyja) → az API előbb indulhat, mint a DB. Ha 60 s alatt sem éri el, kilép → a Swarm újraindítja.
4. **Advisory lock a `CREATE TABLE` körül.** Két replika egyszerre indul, és egyszerre próbálná létrehozni a táblát → versenyhelyzet. A Postgres advisory lockkal egyszerre csak egy csinálja.
5. **`gunicorn --preload`:** éles WSGI szerver (nem a Flask fejlesztői szervere), 2 workerrel; a `--preload` miatt az `init_db` konténerenként egyszer fut.

### A Dockerfile elvei
```dockerfile
FROM python:3.12.8-slim-bookworm        # 1. RÖGZÍTETT verzió, nem :latest → reprodukálható
WORKDIR /app
COPY requirements.txt .                  # 2. előbb csak a függőséglista…
RUN pip install -r requirements.txt      #    …így ez a réteg cache-elődik
COPY app.py .                            #    a kód változása nem telepíti újra a csomagokat
RUN useradd --uid 10001 --no-create-home appuser
USER appuser                             # 3. nem rootként fut (biztonság)
EXPOSE 5000                              # 4. dokumentálja a portot (nem publikál!)
HEALTHCHECK … CMD python -c "…/api/health…"   # 5. a konténer maga jelzi az egészségét
CMD ["gunicorn", "--bind", "0.0.0.0:5000", …] # 6. alapértelmezett indítóparancs
```

**Ha rákérdeznek:**
- *Miért rögzített verzió és nem `latest`?* – A `latest` idővel mást jelenthet → nem reprodukálható; a követelmény is ezt kéri.
- *Mi a rétegcache lényege?* – Minden utasítás egy réteg; ha egy réteg bemenete nem változott, újrahasznosítja. Ezért kerülnek a ritkán változó lépések előre. (jegyzet: 02 „Image és rétegek”)
- *CMD vs ENTRYPOINT?* – A CMD alapértelmezett parancs, a `docker run` után írt paranccsal felülírható; az ENTRYPOINT a fix futtatható, a CMD ekkor csak argumentum. (jegyzet: 02 „ENTRYPOINT vs CMD”)
- *Mit csinál az `EXPOSE`?* – Csak dokumentál; a publikálás a stackfájl `ports:` részében történik.
- *Mi a különbség liveness és readiness között?* – Liveness: él-e a folyamat (ha nem → újraindítás). Readiness: ki tud-e szolgálni (pl. eléri-e a DB-t). A healthcheck szándékosan a liveness-t nézi, különben egy DB-kiesés miatt a Swarm feleslegesen újraindítaná az összes API-t.

---

## 5. lépés – Frontend: nginx + saját Dockerfile

Fájlok: [frontend/nginx.conf](../frontend/nginx.conf), [frontend/Dockerfile](../frontend/Dockerfile), [frontend/site/](../frontend/site/index.html)

**Mit csinál:** kiszolgálja a statikus oldalt (HTML/CSS/JS), és **reverse proxyként** a `/api/…` kéréseket továbbítja a `http://api:5000` címre.

**Az elv:**
1. **Miért reverse proxy?** Így a böngésző **csak egy címet** lát (8080) → csak a web service-t kell publikálni, az API rejtve marad; ráadásul azonos origin → nincs CORS-probléma.
2. **Név alapú elérés:** az nginx az `api` nevet használja. A Swarm **beépített DNS-e (127.0.0.11)** ezt a service **VIP-jére** oldja fel, a VIP pedig a kapcsolatokat szétosztja az API-replikák között.
3. **`resolver 127.0.0.11` + változó a `proxy_pass`-ban:** az nginx alapból csak induláskor oldja fel a neveket; ha az `api` még nem létezne, el sem indulna. Így kérésenként, frissen oldja fel.
4. **`X-Web-Host` fejléc:** minden válaszban benne van, melyik **web**-replika válaszolt (a felület már nem írja ki, de pl. `curl -I` vagy a böngésző fejlesztői eszköze megmutatja).
5. **`/healthz`** végpont a healthcheckhez (`wget`, mert az alpine image-ben az van).
6. **XSS-védelem:** a JS a feladat címét `textContent`-tel írja ki, nem `innerHTML`-lel.

**Ha rákérdeznek:**
- *Hogyan találja meg a frontend a backendet?* – Service-név alapján (`api`), a Swarm belső DNS-ével, az overlay hálózaton. IP-címet sehol nem írtunk be.
- *Ki végzi a terheléselosztást?* – Két szinten a Swarm: kívülről az **ingress routing mesh** osztja szét a kéréseket a web replikák közt, belül a service **VIP-je** (IPVS) az API-replikák közt.

---

## 6. lépés – A stackfájl (`stack.yml`)

Fájl: [stack.yml](../stack.yml) – Compose-formátum (`version: "3.8"`), de **Swarm-funkciókkal** (`deploy:`).

### Követelmény → hol teljesül

| Követelmény | Megoldás a `stack.yml`-ben |
|---|---|
| ≥ 3 service | `web`, `api`, `db` |
| saját image, rögzített verzió | `karmacsi/todo-web:1.0.0`, `karmacsi/todo-api:1.0.0`, `postgres:16.6-alpine` |
| overlay hálózat | `frontend` és `backend`, mindkettő `driver: overlay` |
| tartós volume a DB-hez | `db-data:/var/lib/postgresql/data` |
| név alapú kommunikáció | `DB_HOST: db`, nginx: `http://api:5000` |
| csak a webes belépési pont publikált | `ports:` csak a `web`-nél (8080) |
| állapotmentes service ≥ 2 replikával | `web: replicas: 2`, `api: replicas: 2` |
| healthcheck | mindhárom service-en |
| újraindítási szabály | `restart_policy: condition: any` |
| titokkezelés | `secrets: db_password: external: true` |

### Elvek, amiket érdemes elmondani
- **Nincs `build:`** – a `docker stack deploy` **nem épít image-et**, csak kész image-et húz registryből. Ezért kell előbb buildelni és feltölteni (Docker Hub). (jegyzet: 04 „Stack fájl példa”)
- **`deploy:` szekció** csak Swarmban hat: `replicas`, `restart_policy`, `update_config`, `resources`, `placement`. A sima `docker compose up` ezt figyelmen kívül hagyja → **a `compose up` nem Swarm-telepítés!**
- **Image-nevek:** először `${REGISTRY_USER:-local}/todo-web:1.0.0` volt (változó-interpoláció: ha a változó üres vagy nincs beállítva, `local` lesz; jegyzet: 03 „Interpolációs szintaxis”). A 10. lépésnél **leegyszerűsítettük** fix `karmacsi/todo-web:1.0.0`-ra: így nem kell minden PowerShell ablakban beállítani a változót, és az oktató is pontosan azt kapja, ami a fájlban áll.
- **Két hálózat, szegmentálás:** a `web` csak a `frontend`-en van, a `db` csak a `backend`-en, az `api` mindkettőn. → A web **nem is látja** az adatbázist. A `backend` `internal: true` → onnan nincs kifelé irányuló forgalom.
- **`restart_policy: condition: any`** (nem `on-failure`): a `on-failure` nem indítja újra a konténert, ha 0-s kóddal lép ki (pl. szabályos `docker stop`) → akkor kevesebb replika maradna. Az `any` minden esetben pótolja.
- **`update_config: order: start-first` + `failure_action: rollback`** (web, api): frissítéskor előbb elindul az új replika, csak utána áll le a régi (nincs kiesés); ha az új hibás, automatikus visszaállás. A **db-nél szándékosan nincs** start-first: két Postgres egyszerre ugyanazon a volume-on hibát okozna.
- **`placement: constraints: [node.role == manager]`** a db-n: több node esetén is mindig ugyanott fut, ahol a (helyi) volume van.
- **`resources.limits`:** CPU/memória-korlát, hogy egy elszabadult konténer ne fogja meg az egész gépet.
- **Hosszú port-szintaxis** (`target/published/mode: ingress`): ugyanaz, mint a `"8080:8080"`, csak beszédesebb.

**Ha rákérdeznek:**
- *Mi a különbség a `docker compose up` és a `docker stack deploy` között?* – A compose egy gépen, sima konténereket indít, tud buildelni, a `deploy:`-t nem veszi figyelembe. A stack deploy Swarm **service**-eket hoz létre (replikák, önjavítás, rolling update, overlay, secretek), de nem buildel.
- *Miért két hálózat?* – Legkisebb jogosultság elve: minden service csak azt lássa, amire szüksége van.

---

## 7. lépés – Image-ek építése

```powershell
.\scripts\build.ps1                           # = docker build -t local/todo-api:1.0.0 ./backend
                                              #   docker build -t local/todo-web:1.0.0 ./frontend
```
Eredmény: `local/todo-api:1.0.0` (≈52 MB tartalom) és `local/todo-web:1.0.0` (≈20 MB). *(A 10. lépéstől a nevük `karmacsi/todo-api:1.0.0` és `karmacsi/todo-web:1.0.0`.)*

**Az elv:**
- `docker build -t <név>:<tag> <mappa>` – a mappa a **build context**; a `.dockerignore` kizárja, ami nem kell bele.
- A `local/…` image **csak ezen a gépen** létezik. Egy node-on ez működik (a stack deploy figyelmeztet, hogy nem tudja registryből ellenőrizni), **több node-on nem** – ott minden node-nak le kell tudnia húzni registryből. Ezért a végleges megoldás a **Docker Hub** (10. lépés).

---

## 8. lépés – Secret létrehozása és a stack telepítése

```powershell
.\scripts\deploy.ps1
```
A szkript lépései – kézzel ugyanez:
```powershell
docker secret create db_password <jelszofajl>     # 1. secret (véletlen jelszó, sortörés nélkül)
docker stack deploy -c stack.yml projekt          # 2. telepítés
docker stack services projekt                     # 3. ellenőrzés
```

Kimenet (lényeg):
```
Creating network projekt_frontend
Creating network projekt_backend
Creating service projekt_web
Creating service projekt_api
Creating service projekt_db
…
projekt_api   replicated   2/2   local/todo-api:1.0.0
projekt_db    replicated   1/1   postgres:16.6-alpine
projekt_web   replicated   2/2   local/todo-web:1.0.0   *:8080->8080/tcp
```

**Az elv:**
- **Secret:** a manager a Raft-tárban **titkosítva** tárolja, TLS-en küldi a node-nak, és a konténerben **memóriában (tmpfs)** csatolja fájlként: `/run/secrets/db_password`. A jelszó **soha nem került fájlba a repóban**, és a `docker inspect` sem mutatja.
- **Buktató, amibe belefutottunk volna:** PowerShellben a `"jelszo" | docker secret create …` a végére **CRLF**-et tesz; a Postgres a `\r`-t a jelszó részének tekintené, az API levágná → nem egyezne a jelszó. Ezért a szkript **sortörés nélküli fájlból** hozza létre.
- **A secret nem módosítható.** Ha törlöd és újra létrehozod más jelszóval, a már inicializált DB-volume a régit várja → a volume-ot is törölni kell.
- **Prefix:** a stack neve (`projekt`) minden objektum elé kerül: `projekt_api`, `projekt_frontend`, `projekt_db-data`.
- **A sorrend, amit láttunk:** a `web` azonnal 2/2 lett; a `db` csak a `postgres` image letöltése után indult; az `api` addig **0/2** maradt, amíg a DB el nem indult és a healthcheck „healthy” nem lett. → Ez a gyakorlatban mutatja, hogy **nincs `depends_on`**, és hogy az újrapróbálkozás + a healthcheck oldja meg az indulási sorrendet.

**Ha rákérdeznek:**
- *Hol van a jelszó?* – Swarm secretben; a konténerben a `/run/secrets/db_password` fájlban; a Postgres a `POSTGRES_PASSWORD_FILE`, az API a `DB_PASSWORD_FILE` változóból tudja, hol keresse.
- *Miért nem `.env` fájl?* – Az env változók kilátszanak (`docker inspect`, logok), és könnyű véletlenül feltölteni a repóba.

---

## 9. lépés – A kötelező tesztek (mind sikeres, 2026-11-27)

### 9.1 Funkcionális teszt – `scripts/test-functional.ps1`
POST-tal létrehoz egy feladatot, GET-tel visszaolvassa → **SIKERES** (`#1`, létrehozta: `9e95b512807f`).
*Elv:* a teljes lánc működik: ingress → web → api (név alapján) → db.

### 9.2 Skálázás – `scripts/test-scale.ps1`
```powershell
docker service scale projekt_api=3
docker service ps projekt_api
```
Eredmény: `3/3`, és 30 kérésből **10–10–10** jutott a három API-replikára.
*Elv:* deklaratív modell – csak a **kívánt** replikaszámot írjuk át, a manager maga indítja az új taskot. Az új replika **automatikusan bekerül a VIP mögé**, semmit nem kell átkonfigurálni. A Swarm csak akkor jelzi „converged”-nek, ha az új task stabilan fut (healthy).
*Megjegyzés:* a böngészőben a **web** replika nem váltakozik, mert a böngésző egy kapcsolatot nyitva tart (keep-alive), az ingress pedig **kapcsolatonként** oszt. A szkript kapcsolatonként új kérést küld, ott mindkét web replika látszik.
*Ismétlés (2026-12-10, kézzel):* `docker service scale projekt_api=3` → `converged`, a 30 kérés ismét **10–10–10** (`1b06367b18a2`, `382432846f49`, `a081a892f847`).
*Fontos:* a `docker service scale` csak a **futó** állapotot írja át, a `stack.yml`-ben továbbra is `replicas: 2` áll. A következő `docker stack deploy` ezért visszaállítja 2-re. Tartós változtatáshoz a `stack.yml`-t kell átírni, és újra deployolni: a `stack.yml` az egyetlen igazságforrás.

### 9.3 Hibatűrés / önjavítás – `scripts/test-failover.ps1`
```powershell
docker kill <egy api konténer>
docker service ps projekt_api
```
Eredmény:
```
projekt_api.3       Running   Running less than a second ago
 \_ projekt_api.3   Shutdown  Failed 12 seconds ago   "task: non-zero exit (137)"
```
→ kb. **12 s** alatt újra 3/3 egészséges replika.
*Elv:* **desired state reconciliation** – a kívánt 3 helyett 2 fut → a manager új taskot ütemez. A **137 = 128 + 9 (SIGKILL)**, vagyis „összeomlást” szimuláltunk. A régi task az előzményben marad (`\_`).
*Korlát:* egy node-on ez **konténer-szintű** hibatűrés; node-szintűhöz több node kellene.

### 9.4 Perzisztencia – `scripts/test-persistence.ps1`
```powershell
docker service update --force projekt_db    # a DB-konténer újralétrehozása
```
Eredmény: régi konténer `273b75a7f8dd` → új `379aabc87f44`, a teszt előtt felvett feladat **megmaradt**.
*Elv:* a konténer eldobható, a **volume élettartama független** tőle; az új konténer ugyanazt a `projekt_db-data` volume-ot csatolja. Az API közben átmenetileg 503-at adott (DB nem elérhető), majd magától újrakapcsolódott (kérésenként nyit kapcsolatot).
*Ismétlés (2026-12-10, kézzel):* `60a9d3019955` → `d2d3abaf8be7`, mind a 6 feladat megmaradt (köztük az előtte felvett #7 „Perzisztencia próba”).
*Mellékes kérdés, ami felmerült:* a `#` utáni szám az adatbázis sorszáma (`id SERIAL`), nem darabszám; egy kiadott számot törlés után sem használ újra (ezért hiányzik az #1).

### 9.5 Csak a webes port publikált
`localhost:5000` (API) és `localhost:5432` (DB) **nem érhető el**, csak a `localhost:8080`. ✅

**Ha rákérdeznek:**
- *Mi történik, ha egy konténer leáll?* – A manager észleli, hogy a tényleges állapot eltér a kívánttól, és új taskot indít (lásd 9.3).
- *Mi történik egy node kiesésekor?* – (Több node esetén) a manager a kiesett node taskjait a többi elérhető node-on indítja újra. Nálunk egy node van, ezt nem tudjuk demonstrálni.
- *Miért maradt meg az adat?* – Mert volume-ban van, nem a konténer írható rétegében.

---

## 10. lépés – Image-ek feltöltése Docker Hubra ✅ (2026-12-10)

### 10.1 Bejelentkezés a Docker Hubra ✅ (2026-12-07)
- Docker Hub fiók: `karmacsi`.
- Az első `docker login` **nem sikerült**, mert a **Docker Desktop nem futott** (a gép újraindítása után nem indult el magától). A `docker` parancs a háttérben futó Docker Engine-nel beszél. Ha az nem fut, ilyen hibát kapsz: `failed to connect to the docker API … dockerDesktopLinuxEngine`. → **Mindig első lépés: Docker Desktop indítása, „Engine running”.**
- Végül a **Docker Desktop → Sign in** gombbal jelentkeztünk be (böngészős megerősítés). Ez a parancssori `docker`-t is bejelentkezteti; a hitelesítő adat a Windows hitelesítőadat-kezelőjében van (`credsStore: desktop`), nem fájlban.

**Az elv:** a Docker Hub olyan, mint a GitHub, csak image-eknek. **Letölteni** (pull) a publikus image-eket bárki tud, **feltölteni** (push) csak a saját fiókodba lehet, ezért kell a bejelentkezés.

### 10.2 Előkészítés: módosíthatóság (a védési módosítási feladatra) ✅
- **`nginx.conf`: `expires -1;`** → `Cache-Control: no-cache`. A böngésző minden betöltéskor rákérdez a fájlokra, így egy új verzió telepítése után **azonnal** az új oldal látszik, nem a gyorsítótárban maradt régi.
- **`build.ps1 -Only web|api`**: csak az egyik image-et építi újra (frontend-módosításnál elég a web).
- **`stack.yml`**: fix `karmacsi/...` image-nevek (lásd 6. lépés).
- Ellenőrizve: helyi build OK, `docker stack config` szerint a `stack.yml` érvényes, a próbakonténer `Cache-Control: no-cache` fejlécet ad.

### 10.3 Karcsúsítás: csak a minimum + a skálázás-demó ✅ (2026-12-07)
**Döntés:** kivettük, ami nem ér pontot, csak magyarázni való lenne vele:
- frontend: **kész-jelölés, törlés, sötét mód**, a díszítő CSS nagy része → `app.js` 154 → 95 sor, `style.css` 156 → 66 sor (minimál, de rendezett stílus);
- backend: a hozzájuk tartozó `PATCH` / `DELETE` végpontok és a `done` oszlop → `app.py` 163 → 138 sor.

**Ami maradt és miért:**
- feladat **felvétele + listázása** → ez a kötelező „adat rögzítése és visszaolvasása”;
- **„melyik replika válaszolt”** kiírás + **terheléselosztás teszt** → a skálázás és a terheléselosztás bemutatásához (15 pontos szempont + védés). *(A 10.4 lépésben ezek is kikerültek a felületről.)*

**Megjegyzés:** a meglévő adatbázisban a `done` oszlop megmaradt (a `CREATE TABLE IF NOT EXISTS` egy létező táblát nem módosít), de már semmi nem használja; friss telepítésnél nem is jön létre.

**Közben talált hiba a `deploy.ps1`-ben (javítva):** a szkript csak a replikaszámot nézte (`2/2`). **Rolling update közben** ez már stimmelhet, miközben a régi konténerek cseréje még tart. Most a service-ek frissítési állapotát (`UpdateStatus`: `updating` → `completed`) is megvárja.
*Tanulság a védésre:* a `docker service ls` `2/2`-je nem jelenti, hogy a frissítés kész. A valódi állapotot a `docker service ps <service>` mutatja (a régi taskok `Shutdown`, az újak `Running`).

### 10.4 Még kisebb felület: csak űrlap + lista ✅ (2026-12-10)
**Döntés:** a „melyik replika válaszolt” sáv és a „Terheléselosztás teszt” doboz is kikerült a felületről. A felület most csak **űrlap + lista**: `index.html` 44 → 26 sor, `app.js` 95 → 64 sor, `style.css` 66 → 58 sor.

**Miért nem veszett el semmi a pontozásból:**
- A kötelező funkció (adat rögzítése és visszaolvasása) a felvétel + lista.
- A skálázás és a terheléselosztás igazolása a **`test-scale.ps1`** szkript dolga: az `X-Served-By` fejlécet számolja (az `/api/info` végpontot hívja). A feladatkiírás parancsokkal/kimenettel kéri a teszteket, nem gombbal.
- A replika neve a listában is látszik: minden feladatnál „létrehozta: <API-replika>”.
- A backend **nem változott** (az `X-Served-By`, `X-Web-Host` fejlécek és az `/api/info` maradtak, a tesztek ezekre épülnek) → csak a **web** image-et kellett újraépíteni.

**Élesítés (helyben, mert a Hubra még nem töltöttünk fel):**
```powershell
docker build -t karmacsi/todo-web:1.0.0 ./frontend    # ugyanaz a tag, mert az 1.0.0 még sehol nincs kiadva
docker service update --force projekt_web             # a Swarm újra létrehozza a web taskokat → az új image-ből indulnak
```
*Elv:* ugyanazzal a taggel a `stack deploy` nem látna változást (a service leírása ugyanaz), ezért itt a `--force` kényszeríti ki a taskok cseréjét. **Kiadott verziónál ezt nem így csináljuk**, hanem új verziószámmal (lásd a fájltérkép 5. fejezetét).
Ellenőrizve: rolling update `completed`, a böngészőben a lista betöltődik, egy új feladat felvétele működik (#4), konzolhiba nincs.

### 10.5 Feltöltés ✅ (2026-12-10, kézzel)
Az image-ek már a gépen voltak (pont azok, amik futnak), ezért nem kellett újraépíteni, csak feltölteni:
```powershell
docker image ls "karmacsi/*"               # mit töltök fel: todo-api:1.0.0 (~215 MB), todo-web:1.0.0 (~72 MB)
docker push karmacsi/todo-api:1.0.0
docker push karmacsi/todo-web:1.0.0
```
- A push kimenetében a `Mounted from library/python` / `library/nginx` (vagy `Layer already exists`) sorok azt jelentik, hogy az alap-image rétegeit **nem kellett feltölteni**, mert a Hubon már megvannak. Csak a saját rétegeink mentek fel (`Pushed`).
- Eredmény: a hub.docker.com-on két **Public** repó: `karmacsi/todo-api`, `karmacsi/todo-web`, mindkettőben az `1.0.0` tag.
- Ellenőrizve: a Hubon lévő digest megegyezik a helyi image-ével (`todo-api` → `sha256:883f09e0…`, `todo-web` → `sha256:98cedefd…`).
- A szkriptes megfelelő: `.\scripts\build.ps1 -Push` (ez buildel is, és utána feltölt).

### 10.6 Újratelepítés a Hubról ✅ (2026-12-10, kézzel)
```powershell
docker stack deploy -c stack.yml projekt   # vagy .\scripts\deploy.ps1
docker service ps projekt_api              # új taskok Running, a régiek Shutdown
docker service inspect projekt_api --format "{{.Spec.TaskTemplate.ContainerSpec.Image}}"
```
- **Mi történt?** A `stack deploy` most már elérte a Hubon az image-eket, ezért a service leírásába a tag mellé az **ujjlenyomatot (digest)** is beírta:
  `karmacsi/todo-api:1.0.0@sha256:883f09e0…`, `karmacsi/todo-web:1.0.0@sha256:98cedefd…`.
  A verzió így „szögre van verve”: minden node pontosan ugyanazt az image-et futtatja, akkor is, ha valaki később felülírná az `1.0.0` taget.
- Mivel a leírás megváltozott (tag → tag + digest), a Swarm a web és az api service-en **rolling update**-et csinált: egyesével (`parallelism: 1`), előbb az újat indítva (`start-first`), a régit csak utána leállítva → **nem volt kiesés**. A db leírása nem változott (a `postgres` image-et a Swarm már korábban is a Hubról, digesttel húzta), ezért azt nem cserélte.
- A kiírt `Updating service …` sort a `stack deploy` minden service-nél kiírja, akkor is, ha nincs változás.
- A `docker service ps` „munkanaplóban” végigkövethető a nap: `exit (255)` = a gép kikapcsolásakor halt meg; `exit (137)` = kézzel töröltük (hibatűrési próba); `Shutdown` = a rolling update cserélte le; a legrégebbi sorokban még a régi `local/todo-api` név látszik (mielőtt a `karmacsi/...` nevekre álltunk át).
- Ellenőrizve: mindhárom service `UpdateStatus` = `completed`, 2/2 + 1/1 + 2/2, az app válaszol.

**Ha rákérdeznek:**
- *Honnan tudod, hogy a Hubról fut?* – `docker service inspect … ContainerSpec.Image` → a tag mellett ott a Hubon lévő digest (`@sha256:…`).
- *Mi a különbség a tag és a digest között?* – A tag (`1.0.0`) egy címke, amit át lehet rakni egy másik image-re; a digest az image tartalmának ujjlenyomata, az nem változhat.

**Az elv:**
- **Registry** = image-tároló (Docker Hub, GHCR). A Swarm node-ok innen húzzák le az image-et → minden node **ugyanazt a verziót** futtatja.
- Az image neve `<felhasználó>/<repo>:<tag>` → a push automatikusan létrehozza a repót.
- Publikus repó: nincs benne titok (a jelszó secretben van), és az oktató is le tudja húzni.

**Ha rákérdeznek:**
- *Miért kell registry, ha a gépeden már ott az image?* – Mert a `stack deploy` nem buildel, és több node esetén minden node-nak le kell tudnia húzni ugyanazt az image-et. A registry a közös forrás.
- *Mi a különbség a `docker build`, `push`, `pull` között?* – build: Dockerfile → image a saját gépen; push: saját gép → registry; pull: registry → node.

---

## 11. lépés – Nyilvános elérés: Cloudflare Quick Tunnel ✅ (2026-12-10)

```powershell
winget install --id Cloudflare.cloudflared      # egyszer; utána ÚJ PowerShell ablak kell!
cloudflared --version                           # 2026.12.0
cloudflared tunnel --url http://localhost:8080  # = .\scripts\tunnel.ps1
```

**Ami történt:**
- A telepítés után ugyanabban az ablakban a `cloudflared` „nem ismert parancs” volt. **Ok:** a PowerShell csak induláskor olvassa be a `PATH`-t (hol keressen programokat); a telepítő hozzáadta a `C:\Program Files (x86)\cloudflared\` mappát, de ezt csak egy **új ablak** látja. (Vészmegoldás: teljes útvonallal, `& "C:\Program Files (x86)\cloudflared\cloudflared.exe" …`.)
- A kapott cím: `https://vice-funny-charleston-performs.trycloudflare.com` (csak ennek a futásnak a címe; minden indításkor új).
- A kimenet fontos sorai: `CONNECTIVITY PRE-CHECKS … PASS` (a gépről **kifelé** eléri a Cloudflare-t), `Registered tunnel connection … location=vie05` (a kapcsolat felépült egy bécsi Cloudflare-szerverrel).
- Ellenőrzés a nyilvános címen: `200 OK`, `Server: cloudflare`, a válaszban ott az `x-web-host` és az `x-served-by` fejléc, ugyanaz a 6 feladat, mint a `localhost:8080`-on.
- **Telefonos próba (mobilnet):** a telefonról felvett „Telefonról” feladat (#8, `létrehozta: f2dfc63beb3b`) a gépen F5 után megjelent → külső hálózatról is működik a teljes lánc: **telefon → Cloudflare → tunnel → localhost:8080 (ingress) → web → api → db.**

**A bemutató napján:**
1. Docker Desktop indítása, „Engine running” → `docker service ls` (2/2, 2/2, 1/1).
2. `cloudflared tunnel --url http://localhost:8080` → **új** cím; ezt kell megadni (és beírni a README-be).
3. Az ablakot nyitva hagyni a bemutató végéig, utána `Ctrl+C`.

**Ha rákérdeznek:**
- *Miért nem kellett portot nyitni a routeren?* – Mert a kapcsolatot a gépem nyitja **kifelé** a Cloudflare felé; a kívülről jövő kérések ezen a már élő kapcsolaton jönnek vissza.
- *Hol fut az alkalmazás?* – Továbbra is a saját gépemen, a Swarmban. A Cloudflare csak átjáró (reverse proxy), konténert nem futtat.
- *Miért változik a cím?* – A Quick Tunnel fiók nélküli, ideiglenes: minden indításkor véletlen címet kap. Állandó címhez Cloudflare-fiók és saját domain kellene (named tunnel), de a feladat ingyenes megoldást kér, ez annak megfelel.

**Az elv:**
- A `cloudflared` a gépedről **kifelé** nyit titkosított kapcsolatot a Cloudflare-hez → **nem kell** routeren portot nyitni, és publikus IP sem kell.
- A Cloudflare ad egy ideiglenes `https://….trycloudflare.com` címet, és az oda érkező kéréseket a tunnelen át a `localhost:8080`-ra (a Swarm ingressre) küldi.
- A TryCloudflare **nem futtatja** a konténereket, csak átjáró. Az URL ideiglenes: a gépnek és a tunnelnek a bemutató alatt futnia kell; a bemutató után le kell állítani.

---

## 12. lépés – GitHub repository és PDF-dokumentáció

### 12.1 GitHub ✅ (2026-12-10)
Repó: **https://github.com/ildikokarmacsi/swarm-feladatkezelo** (Public, ág: `main`).

**Miért kell?** A beadandó része („Git repository: teljes forráskód, Dockerfile-ok, `stack.yml`, konfigurációs minták”, jegyzet P „Beadandók”), a beadásba a repo linkje kerül. A **Docker Hubon a kész image-ek** vannak (a torta), a **GitHubon a forrás** (a recept): Dockerfile-ok, `stack.yml`, szkriptek, README. A `stack.yml` egyik image-ben sincs benne, enélkül más nem tudná elindítani a rendszert → a repó teszi **reprodukálhatóvá** a telepítést. Bónusz: mentés és verziótörténet.

**Adatvédelem – melyik e-mail cím kerül a commitokba?** A Git minden commitra ráírja a szerző nevét és e-mail címét, és ez a GitHubon **nyilvános**. A gépen globálisan a munkahelyi cím volt beállítva, ezért:
1. GitHub → Settings → Emails: **Keep my email addresses private** = On (+ **Block command line pushes that expose my email** = On; ez csak a fiókban szereplő címeket védi).
2. A projektben (csak itt, `--global` nélkül!) a GitHub által adott rejtett cím: `git config user.email "360576393+ildikokarmacsi@users.noreply.github.com"`.
   A `noreply` cím egyszerre **rejti a postafiókot**, és a GitHub mégis a fiókhoz köti a commitot (profilkép, felhasználónév látszik). A gép többi projektje nem változott.

**A parancsok (egyszer kell):**
```powershell
git init                                   # a mappa Git-repó lesz (rejtett .git mappa)
git config user.email "…noreply…"          # csak erre a projektre
git status                                 # piros: „Untracked files” – a Git látja, de még nem követi
git add .                                  # minden kijelölése a pillanatképhez (a .gitignore-ban lévőket kihagyja)
git status                                 # zöld: „Changes to be committed” – 22 fájl, titok nincs köztük
git commit -m "Docker Swarm feladatkezelő: web + api + db stack, szkriptek, dokumentáció"   # → 79754c3
git branch -M main                         # master → main (a GitHub ezt várja)
git remote add origin https://github.com/ildikokarmacsi/swarm-feladatkezelo.git   # hova töltsön fel
git push -u origin main                    # feltöltés; -u: legközelebb elég a „git push”
```
- A `LF will be replaced by CRLF` figyelmeztetések a sorvégekről szólnak (Linux: LF, Windows: CRLF), nem hibák.
- Ellenőrizve: a repó publikus, az első commit (`79754c3`) szerzője a noreply cím, és a GitHub az `ildikokarmacsi` fiókhoz kötötte.

**Később minden módosításnál (pl. a védésen):**
```powershell
git add .
git commit -m "rövid leírás, mi változott"
git push
```

**Ha rákérdeznek:**
- *Mi a különbség a Git és a GitHub között?* – A Git a gépen futó verziókezelő (pillanatképek = commitok); a GitHub a felhőbeli tárhely, ahova ezeket feltöltjük (push).
- *Mi a különbség a GitHub és a Docker Hub között?* – GitHub: forráskód (a recept); Docker Hub: kész image-ek (a torta).
- *Van titok a repóban?* – Nincs: a DB-jelszó Docker secretben van, a `.gitignore` kizárja a `secrets/` mappát és az `.env`-et, és a commitokban sem a valódi e-mail cím szerepel.

### 12.2 PDF-dokumentáció ✅ (2026-12-10)
Fájlok: [dokumentacio.pdf](dokumentacio.pdf) (6 oldal, ezt kell beadni) és ugyanez HTML-ben: [dokumentacio.html](dokumentacio.html) (képernyőn kényelmesebb; a képek a `docs/img/` mappában).

**Miért kell?** A kiírás „Beadandók” része: „rövid PDF dokumentáció: architektúra, service-ek szerepe, telepítés, teszteredmények, képernyőképek/parancskimenetek” (a „Dokumentáció és bemutató” 15 pont része).

**Tartalom:** 1. összefoglaló + követelmény → megvalósítás táblázat · 2. architektúraábra, service-táblázat, egy kérés útja · 3. hálózat, adattárolás, biztonság (friss ellenőrző kimenetekkel: a `web` nem látja a `db`-t, a `db` nem jut ki az internetre, az 5000/5432 kívülről nem érhető el, a jelszó csak fájlként van a konténerben) · 4. image-ek és telepítés (digest) · 5. a 4+1 teszt a mai valódi kimenetekkel · 6. képernyőképek · 7. ismert korlátozások.

**Hogyan készült?** A PDF a `dokumentacio.html`-ből készült, böngészős „nyomtatással” (headless Edge, `--print-to-pdf`). Ha a HTML-t módosítod (pl. a bemutató napján új tunnel-cím), a PDF-et újra kell generálni: Edge-ben megnyitod a HTML-t → Ctrl+P → „Mentés PDF-ként”, a „Fejlécek és láblécek” kikapcsolva.

### 12.3 Bemutató diák ✅ (2026-12-10)
Interaktív diavetítés a védésre (19 dia): [Swarm projekt bemutató](https://claude.ai/artifact/3BszA7aDBCH8uMmiwRsLYi) (privát, csak bejelentkezve látszik).
- **Hogyan használd:** a „Present” gombbal teljes képernyő; nyilakkal vagy kattintással léptetsz. Az architektúra, az „Egy kérés útja” és a hibatűrés dián kattintásra jönnek elő a részek.
- **Előadói jegyzet:** minden dián ott van, mit érdemes mondani (a szerkesztőben a dia alatt, Present módban az előadói nézetben).
- **Mentés:** Share › Export alatt letölthető PDF-ként, PowerPointként vagy önálló weboldalként.
- A diák tartalma a [dokumentacio.html](dokumentacio.html)-ből készült; ha ott valami változik (pl. új tunnel-cím), a diákon is át kell írni.

---

## 13. lépés – Próbamódosítás: verzióváltás 1.0.1-re és vissza ✅ (2026-12-10)

**Miért?** A védésen kérhetnek egy kis módosítást, élesítve. Ez a gyakorlás a teljes utat bejárja: kód → image → registry → `stack.yml` → rolling update, majd a visszaállást.

| # | Lépés | Parancs / művelet | Mi történt |
|---|---|---|---|
| 1 | Kód módosítása | `frontend/site/index.html` 11. sor → `<h1>Feladatkezelő 1.0.1</h1>` (VS Code) | Csak a fájl változott, a futó konténerek még a régi image-ből futnak. |
| 2 | Új image | `docker build -t karmacsi/todo-web:1.0.1 ./frontend` | 1,2 s: `CACHED [2/3] COPY nginx.conf`, csak a `[3/3] COPY site/` réteg épült újra. |
| 3 | Feltöltés | `docker push karmacsi/todo-web:1.0.1` | Szinte minden réteg `Layer already exists`, csak az új ment fel. Digest `sha256:c83450fe…` = a build `manifest list` digestje. A böngészőben ekkor még **nincs** változás. |
| 4 | `stack.yml` | 16. sor → `image: karmacsi/todo-web:1.0.1` (az api 48. sora marad `1.0.0`) | Ez még csak a fájl; a Swarm továbbra is az 1.0.0-t futtatja. |
| 5 | Telepítés | `docker stack deploy -c stack.yml projekt`, majd többször `docker service ps projekt_web` | Rolling update: az új 1.0.1-es task előbb indult (Running 51 s), a régi csak ~4 s-mal később állt le (Shutdown 47 s) → **start-first**; egyszerre 1 replika. A service: `todo-web:1.0.1@sha256:c83450fe…`, `update completed`; az api és a db nem indult újra. Főoldal: `<h1>Feladatkezelő 1.0.1</h1>`. |
| 6 | Visszaállás | `docker service rollback projekt_web` | `rollback: manually requested rollback` → `converged`; újra `1.0.0@sha256:98cedefd…`, állapot `rollback_completed`, főoldal: „Feladatkezelő”. |
| 7 | Fájlok vissza | `git restore stack.yml frontend/site/index.html` → `git status`: `working tree clean` | A fájlok újra a GitHubon lévő 1.0.0-s állapotban vannak, a futó rendszerrel egyezően. |

**Elvek (ha rákérdeznek):**
- **Image ≠ futó rendszer.** A build és a push után élesben semmi nem változik. A Swarm azt futtatja, ami a `stack.yml`-ben áll (kívánt állapot); a változást a fájl átírása + `stack deploy` indítja.
- **Miért új verziószám?** Így egyértelmű, mi fut, és bármikor vissza lehet állni. A Swarm a digestet is rögzíti.
- **Leállás nélkül:** `order: start-first` + `parallelism: 1` + healthcheck → mindig fut legalább egy egészséges web-replika. Ha az új nem lesz egészséges: `failure_action: rollback`.
- **`rollback` vs. `stack.yml`:** a `docker service rollback` gyors vészvisszaállás a service előző beállítására, de csak a futó állapotot írja át. Az igazságforrás a `stack.yml`, ezért azt is vissza kell állítani, különben a következő `stack deploy` újra az 1.0.1-et telepítené.
- **Böngésző-gyorsítótár:** az nginx `Cache-Control: no-cache`-t küld (10.2), így sima frissítés is elég; a Ctrl+F5 csak biztosíték.
- Az `1.0.1` tag a Docker Hubon megmaradt; nem zavar, a stack nem használja.

**A védésen:**
- Használj **új számot (`1.0.2`)**, mert az `1.0.1` a Hubon már foglalt (ugyanazzal a taggel felülírnád a mostani próbát).
- A 2–3. lépés egyben: `.\scripts\build.ps1 -Only web -Version 1.0.2 -Push`.
- A végén döntsd el: vagy visszaállsz (6–7. lépés), vagy megtartod az új verziót. Ha megtartod, a `stack.yml`-t és az `index.html`-t commitold, és a dokumentációban is írd át a verziót.

---

## Parancs-puska

| Cél | Parancs |
|---|---|
| Swarm indítása | `docker swarm init` |
| Node-ok | `docker node ls` |
| Telepítés / frissítés | `docker stack deploy -c stack.yml projekt` |
| Service-ek és replikák | `docker stack services projekt` vagy `docker service ls` |
| Taskok (hol, milyen állapotban) | `docker stack ps projekt` / `docker service ps projekt_api` |
| Skálázás | `docker service scale projekt_api=3` |
| Logok | `docker service logs -f projekt_api` |
| Konténer-újralétrehozás | `docker service update --force projekt_db` |
| Secretek | `docker secret ls` / `docker secret create db_password <fájl>` |
| Hálózatok, volume-ok | `docker network ls` / `docker volume ls` |
| Leállítás | `docker stack rm projekt` (a volume és a secret megmarad) |
| Változások feltöltése GitHubra | `git add .` → `git commit -m "…"` → `git push` |
| Verzióváltás (web) | `docker build -t karmacsi/todo-web:<új> ./frontend` → `docker push …` → `stack.yml` átírása → `docker stack deploy -c stack.yml projekt` |
| Visszaállás az előző service-beállításra | `docker service rollback projekt_web` |
| Fájlok vissza az utolsó commitra | `git restore <fájl>` |

## Pontozás → mivel teljesítjük

| Szempont (pont) | Mivel |
|---|---|
| Működő alkalmazás, 3 különböző service (20) | web + api + db, feladat felvétele és visszaolvasása a felületen |
| Dockerfile, image-ek, reprodukálható telepítés (25) | 2 saját Dockerfile, rögzített verziók, `build.ps1` + `deploy.ps1`, Docker Hub |
| Hálózat, adattárolás, biztonság (15) | 2 overlay (1 internal), volume, secret, nem-root user, csak 8080 publikált |
| Skálázás, helyreállás, tesztek (15) | 4 tesztszkript, mért eredményekkel (9. lépés) |
| Nyilvános elérés (10) | Cloudflare Quick Tunnel (11. lépés) |
| Dokumentáció és bemutató (15) | README, ez a napló, PDF, élő demó |

## Védési forgatókönyv (~5 perc)

1. Felület megnyitása a nyilvános URL-en (mobilról) → feladat felvétele.
2. `docker stack services projekt` → 3 service, replikaszámok, csak a 8080 publikált.
3. `stack.yml` gyors bemutatása: hálózatok, volume, secret, healthcheck, deploy.
4. Skálázás 3-ra: `.\scripts\test-scale.ps1` → a kérések a 3 API-replika között oszlanak el (pl. 10–10–10).
5. Egy API-konténer kilövése → `docker service ps` → új task.
6. DB-konténer újralétrehozása → az adat megmaradt.
7. Ha módosítást kérnek: verzióváltás új számmal, rolling update, szükség esetén rollback (13. lépés).
