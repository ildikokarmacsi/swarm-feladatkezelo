# Fájltérkép és módosítási útmutató

> Hol van a gépeden melyik fájl, mit csinál, és **hogyan teljesíts egy módosítási kérést a védésen** (pl. „írd át a frontenden X-et”).
> Az előzményekhez és az elvekhez lásd: [LEPESROL_LEPESRE.md](LEPESROL_LEPESRE.md).

---

## 1. Hol van a projekt?

```
C:\Users\Karmacsi_Ildi\Documents\adattudomány msc\felev_1\felho_alapu_arch\swarm-feladatkezelo
```

A fájlok sima szövegfájlok, bármilyen szövegszerkesztővel megnyithatók (VS Code, Jegyzettömb).
A parancsokat **ebben a mappában** nyitott PowerShellből kell futtatni:

```powershell
cd "C:\Users\Karmacsi_Ildi\Documents\adattudomány msc\felev_1\felho_alapu_arch\swarm-feladatkezelo"
```

---

## 2. A legfontosabb elv: két külön „világ”

```
 A TE MAPPÁD (forrás)          DOCKER BELSEJE                      DOCKER HUB (internet)
 ─────────────────────         ──────────────────────────────      ─────────────────────
 frontend/site/index.html ─┐
 frontend/nginx.conf       ├─ docker build ─►  IMAGE  ── docker push ──►  karmacsi/todo-web:1.0.0
 frontend/Dockerfile      ─┘                (fagyasztott                         │
                                              pillanatkép)                       │
 stack.yml ──────────── docker stack deploy ──► SERVICE ◄── letölti (pull) ──────┘
                                                  │
                                                  └─► TASK-ok = futó KONTÉNEREK (web.1, web.2, …)
```

- Az **image egy lefagyasztott pillanatkép** a fájljaidról, abból a pillanatból, amikor a `docker build` lefutott.
- **Ha a mappában átírsz egy fájlt, a futó alkalmazás NEM változik.** Olyan, mint egy recept és a kész sütemény: ha átírod a receptet, újra meg kell sütni.
- Tehát minden kódmódosítás után: **build (új verzió) → push → deploy**. A részleteket lásd az 5. pontban.

### Hol látod a „Docker-világot”?

| Mit | Docker Desktopban | Parancssorból |
|---|---|---|
| Image-ek | **Images** fül | `docker image ls` |
| Futó konténerek (pl. `projekt_web.1.xxxx`) | **Containers** fül | `docker ps` |
| Adatbázis-volume (`projekt_db-data`) | **Volumes** fül | `docker volume ls` |
| Service-ek, replikák | *(nincs külön fül)* | `docker service ls` |
| Secret | *(nincs)* – tartalma sehol nem olvasható vissza | `docker secret ls` |

---

## 3. Fájlok egyenként

```
swarm-feladatkezelo/
├── frontend/                 ── a "web" service image-e ──────────────────────────
│   ├── site/
│   │   ├── index.html        AMIT LÁTSZ: az oldal szerkezete, szövegei, gombjai
│   │   ├── style.css         HOGYAN NÉZ KI: színek, méretek, elrendezés
│   │   └── app.js            MIT CSINÁL: gombok működése, API-hívások, lista kirajzolása
│   ├── nginx.conf            a webszerver beállítása: port, /api továbbítás az API felé
│   └── Dockerfile            recept: nginx + nginx.conf + site/ → todo-web image
├── backend/                  ── az "api" service image-e ──────────────────────────
│   ├── app.py                a REST API: végpontok, SQL, adatbázis-kapcsolat
│   ├── requirements.txt      Python-csomagok rögzített verzióval
│   ├── Dockerfile            recept: Python + csomagok + app.py → todo-api image
│   └── .dockerignore         ami NEM kerül be az image-be
├── stack.yml                 A KARMESTER: melyik image, hány replika, port, hálózat, volume, secret
├── scripts/                  kényelmi PowerShell szkriptek (a docker parancsokat hívják)
├── docs/                     napló, ez a fájl, képernyőképek
├── README.md                 a repository leírása (ezt látja először az oktató)
└── .gitignore                ami NEM kerülhet fel GitHubra (titkok)
```

