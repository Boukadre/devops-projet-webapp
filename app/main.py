import os

import psycopg
from fastapi import Depends, FastAPI, HTTPException
from pydantic import BaseModel, Field

app = FastAPI(title="devops-projet-webapp")


class ItemIn(BaseModel):
    name: str = Field(min_length=1, max_length=100)


class Store:
    """Acces a PostgreSQL. Remplace par un faux dans les tests."""

    def __init__(self, dsn: str) -> None:
        self.dsn = dsn

    def _connect(self) -> psycopg.Connection:
        return psycopg.connect(self.dsn, connect_timeout=3)

    def ping(self) -> bool:
        try:
            with self._connect() as conn:
                conn.execute("SELECT 1")
            return True
        except psycopg.Error:
            return False

    def list_items(self) -> list[dict]:
        with self._connect() as conn:
            rows = conn.execute("SELECT id, name FROM items ORDER BY id").fetchall()
        return [{"id": row[0], "name": row[1]} for row in rows]

    def add_item(self, name: str) -> dict:
        with self._connect() as conn:
            row = conn.execute(
                "INSERT INTO items (name) VALUES (%s) RETURNING id, name", (name,)
            ).fetchone()
        if row is None:
            raise RuntimeError("insertion sans retour")
        return {"id": row[0], "name": row[1]}


def get_store() -> Store:
    dsn = os.environ.get("DATABASE_URL")
    if not dsn:
        raise HTTPException(status_code=500, detail="configuration manquante")
    return Store(dsn)


@app.get("/health")
def health() -> dict:
    return {"status": "ok"}


@app.get("/info")
def info(store: Store = Depends(get_store)) -> dict:
    return {
        "version": os.environ.get("APP_VERSION", "1.0.0"),
        "environment": os.environ.get("APP_ENV", "dev"),
        "database": "up" if store.ping() else "down",
    }


@app.get("/items")
def list_items(store: Store = Depends(get_store)) -> list[dict]:
    try:
        return store.list_items()
    except psycopg.Error:
        raise HTTPException(status_code=503, detail="base indisponible") from None


@app.post("/items", status_code=201)
def create_item(item: ItemIn, store: Store = Depends(get_store)) -> dict:
    try:
        return store.add_item(item.name)
    except psycopg.Error:
        raise HTTPException(status_code=503, detail="base indisponible") from None
