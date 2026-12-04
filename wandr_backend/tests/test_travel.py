import sys
import tempfile
import time
import unittest
from datetime import date, timedelta
from pathlib import Path
from sqlalchemy import text

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from app import create_app
from db import db, Destination, Badge, Visit, User, UserBadge


class TravelTests(unittest.TestCase):
    def setUp(self):
        self.app = create_app({"TESTING": True, "SQLALCHEMY_DATABASE_URI": "sqlite://"})
        self.context = self.app.app_context()
        self.context.push()
        self.client = self.app.test_client()
        self.auth, self.user = self.register("alex")
        self.friend_auth, self.friend = self.register("maya")
        for i in range(1, 7):
            db.session.add(Destination(id=i, name=f"Place {i}", category="city" if i >= 5 else "point_of_interest",
                subtype="garden", state="New York", country="United States", latitude=42.45, longitude=-76.49))
        db.session.add(Badge(code="first", name="First Steps", rule_type="total_visits", target_count=1))
        db.session.add(Badge(code="place1", name="Place 1", rule_type="destination", rule_value="1", target_count=1))
        db.session.commit()

    def tearDown(self):
        db.session.remove()
        db.drop_all()
        db.engine.dispose()
        self.context.pop()

    def register(self, name):
        result = self.client.post("/auth/register", json={"username": name, "display_name": name.title(), "password": "test-password"})
        self.assertEqual(result.status_code, 201, result.json)
        return {"Authorization": f"Bearer {result.json['token']}"}, result.json["user"]["id"]

    def payload(self, **kwargs):
        return dict(sentiment="good", rank_position=1, expected_order=[], notes="Beautiful", audience="friends", visited_at=date.today().isoformat(), mode="past", **kwargs)

    def save(self, destination, auth=None, **kwargs):
        payload = self.payload()
        payload.update(kwargs)
        return self.client.put(f"/visits/{destination}", json=payload, headers=auth or self.auth)

    def sync(self, auth=None):
        return self.client.get("/sync", headers=auth or self.auth).json

    def assertRanks(self, expected, sentiment="good", category="point_of_interest"):
        rows = (Visit.query.join(Destination).filter(Visit.user_id == self.user, Visit.sentiment == sentiment,
                 Destination.category == category).order_by(Visit.rank_position).all())
        self.assertEqual([v.destination_id for v in rows], expected)
        self.assertEqual([v.rank_position for v in rows], list(range(1, len(expected) + 1)))

    def test_rating_and_completed_comparisons_are_required(self):
        for field in ("sentiment", "rank_position", "expected_order", "audience", "visited_at"):
            data = self.payload(); del data[field]
            self.assertEqual(self.client.put("/visits/1", headers=self.auth, json=data).status_code, 400, field)
        self.assertEqual(Visit.query.count(), 0)

    def test_insert_and_reorder_preserve_contiguous_ranks(self):
        self.assertEqual(self.save(1).status_code, 200)
        self.assertEqual(self.save(2, expected_order=[1], rank_position=1).status_code, 200)
        self.assertEqual(self.save(3, expected_order=[2, 1], rank_position=2).status_code, 200)
        self.assertRanks([2, 3, 1])
        self.assertEqual(self.save(1, expected_order=[2, 3], rank_position=1, mode="edit").status_code, 200)
        self.assertRanks([1, 2, 3])

    def test_category_and_sentiment_groups_do_not_mix(self):
        self.save(1)
        self.assertEqual(self.save(5).status_code, 200)
        self.assertEqual(self.save(2, sentiment="bad").status_code, 200)
        self.assertEqual(self.save(3, sentiment="neutral").status_code, 200)
        self.assertRanks([1]); self.assertRanks([5], category="city")
        self.assertRanks([2], sentiment="bad"); self.assertRanks([3], sentiment="neutral")

    def test_sentiment_change_and_delete_reindex_both_groups(self):
        self.save(1); self.save(2, expected_order=[1], rank_position=2)
        self.save(3, sentiment="bad")
        self.assertEqual(self.save(1, mode="edit", sentiment="bad", expected_order=[3], rank_position=1).status_code, 200)
        self.assertRanks([2]); self.assertRanks([1, 3], sentiment="bad")
        self.assertEqual(self.client.delete("/visits/1", headers=self.auth).status_code, 204)
        self.assertRanks([3], sentiment="bad")

    def test_stale_comparison_is_conflict_and_does_not_write(self):
        self.save(1)
        self.assertEqual(self.save(2, expected_order=[]).status_code, 409)
        self.assertEqual(self.save(1, sentiment="bad", expected_order=[99], mode="edit").status_code, 409)
        self.assertRanks([1]); self.assertEqual(Visit.query.count(), 1)

    def test_validation_is_atomic(self):
        self.client.put("/wishlist/1", headers=self.auth)
        for changes in ({"rank_position": True}, {"rank_position": 0}, {"rank_position": 2}, {"notes": "a" * 281},
                        {"notes": []}, {"visited_at": (date.today() + timedelta(days=1)).isoformat()},
                        {"audience": "everyone"}, {"mode": "anything"}):
            self.assertEqual(self.save(1, **changes).status_code, 400, changes)
        self.assertEqual(self.sync()["wishlist"], [1])
        self.assertEqual(Visit.query.count(), 0)

    def test_save_removes_wishlist_and_repeated_save_does_not_duplicate(self):
        for _ in range(2): self.assertEqual(self.client.put("/wishlist/1", headers=self.auth).status_code, 204)
        for _ in range(2): self.assertEqual(self.save(1).status_code, 200)
        self.assertEqual(self.sync()["wishlist"], [])
        self.assertEqual(Visit.query.count(), 1)
        self.assertEqual(self.client.put("/wishlist/1", headers=self.auth).status_code, 400)

    def test_private_visits_do_not_leak_through_feed_or_legacy_routes(self):
        self.client.put(f"/following/{self.friend}", headers=self.auth)
        self.save(1, auth=self.friend_auth, audience="private")
        self.save(2, auth=self.friend_auth, expected_order=[1], rank_position=2)
        state = self.sync()
        self.assertEqual([v["destination_id"] for v in state["activity"]], [2])
        self.assertEqual(state["visits"], [])
        for path in (f"/users/{self.friend}/wishlist", f"/users/{self.friend}/badges", f"/users/{self.friend}"):
            self.assertEqual(self.client.get(path, headers=self.auth).status_code, 403)
        self.assertEqual(self.client.get(f"/users/{self.friend}/map", headers=self.auth).status_code, 404)
        self.save(2, auth=self.friend_auth, audience="private", expected_order=[1], rank_position=2, mode="edit")
        self.assertEqual(self.sync()["activity"], [])

    def test_unfollow_removes_activity(self):
        self.save(1, auth=self.friend_auth)
        self.assertEqual(self.sync()["activity"], [])
        self.client.put(f"/following/{self.friend}", headers=self.auth)
        self.assertEqual(len(self.sync()["activity"]), 1)
        self.client.delete(f"/following/{self.friend}", headers=self.auth)
        self.assertEqual(self.sync()["activity"], [])

    def test_checkin_needs_no_location_and_never_claims_verification(self):
        for location in (None, {"latitude": 0}, {"accuracy": 9999, "timestamp": 0}):
            result = self.save(1, mode="checkin", location=location)
            self.assertEqual(result.status_code, 200, result.json)
            self.assertFalse(result.json["verified_checkin"])
        self.assertEqual(Visit.query.count(), 1)
        self.assertEqual(UserBadge.query.count(), 2)

    def test_all_rated_visits_award_patches_idempotently_including_private_history(self):
        for mode in ("past", "checkin", "edit"):
            self.assertEqual(self.save(1, mode=mode, audience="private").status_code, 200)
            self.assertEqual(UserBadge.query.count(), 2)
        self.client.delete("/visits/1", headers=self.auth)
        self.assertEqual(UserBadge.query.count(), 2)
        self.assertTrue(all(p["awarded"] for p in self.sync()["patches"]))

    def test_authentication_and_user_isolation(self):
        self.assertEqual(self.client.put("/visits/1", json=self.payload()).status_code, 401)
        self.save(1, auth=self.friend_auth)
        self.client.delete("/visits/1", headers=self.auth)
        self.assertEqual(len(self.sync(self.friend_auth)["visits"]), 1)
        self.assertEqual(self.client.post("/auth/login", json={"username": "alex", "password": "wrong"}).status_code, 401)
        result = self.client.post("/auth/login", json={"username": "alex", "password": "test-password"})
        self.assertEqual(result.status_code, 200)
        self.assertNotEqual(db.session.get(User, self.user).password_hash, "test-password")
        self.client.post("/auth/logout", headers=self.auth)
        self.assertEqual(self.client.get("/sync", headers=self.auth).status_code, 401)

    def test_deleted_visit_cannot_be_recreated_by_stale_edit(self):
        self.assertEqual(self.save(1, mode="edit").status_code, 409)

    def test_bad_json_and_unknown_place_are_handled(self):
        self.assertEqual(self.client.put("/visits/1", headers=self.auth, json=[]).status_code, 400)
        self.assertEqual(self.save(999).status_code, 404)
        self.assertEqual(self.client.post("/auth/register", json={}).status_code, 400)