### frontend/site/index.html – az oldal szerkezete
| Sor | Mi van ott |
|---|---|
A felület szándékosan csak **űrlap + lista** (26 sor HTML, 64 sor JS, 58 sor CSS).

| Sor | Mi van ott |
|---|---|
| 6 | `<title>` – a böngészőfül felirata |
| 11 | `<h1>Feladatkezelő</h1>` – a főcím |
| 12 | az alcím (`Docker Swarm demó · …`) |
| 15–18 | az új feladat űrlapja (16: beviteli mező `maxlength="200"`, 17: „Hozzáadás” gomb) |
| 20 | a feladatlista helye (`<ul id="task-list">`) – az `app.js` tölti fel |
| 21 | „Még nincs feladat…” – üres lista esetén látszik |

### frontend/site/style.css – a kinézet
| Sor | Mi van ott |
|---|---|
| 2–10 | **színváltozók** egy helyen (`--accent` = a kék gombszín, 7. sor) |
| többi | betűtípus, kártya, űrlap, gomb, lista (minimál stílus, sötét mód nincs) |

### frontend/site/app.js – a működés
| Sor | Függvény | Mit csinál |
|---|---|---|
| 5 | `showError` | hibaüzenet kiírása az űrlap alá (pl. üres cím, nem elérhető DB) |
| 11 | `api(...)` | **minden** backend-hívás ezen megy át (`fetch`) |
| 24 | `renderTasks` | kirajzolja a feladatlistát (cím + „#id · idő · létrehozta: <API-replika>”) |
| 41 | `loadTasks` | lekéri a listát (`GET /api/tasks`) és kirajzolja |
| 50 | űrlap `submit` | új feladat (`POST /api/tasks`), majd a lista újratöltése |
| 64 | indulás | a lista betöltése |

> A „létrehozta” annak az **API-replikának** a neve (hostname = konténer-ID), amelyik a feladatot az adatbázisba írta. Ha több feladatot veszel fel, más-más nevek jelenhetnek meg: ez a terheléselosztás nyoma a felületen.

### frontend/nginx.conf – a webszerver
| Sor | Mi van ott |
|---|---|
| 2 | `listen 8080` – a konténeren belüli port |
| 15 | `resolver 127.0.0.11` – a Swarm belső DNS-e |
| 24–26 | `location /api/` → `proxy_pass http://api:5000` – továbbítás az API service-nek **név alapján** |
| 37– | `location /` – a statikus fájlok (`site/`) kiszolgálása, böngésző-cache nélkül |

### backend/app.py – az API
| Sor | Mi van ott |
|---|---|
| 18 | `MAX_TITLE_LEN = 200` – a cím maximális hossza |
| 33 | `DB_CONNINFO` – adatbázis elérése: `host=db` (service-név!), jelszó a secretből |
| 47–56 | `init_db` – várakozás a DB-re + `CREATE TABLE tasks` (a tábla szerkezete: id, title, created_at, created_by) |
| 85–87 | minden válaszba `X-Served-By: <hostname>` |
| 98 / 104 / 112 | `/api/health` (healthcheck) / `/api/ready` (eléri-e a DB-t) / `/api/info` (hostname, verzió – a `test-scale.ps1` ezt hívja) |
| 117 / 124 | `GET` / `POST /api/tasks` – listázás (legújabb elöl) / létrehozás (itt a validáció is) |

### stack.yml – a karmester
| Sor | Mi van ott |
|---|---|
| 15–16 | `web:` service, `image: karmacsi/todo-web:1.0.0` ← **verzióváltásnál ezt írod át** |
| 19 | `published: 8080` – a kívülről elérhető port |
| 31 | `replicas: 2` (web) |
| 47–48 | `api:` service, `image: karmacsi/todo-api:1.0.0` |
| 68 | `replicas: 2` (api) |
| 86–87 | `db:` service, `postgres:16.6-alpine` |
| 117– | hálózatok, volume, secret |

### scripts/ – mit hív valójában
| Szkript | A mögötte lévő docker parancsok |
|---|---|
| `build.ps1` | `docker build -t karmacsi/todo-web:<verzió> ./frontend` (+ api), `-Push` esetén `docker push …` |
| `deploy.ps1` | `docker secret create db_password …` (ha még nincs) + `docker stack deploy -c stack.yml projekt` |
| `test-*.ps1` | `docker service scale`, `docker kill`, `docker service update --force`, HTTP-kérések |
| `tunnel.ps1` | `cloudflared tunnel --url http://localhost:8080` |

> A védésen a szkriptek helyett a **mögöttük lévő parancsokat** is be tudod írni kézzel – érdemes tudni őket.

---

## 4. Egy kattintás útja a fájlokon át („Hozzáadás” gomb)

1. A böngésző betölti az oldalt → **nginx.conf** `location /` kiszolgálja az **index.html**, **style.css**, **app.js** fájlt.
2. Beírod a feladatot, „Hozzáadás” → **app.js** (50. sor) → `POST /api/tasks`.
3. A kérés ugyanarra a címre megy → **nginx.conf** `location /api/` (24. sor) → `http://api:5000` → a Swarm DNS a VIP-re oldja fel → **egy** API-replika kapja meg.
4. **app.py** `@app.post("/api/tasks")` (124. sor) → ellenőrzi a címet → `INSERT INTO tasks …` → a **db** service-be (`host=db`).
5. Válasz (JSON + `X-Served-By` fejléc) → **app.js** újratölti a listát (`GET /api/tasks`) → `renderTasks` kirajzolja.

---

## 5. MÓDOSÍTÁS A VÉDÉSEN – a menet (ezt kell tudni!)

**Példa:** „Írd át a főcímet *Feladatkezelő 2.0*-ra.”

```powershell
# 1. Fájl átírása
#    frontend/site/index.html, 11. sor:  <h1>Feladatkezelő 2.0</h1>

# 2. Új image ÚJ verziószámmal, feltöltés Docker Hubra (csak a web, mert csak a frontend változott)
.\scripts\build.ps1 -Only web -Version 1.0.1 -Push
#    = docker build -t karmacsi/todo-web:1.0.1 ./frontend
#      docker push karmacsi/todo-web:1.0.1

# 3. stack.yml, 16. sor:  image: karmacsi/todo-web:1.0.1

# 4. Telepítés – a Swarm észreveszi, hogy csak a web változott, és csak azt frissíti
docker stack deploy -c stack.yml projekt

# 5. Ellenőrzés
docker service ps projekt_web        # a régi taskok Shutdown, az újak Running, image: …:1.0.1
#    + böngészőben frissítés (F5)
```

### Miért így? (ezt kérdezhetik)
- **Miért új verziószám (1.0.1), és miért nem írom felül az 1.0.0-t?** Ha a tag ugyanaz marad, a service leírása nem változik, ezért a Swarm nem feltétlenül veszi észre, hogy frissíteni kell. Ráadásul a régi verzió elveszne, és nem tudnál visszaállni. A rögzített, változó verziószám **reprodukálható és visszagörgethető**.
- **Mi történik a 4. lépésben?** **Rolling update**: a `stack.yml`-ben `order: start-first` és `parallelism: 1` van → a Swarm egyesével cseréli a web replikákat: elindít egy újat, megvárja, amíg egészséges (healthcheck), és csak utána állítja le a régit. Így **nincs kiesés**. Az `api` és a `db` érintetlen marad, mert az ő leírásuk nem változott.
- **Mi van, ha elrontottam?** Az új verzió hibás → `failure_action: rollback` automatikusan visszaáll. Kézzel: `docker service rollback projekt_web` (és a `stack.yml`-ben is írd vissza a verziót).
- **Miért a `stack.yml`-t írom át, és nem csak `docker service update --image …`-et futtatok?** Az is működik, de akkor a `stack.yml` nem a valóságot mutatná, és a következő `stack deploy` visszaállítaná a régit. A `stack.yml` az **egyetlen igazságforrás**.

### Melyik image-et kell újraépíteni?

| Ha ebben a mappában változott valami… | …akkor ezt kell újraépíteni | Verzió átírása a stack.yml-ben |
|---|---|---|
| `frontend/` (html, css, js, nginx.conf) | `-Only web` | 16. sor |
| `backend/` (app.py, requirements.txt) | `-Only api` | 48. sor (+ 55. sor `APP_VERSION`) |
| csak a `stack.yml` (replika, port, limit…) | **semmit** | – csak `docker stack deploy` |

---

## 6. Gyakori módosítási kérések – hova nyúlj?

| A tanár azt kéri, hogy… | Fájl (sor) | Mit írj | Image |
|---|---|---|---|
| a cím / alcím legyen más | `index.html` (11, 12; fül: 6) | a szöveget | web |
| a gomb felirata legyen más | `index.html` (17) | `Hozzáadás` → … | web |
| a gombok legyenek zöldek | `style.css` (7) | `--accent: #1a7f37;` | web |
| írja ki, hány feladat van | `index.html` + `app.js` `renderTasks` (24) | új elem a 19. sor után, pl. `<p id="count"></p>`, és `renderTasks`-ban: `$("#count").textContent = tasks.length + " feladat";` | web |
| ne írja ki, melyik replika hozta létre | `app.js` `renderTasks` (34) | a ``· létrehozta: ${task.created_by}`` részt töröld | web |
| a lista a legrégebbivel kezdődjön | `app.py` `list_tasks` (117 után) | `ORDER BY id DESC` → `ORDER BY id ASC` | api |
| a cím legfeljebb 100 karakter legyen | `index.html` (16: `maxlength`) **és** `app.py` (18: `MAX_TITLE_LEN`) | `200` → `100` mindkét helyen | web + api |
| legyen 3 web replika | `stack.yml` (31) | `replicas: 3` | nincs, csak deploy |
| más porton legyen elérhető | `stack.yml` (19) | `published: 8081` | nincs, csak deploy (+ a tunnel is `8081`-re!) |
| legyen új mező (pl. határidő) | `index.html`, `app.js`, `app.py` + **adatbázis** | lásd lent | web + api |

**Miért kell a 100 karakteres korlát a backendben is?** A frontend-ellenőrzés csak kényelmi funkció, a böngésző megkerülhető (pl. közvetlen API-hívással). A valódi ellenőrzés mindig a backendben van.

**Új mező (haladó):** a `CREATE TABLE IF NOT EXISTS` egy **már létező** táblát nem módosít, ezért a meglévő adatbázisban új oszlop kell:
`ALTER TABLE tasks ADD COLUMN IF NOT EXISTS deadline DATE;` (az `init_db`-be), majd az `INSERT`-be, a `serialize`-ba, az űrlapba és a `renderTasks`-ba is fel kell venni.

---

## 7. Ellenőrzőlista módosítás után

- [ ] A fájlt elmentettem.
- [ ] `build.ps1 -Only <web|api> -Version <ÚJ> -Push` hiba nélkül lefutott.
- [ ] A `stack.yml`-ben átírtam a verziót.
- [ ] `docker stack deploy -c stack.yml projekt`
- [ ] `docker service ps projekt_web` → az új verzió fut, a régi `Shutdown`.
- [ ] A böngészőben frissítés után látszik a változás.
- [ ] (Ha GitHubra is kell) `git add`, `git commit`, `git push`.
