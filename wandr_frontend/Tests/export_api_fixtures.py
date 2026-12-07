"""Generate real Flask responses for Swift contract tests; only an in-memory DB is used."""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "wandr_backend"))
from app import create_app
from db import db, Badge, Destination
from catalog.importer import import_snapshot, load_snapshot

output = Path(sys.argv[1])
output.mkdir(parents=True, exist_ok=True)
app = create_app({"TESTING": True, "SQLALCHEMY_DATABASE_URI": "sqlite://", "PRESENTATION_MODE": True})
with app.app_context():
    import_snapshot(*load_snapshot())
    db.session.commit()
    client = app.test_client()
    auth = client.post("/demo/start", json={}).get_json()
    headers = {"Authorization": "Bearer " + auth["token"]}

    def get(path):
        response = client.get(path, headers=headers)
        assert response.status_code == 200, (path, response.status_code, response.get_json())
        return response.get_json()

    def save(name, value):
        (output / (name + ".json")).write_text(json.dumps(value))

    save("sync", get("/sync"))
    world = get("/destinations?map=true&zoom=2&per_page=40")
    assert world["total"] > 10000
    assert sum(row["count"] for row in world["map"]["features"]) == world["total"]
    save("world", world)
    save("ithaca", get("/destinations?map=true&zoom=15&bbox=-76.53,42.42,-76.46,42.47"))
    save("dateline", get("/destinations?map=true&zoom=3&bbox=170,-90,-170,90"))
    save("search", get("/destinations?q=tokyo&category=city"))
    feed = get("/feed")
    assert feed["posts"]
    save("feed", feed)
    post = feed["posts"][0]
    post_id = post["id"]
    assert client.put(f"/posts/{post_id}/like", headers=headers).status_code == 200
    assert client.post(f"/posts/{post_id}/comments", headers=headers, json={"text": "A native app comment 🌍"}).status_code == 201
    save("post", get(f"/posts/{post_id}"))
    save("comments", get(f"/posts/{post_id}/comments"))
    # Give a second real account a shared post notification to decode.
    second = client.post("/auth/register", json={"username": "native_contract", "display_name": "Native Test", "password": "fixture-password"}).get_json()
    own = Destination.query.filter_by(name="Ithaca").first()
    response = client.put(f"/visits/{own.id}", headers=headers, json={"sentiment": "good", "notes": "Hello", "audience": "public", "visited_at": "2026-01-01", "mode": "edit", "rank_position": 1, "expected_order": []})
    assert response.status_code == 200, response.get_json()
    own_post = response.get_json()["post_id"]
    assert client.post(f"/posts/{own_post}/shares", headers=headers, json={"recipient_id": second["user"]["id"]}).status_code == 200
    headers = {"Authorization": "Bearer " + second["token"]}
    save("notifications", get("/notifications"))
    for rule, name in [("destination_set", "destination_patch"), ("country_set", "country_patch")]:
        badge = Badge.query.filter_by(rule_type=rule, secret=False).first()
        save(name, get(f"/patches/{badge.id}"))
    secret = Badge.query.filter_by(secret=True).first()
    save("secret_patch", get(f"/patches/{secret.id}"))
    print(f"Exported full-catalog, feed, interaction, inbox, and patch contracts to {output}")
