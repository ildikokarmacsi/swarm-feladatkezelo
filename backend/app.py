"""Feladatkezelő REST API – Flask + PostgreSQL.

Minden válasz `X-Served-By` fejlécben visszaküldi a konténer hostname-jét,
így a frontenden látszik, melyik Swarm-replika szolgálta ki a kérést
(terheléselosztás és skálázás bemutatásához).
"""
import logging
import os
import socket
import time

import psycopg
from flask import Flask, jsonify, request
from psycopg.rows import dict_row

HOSTNAME = socket.gethostname()
APP_VERSION = os.getenv("APP_VERSION", "dev")
MAX_TITLE_LEN = 200

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s [api] %(message)s")
log = logging.getLogger("api")


def read_db_password() -> str:
    """A jelszót Docker secretből olvassuk (DB_PASSWORD_FILE), nem környezeti változóból."""
    path = os.getenv("DB_PASSWORD_FILE")
    if path:
        with open(path, encoding="utf-8") as f:
            return f.read().strip()
    return os.getenv("DB_PASSWORD", "")


DB_CONNINFO = {
    "host": os.getenv("DB_HOST", "db"),  # a Swarm belső DNS-e a service nevét oldja fel
    "port": int(os.getenv("DB_PORT", "5432")),
    "dbname": os.getenv("DB_NAME", "todo"),
    "user": os.getenv("DB_USER", "todo"),
    "password": read_db_password(),
    "connect_timeout": 3,
}


def get_conn() -> psycopg.Connection:
    return psycopg.connect(**DB_CONNINFO, row_factory=dict_row)


def init_db(retries: int = 30, delay: float = 2.0) -> None:
    """Swarmban nincs depends_on, ezért az adatbázisra újrapróbálkozással várunk."""
    for attempt in range(1, retries + 1):
        try:
            with get_conn() as conn:
                # Advisory lock: több replika egyszerre indul, ne versenyezzenek a CREATE TABLE-n.
                conn.execute("SELECT pg_advisory_xact_lock(424242)")
                conn.execute(
                    """
                    CREATE TABLE IF NOT EXISTS tasks (
                        id          SERIAL PRIMARY KEY,
                        title       VARCHAR(200) NOT NULL,
                        created_at  TIMESTAMPTZ  NOT NULL DEFAULT now(),
                        created_by  VARCHAR(64)  NOT NULL
                    )
                    """
                )
            log.info("Adatbázis kész (%s. próbálkozás).", attempt)
            return
        except psycopg.OperationalError as exc:
            log.warning("Adatbázis még nem elérhető (%s/%s): %s", attempt, retries, exc)
            time.sleep(delay)
    raise RuntimeError("Az adatbázis nem érhető el – a konténer kilép, a Swarm újraindítja.")


def serialize(row: dict) -> dict:
    return {
        "id": row["id"],
        "title": row["title"],
        "created_at": row["created_at"].isoformat(),
        "created_by": row["created_by"],
    }


app = Flask(__name__)
init_db()


@app.after_request
def add_served_by(resp):
    resp.headers["X-Served-By"] = HOSTNAME
    resp.headers["Cache-Control"] = "no-store"
    return resp


@app.errorhandler(psycopg.OperationalError)
def db_unavailable(exc):
    log.error("Adatbázis hiba: %s", exc)
    return jsonify(error="Az adatbázis átmenetileg nem érhető el."), 503


@app.get("/api/health")
def health():
    """Liveness: a folyamat él és válaszol (ezt használja a healthcheck)."""
    return jsonify(status="ok", host=HOSTNAME)


@app.get("/api/ready")
def ready():
    """Readiness: az adatbázis is elérhető."""
    with get_conn() as conn:
        conn.execute("SELECT 1")
    return jsonify(status="ready", host=HOSTNAME)


@app.get("/api/info")
def info():
    return jsonify(host=HOSTNAME, version=APP_VERSION)


@app.get("/api/tasks")
def list_tasks():
    with get_conn() as conn:
        rows = conn.execute("SELECT * FROM tasks ORDER BY id DESC").fetchall()
    return jsonify([serialize(r) for r in rows])


@app.post("/api/tasks")
def create_task():
    data = request.get_json(silent=True) or {}
    title = str(data.get("title", "")).strip()
    if not title:
        return jsonify(error="A feladat címe nem lehet üres."), 400
    if len(title) > MAX_TITLE_LEN:
        return jsonify(error=f"A cím legfeljebb {MAX_TITLE_LEN} karakter lehet."), 400
    with get_conn() as conn:
        row = conn.execute(
            "INSERT INTO tasks (title, created_by) VALUES (%s, %s) RETURNING *",
            (title, HOSTNAME),
        ).fetchone()
    log.info("Új feladat #%s", row["id"])
    return jsonify(serialize(row)), 201