class MigrationTests(unittest.TestCase):
    def test_legacy_database_upgrades_without_losing_data(self):
        import sqlite3
        with tempfile.TemporaryDirectory() as directory:
            path = str(Path(directory) / "legacy.db")
            connection = sqlite3.connect(path)
            original = Path(__file__).resolve().parents[1] / "instance" / "wandr.db"
            source = sqlite3.connect(f"file:{original}?mode=ro", uri=True)
            source.backup(connection); source.close(); connection.close()
            app = create_app({"TESTING": True, "SQLALCHEMY_DATABASE_URI": f"sqlite:///{path}"})
            with app.app_context():
                self.assertGreater(Destination.query.count(), 0)
                columns = [row[1] for row in db.session.execute(text("PRAGMA table_info(visits)"))]
                self.assertIn("audience", columns); self.assertIn("verified_checkin", columns)
                db.session.remove(); db.engine.dispose()
            # Re-running the upgrade is safe.
            upgraded = create_app({"TESTING": True, "SQLALCHEMY_DATABASE_URI": f"sqlite:///{path}"})
            with upgraded.app_context():
                db.engine.dispose()


class ConcurrentRankingTests(unittest.TestCase):
    def test_two_clients_cannot_save_against_the_same_stale_group(self):
        from concurrent.futures import ThreadPoolExecutor
        from threading import Barrier
        with tempfile.TemporaryDirectory() as directory:
            app = create_app({"TESTING": True, "SQLALCHEMY_DATABASE_URI": f"sqlite:///{directory}/race.db"})
            client = app.test_client()
            auth = client.post("/auth/register", json={"username": "racer", "display_name": "Racer", "password": "test-password"}).json
            headers = {"Authorization": "Bearer " + auth["token"]}
            with app.app_context():
                for i in (1, 2):
                    db.session.add(Destination(id=i, name=str(i), category="city", latitude=0, longitude=0))
                db.session.commit()
            barrier = Barrier(2)
            def save(place):
                barrier.wait()
                with app.test_client() as concurrent_client:
                    return concurrent_client.put(f"/visits/{place}", headers=headers, json={
                        "sentiment": "good", "rank_position": 1, "expected_order": [], "audience": "friends",
                        "visited_at": date.today().isoformat(), "mode": "past", "notes": ""}).status_code
            with ThreadPoolExecutor(max_workers=2) as executor:
                statuses = list(executor.map(save, (1, 2)))
            self.assertEqual(sorted(statuses), [200, 409])
            snapshot = client.get("/sync", headers=headers).json
            self.assertEqual(len(snapshot["visits"]), 1)
            self.assertEqual(snapshot["visits"][0]["rank_position"], 1)
            with app.app_context():
                db.session.remove(); db.engine.dispose()


if __name__ == "__main__":
    unittest.main()
