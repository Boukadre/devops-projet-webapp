import psycopg
import pytest
from fastapi.testclient import TestClient

from app.main import app, get_store


class FakeStore:
    def __init__(self, up: bool = True) -> None:
        self.up = up
        self.items: list[dict] = []

    def ping(self) -> bool:
        return self.up

    def list_items(self) -> list[dict]:
        if not self.up:
            raise psycopg.OperationalError("base arretee")
        return list(self.items)

    def add_item(self, name: str) -> dict:
        if not self.up:
            raise psycopg.OperationalError("base arretee")
        item = {"id": len(self.items) + 1, "name": name}
        self.items.append(item)
        return item


@pytest.fixture
def store():
    fake = FakeStore()
    app.dependency_overrides[get_store] = lambda: fake
    yield fake
    app.dependency_overrides.clear()


def test_health_ne_depend_pas_de_la_base():
    assert TestClient(app).get("/health").json() == {"status": "ok"}


def test_info_expose_version_environnement_et_base(store, monkeypatch):
    monkeypatch.setenv("APP_ENV", "prod")
    monkeypatch.setenv("APP_VERSION", "2.0.0")
    body = TestClient(app).get("/info").json()
    assert body == {"version": "2.0.0", "environment": "prod", "database": "up"}


def test_info_signale_une_base_arretee(store):
    store.up = False
    assert TestClient(app).get("/info").json()["database"] == "down"


def test_creer_puis_lister_un_item(store):
    client = TestClient(app)
    created = client.post("/items", json={"name": "premier"})
    assert created.status_code == 201
    assert created.json() == {"id": 1, "name": "premier"}
    assert client.get("/items").json() == [{"id": 1, "name": "premier"}]


def test_nom_vide_refuse(store):
    assert TestClient(app).post("/items", json={"name": ""}).status_code == 422


def test_base_arretee_renvoie_503_sans_fuite_de_detail(store):
    store.up = False
    response = TestClient(app).get("/items")
    assert response.status_code == 503
    assert "arretee" not in response.text
