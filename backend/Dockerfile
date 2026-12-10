# Feladatkezelő API – saját image
# Rögzített alap-image verzió (nem :latest) a reprodukálható buildért.
FROM python:3.12.8-slim-bookworm

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

# Előbb csak a függőségek → a réteg cache-elődik, ha csak a kód változik.
COPY requirements.txt .
RUN pip install -r requirements.txt

COPY app.py .

# Ne rootként fusson az alkalmazás.
RUN useradd --uid 10001 --no-create-home appuser
USER appuser

EXPOSE 5000

# Liveness ellenőrzés (curl nincs a slim image-ben, ezért Pythonnal).
HEALTHCHECK --interval=10s --timeout=3s --start-period=30s --retries=3 \
    CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:5000/api/health', timeout=2).status == 200 else 1)"

# --preload: az init_db() konténerenként egyszer fut, nem workerenként.
CMD ["gunicorn", "--bind", "0.0.0.0:5000", "--workers", "2", "--preload", "--access-logfile", "-", "app:app"]
