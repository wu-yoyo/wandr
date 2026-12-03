"""Local browser presentation server. Uses its own database, never wandr.db."""
import argparse
import secrets
from datetime import date, timedelta
from pathlib import Path
from werkzeug.security import generate_password_hash
from db import db, User, Destination, Badge, Follow, WantToGo
from travel import save_visit, group


def place(name):
    row = Destination.query.filter_by(name=name).order_by(Destination.id).first()
    if not row:
        raise RuntimeError(f"Presentation catalog is missing {name}")
    return row


def log(user, name, sentiment, notes, days=1, audience="friends"):
    destination = place(name)
    peers = group(user.id, destination.category, sentiment)
    save_visit(user.id, destination, dict(sentiment=sentiment, notes=notes, audience=audience,
        visited_at=(date.today() - timedelta(days=days)).isoformat(), mode="past",
        expected_order=[v.destination_id for v in peers], rank_position=len(peers) + 1))


def fixture_friends():
    friends = []
    for username, name, visits in [
        ("demo_maya", "Maya Patel", [
            ("Cornell Botanic Gardens", "good", "A quiet afternoon among the herb gardens. Take the long way back.", 1, "friends"),
            ("Herbert F. Johnson Museum of Art", "good", "Come for the art, stay for the view over Cayuga Lake.", 3, "friends"),
            ("Central Park", "good", "An entire afternoon with no plans. Exactly what I needed.", 7, "friends"),
            ("Ithaca Falls", "neutral", "My private note, excluded from other travelers’ feeds.", 4, "private")]),
        ("demo_jordan", "Jordan Lee", [
            ("Taughannock Falls State Park", "good", "The gorge trail is worth every step. The falls are incredible after rain.", 2, "friends"),
            ("Stewart Park", "good", "The best sunset spot. Bring a picnic and give yourself an extra hour.", 4, "friends"),
            ("Yosemite National Park", "good", "Nothing prepares you for that first look into the valley.", 12, "friends")])]:
        user = User.query.filter_by(username=username).first()
        if user is None:
            user = User(username=username, display_name=name, password_hash=generate_password_hash(secrets.token_urlsafe(32)))
            db.session.add(user); db.session.flush()
            for visit in visits: log(user, *visit)
        friends.append(user)
    return friends


def create_demo_traveler():
    """Each browser gets a fresh real account; no shared mutable Alex account."""
    friends = fixture_friends()
    user = User(username="demo_" + secrets.token_hex(8), display_name="Alex Chen",
                password_hash=generate_password_hash(secrets.token_urlsafe(32)))
    db.session.add(user); db.session.flush()
    for friend in friends: db.session.add(Follow(follower_id=user.id, following_id=friend.id))
    for args in [
        ("Ithaca Falls", "good", "A little detour that turned into the highlight of my day.", 2),
        ("Buttermilk Falls State Park", "good", "Morning light, a good trail, and nowhere else to be.", 5),
        ("Robert H. Treman State Park", "good", "The stone steps along the gorge are something special.", 8),
        ("Ithaca", "good", "Starting to feel like home.", 15),
        ("New York City", "neutral", "So much to see. Next time, a slower weekend.", 20)]:
        log(user, *args)
    for name in ("Cornell Botanic Gardens", "Taughannock Falls State Park", "Golden Gate Bridge"):
        db.session.add(WantToGo(user_id=user.id, destination_id=place(name).id))
    db.session.flush()
    return user


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=5050)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--database", type=Path, default=Path(__file__).parent / "instance" / "presentation.db")
    args = parser.parse_args()
    database = args.database.resolve()
    if database == (Path(__file__).parent / "instance" / "wandr.db").resolve():
        parser.error("Use a separate database for the presentation; wandr.db is reserved for normal accounts.")
    database.parent.mkdir(parents=True, exist_ok=True)
    from app import create_app
    app = create_app({"SQLALCHEMY_DATABASE_URI": f"sqlite:///{database}", "PRESENTATION_MODE": True})
    with app.app_context():
        from catalog.importer import load_snapshot, import_snapshot
        if Destination.query.count() == 0:
            print("Preparing the bundled destination and patch catalog…", flush=True)
            countries, places, definitions = load_snapshot()
            import_snapshot(countries, places, definitions)
            db.session.commit()
        fixture_friends(); db.session.commit()
        print(f"Ready: {Destination.query.count():,} destinations, {Badge.query.count()} patches", flush=True)
    print(f"Open http://{args.host}:{args.port} and choose Explore the demo.", flush=True)
    app.run(host=args.host, port=args.port, debug=False)


if __name__ == "__main__": main()
