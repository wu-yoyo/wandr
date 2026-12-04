"""Authenticated Wandr API. Run `python seed.py`, then `flask --app app run`."""
import hashlib
import os
import re
import secrets
from pathlib import Path
from datetime import datetime, timedelta, timezone
from functools import wraps
from flask import Flask, jsonify, request, g, send_from_directory
from sqlalchemy import event, text
from sqlalchemy.engine import Engine
from sqlalchemy.exc import IntegrityError, OperationalError
from werkzeug.exceptions import HTTPException, BadRequest, Unauthorized, Forbidden, NotFound
from werkzeug.security import generate_password_hash, check_password_hash
from db import db, User, Destination, DestinationRegion, Country, Badge, Visit, WantToGo, Follow, Session
from catalog_api import destination_page, bootstrap_catalog, SOURCES
from migrations import upgrade, upgrade_visit_policy, upgrade_ranked_social
from travel import save_visit, group, reindex, patch_progress
from scores import visit_scores, scored_visit
from social import register_social, unread_count


@event.listens_for(Engine, "connect")
def sqlite_integrity(connection, _):
    if connection.__class__.__module__.startswith("sqlite3"):
        connection.execute("PRAGMA foreign_keys=ON")
        connection.execute("PRAGMA busy_timeout=10000")


def create_app(config=None):
    app = Flask(__name__)
    app.config.update(SQLALCHEMY_DATABASE_URI=os.getenv("DATABASE_URL", "sqlite:///wandr.db"),
                      SQLALCHEMY_TRACK_MODIFICATIONS=False, MAX_CONTENT_LENGTH=32 * 1024)
    if config:
        app.config.update(config)
    db.init_app(app)

    @app.errorhandler(HTTPException)
    def http_error(error):
        db.session.rollback()
        return jsonify(error=error.description), error.code

    @app.errorhandler(IntegrityError)
    def duplicate(error):
        db.session.rollback()
        return jsonify(error="This item already exists. Refresh and try again."), 409

    @app.errorhandler(OperationalError)
    def busy(error):
        db.session.rollback()
        app.logger.exception("Database operation failed")
        return jsonify(error="The service is busy. Please try again."), 503

    @app.before_request
    def transaction():
        # Serialize SQLite mutations BEFORE reading the comparison group. On
        # PostgreSQL the authenticated user's row is locked in authenticated().
        if request.method in ("POST", "PUT", "DELETE") and db.engine.dialect.name == "sqlite":
            db.session.execute(text("BEGIN IMMEDIATE"))

    def body():
        data = request.get_json(silent=True)
        if not isinstance(data, dict):
            raise BadRequest("A JSON object is required.")
        return data

    def authenticated(function):
        @wraps(function)
        def wrapped(*args, **kwargs):
            token = request.headers.get("Authorization", "").removeprefix("Bearer ")
            session = Session.query.filter_by(token_hash=hashlib.sha256(token.encode()).hexdigest()).first()
            if not session or session.expires_at.replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc):
                raise Unauthorized("Please sign in again.")
            query = User.query.filter_by(id=session.user_id)
            if request.method in ("POST", "PUT", "DELETE"):
                query = query.with_for_update()
            g.user = query.one()
            g.session = session
            if "user_id" in kwargs and kwargs["user_id"] != g.user.id:
                raise Forbidden("You can only change or read your own account here.")
            return function(*args, **kwargs)
        return wrapped

    def issue_session(user):
        token = secrets.token_urlsafe(32)
        db.session.add(Session(user_id=user.id, token_hash=hashlib.sha256(token.encode()).hexdigest(),
                               expires_at=datetime.now(timezone.utc) + timedelta(days=30)))
        db.session.commit()
        return jsonify(token=token, user=user.to_dict())

    def destination_or_404(destination_id):
        destination = db.session.get(Destination, destination_id)
        if not destination:
            raise NotFound("Place not found.")
        return destination

    @app.get("/")
    def home():
        return send_from_directory(Path(__file__).resolve().parents[1] / "wandr_web", "index.html")

    @app.get("/assets/<path:filename>")
    def web_asset(filename):
        return send_from_directory(Path(__file__).resolve().parents[1] / "wandr_web" / "assets", filename)

    @app.get("/health")
    def health():
        db.session.execute(text("SELECT 1"))
        return jsonify(status="ok", version=3)

    @app.get("/app-config")
    def app_config():
        return jsonify(demo_enabled=bool(app.config.get("PRESENTATION_MODE", False)))

    @app.post("/demo/start")
    def demo_start():
        if not app.config.get("PRESENTATION_MODE", False):
            raise NotFound()
        from presentation import create_demo_traveler
        return issue_session(create_demo_traveler()), 201

    @app.post("/auth/register")
    @app.post("/users")
    def register():
        data = body()
        username = data.get("username", "")
        password = data.get("password", "")
        name = data.get("display_name", "")
        if not isinstance(username, str) or not re.fullmatch(r"[a-zA-Z0-9_]{3,30}", username):
            raise BadRequest("Use a username of 3–30 letters, numbers or underscores.")
        if not isinstance(password, str) or not 8 <= len(password) <= 128:
            raise BadRequest("Use a password between 8 and 128 characters.")
        if not isinstance(name, str) or not 1 <= len(name.strip()) <= 100:
            raise BadRequest("Enter your name (up to 100 characters).")
        user = User(username=username.lower(), display_name=name.strip(), password_hash=generate_password_hash(password))
        db.session.add(user)
        db.session.flush()
        return issue_session(user), 201

    @app.post("/auth/login")
    def login():
        data = body()
        username, password = data.get("username"), data.get("password")
        if not isinstance(username, str) or not isinstance(password, str) or len(password) > 128:
            raise Unauthorized("Username or password is incorrect.")
        user = User.query.filter_by(username=username.lower().strip()).first()
        if not user or not user.password_hash or not check_password_hash(user.password_hash, password):
            raise Unauthorized("Username or password is incorrect.")
        return issue_session(user)

    @app.post("/auth/logout")
    @authenticated
    def logout():
        db.session.delete(g.session)
        db.session.commit()
        return "", 204

    @app.get("/destinations")
    def destinations():
        return jsonify(destination_page())

    @app.get("/destinations/<int:destination_id>")
    def destination(destination_id):
        return jsonify(destination_or_404(destination_id).to_dict())

    def followed_destinations(query):
        shared = db.session.query(Visit.destination_id).join(Follow, Follow.following_id == Visit.user_id).filter(
            Follow.follower_id == g.user.id, Visit.audience.in_(("friends", "public")))
        return query.filter(Destination.id.in_(shared))

    @app.get("/following/destinations")
    @authenticated
    def following_destinations():
        return jsonify(destination_page(followed_destinations(Destination.query)))

    @app.get("/sync")
    @authenticated
    def sync():
        following = [f.following_id for f in Follow.query.filter_by(follower_id=g.user.id)]
        activity = (Visit.query.filter(Visit.user_id.in_(following), Visit.audience.in_(("friends", "public")))
                    .order_by(Visit.updated_at.desc(), Visit.id.desc()).limit(100).all())
        people = User.query.filter(User.id.in_(following + [g.user.id])).all()
        visits = Visit.query.filter_by(user_id=g.user.id).order_by(Visit.visited_at.desc()).all()
        wishlist = [w.destination_id for w in WantToGo.query.filter_by(user_id=g.user.id)]
        referenced = set(wishlist) | {v.destination_id for v in visits + activity}
        # Preserve existing individual-patch detail links in the bootstrap.
        referenced.update(int(b.rule_value) for b in Badge.query.filter_by(rule_type="destination") if (b.rule_value or "").isdigit())
        catalog, catalog_info = bootstrap_catalog(referenced)
        scores = visit_scores(visits + activity)
        return jsonify(current_user=g.user.to_dict(), catalog=catalog_info,
                       destinations=[d.to_dict() for d in catalog],
                       visits=[scored_visit(v, scores) for v in visits],
                       wishlist=wishlist,
                       people=[u.to_dict() for u in people], following=following,
                       activity=[scored_visit(v, scores) for v in activity], patches=patch_progress(g.user.id),
                       unread_notifications=unread_count(g.user.id))

    @app.get("/catalog/sources")
    def sources():
        return jsonify(SOURCES)

    @app.get("/catalog/countries")
    def countries():
        return jsonify([{"code": c.code, "name": c.name, "continent": c.continent} for c in Country.query.order_by(Country.name)])

    @app.get("/catalog/regions")
    def regions():
        from sqlalchemy import func
        rows = db.session.query(DestinationRegion.region_key, func.count(DestinationRegion.destination_id)).group_by(DestinationRegion.region_key).all()
        return jsonify([{"key": key, "name": {"greater-ithaca": "Greater Ithaca", "nyc": "New York City", "california": "California"}.get(key, key), "destinations": count} for key, count in rows])

    @app.get("/patches")
    @authenticated
    def patches():
        rows = patch_progress(g.user.id)
        if request.args.get("series"): rows = [r for r in rows if r["series"] == request.args["series"]]
        if request.args.get("earned") == "true": rows = [r for r in rows if r["awarded"]]
        page = max(1, request.args.get("page", 1, type=int))
        size = min(100, max(1, request.args.get("per_page", 30, type=int)))
        return jsonify(patches=rows[(page-1)*size:page*size], page=page, total=len(rows), has_more=page*size < len(rows))

    @app.get("/patches/<int:patch_id>")
    @authenticated
    def patch_detail(patch_id):
        entry = next((r for r in patch_progress(g.user.id, include_requirements=True) if r["id"] == patch_id), None)
        if not entry: raise NotFound("Patch not found.")
        requirements = entry.get("requirements", {})
        if entry["rule_type"] == "destination_set":
            from sqlalchemy import tuple_
            identities = [key.split(":", 1) for key in requirements.get("members", [])]
            found = Destination.query.filter(tuple_(Destination.external_source, Destination.external_id).in_(identities)).all()
            entry["destinations"] = [d.to_dict() for d in found]
        elif entry["rule_type"] == "country_set":
            entry["countries"] = [{"code": c.code, "name": c.name} for c in Country.query.filter(Country.code.in_(requirements.get("members", [])))]
        return jsonify(entry)

    @app.get("/patches/<int:patch_id>/destinations")
    @authenticated
    def patch_destinations(patch_id):
        badge = db.session.get(Badge, patch_id)
        entry = next((r for r in patch_progress(g.user.id) if r["id"] == patch_id), None)
        if not badge or not entry or entry["locked"]:
            raise NotFound("Collection requirements are not available.")
        query = Destination.query
        rule = badge.rule_config or {}
        if badge.rule_type == "destination_set":
            from sqlalchemy import tuple_
            identities = [key.split(":", 1) for key in rule.get("members", [])]
            query = query.filter(tuple_(Destination.external_source, Destination.external_id).in_(identities))
        elif badge.rule_type == "country_set":
            query = query.filter(Destination.country_code.in_(rule.get("members", [])))
        elif badge.rule_type == "destination":
            query = query.filter(Destination.id == int(badge.rule_value or 0))
        elif badge.rule_type == "subtype_visits":
            query = query.filter(Destination.subtype == badge.rule_value)
        elif badge.rule_type == "state_visits":
            query = query.filter(Destination.state == badge.rule_value)
        elif badge.rule_type not in ("visit_count", "distinct_countries", "distinct_continents", "total_visits"):
            raise NotFound("Collection requirements are not available.")
        for field, values in (("subtype", rule.get("subtypes")), ("category", rule.get("categories")), ("country_code", rule.get("countries"))):
            if values: query = query.filter(getattr(Destination, field).in_(values))
        if rule.get("regions"):
            query = query.filter(Destination.regions.any(DestinationRegion.region_key.in_(rule["regions"])))
        if request.args.get("following") == "true":
            query = followed_destinations(query)
        return jsonify(destination_page(query))

    @app.get("/people")
    @authenticated
    def people():
        query = User.query.filter(User.id != g.user.id)
        if request.args.get("q"):
            query = query.filter(User.username.ilike(f"%{request.args['q']}%"))
        return jsonify([u.to_dict() for u in query.order_by(User.username).limit(100)])

    @app.put("/visits/<int:destination_id>")
    @authenticated
    def visit_save(destination_id):
        visit = save_visit(g.user.id, destination_or_404(destination_id), body())
        db.session.commit()
        return jsonify(scored_visit(visit))

    @app.delete("/visits/<int:destination_id>")
    @authenticated
    def visit_delete(destination_id):
        visit = Visit.query.filter_by(user_id=g.user.id, destination_id=destination_id).first()
        if visit:
            remaining = group(g.user.id, visit.destination.category, visit.sentiment, destination_id)
            db.session.delete(visit)
            reindex(remaining)
        db.session.commit()
        return "", 204

    @app.put("/wishlist/<int:destination_id>")
    @authenticated
    def wishlist_add(destination_id):
        destination_or_404(destination_id)
        if Visit.query.filter_by(user_id=g.user.id, destination_id=destination_id).first():
            raise BadRequest("This place is already in your visited list.")
        if not WantToGo.query.filter_by(user_id=g.user.id, destination_id=destination_id).first():
            db.session.add(WantToGo(user_id=g.user.id, destination_id=destination_id))
        db.session.commit()
        return "", 204

    @app.delete("/wishlist/<int:destination_id>")
    @authenticated
    def wishlist_delete(destination_id):
        WantToGo.query.filter_by(user_id=g.user.id, destination_id=destination_id).delete()
        db.session.commit()
        return "", 204

    @app.put("/following/<int:following_id>")
    @authenticated
    def follow(following_id):
        if following_id == g.user.id or not db.session.get(User, following_id):
            raise BadRequest("Choose another traveler to follow.")
        if not Follow.query.filter_by(follower_id=g.user.id, following_id=following_id).first():
            db.session.add(Follow(follower_id=g.user.id, following_id=following_id))
        db.session.commit()
        return "", 204

    @app.delete("/following/<int:following_id>")
    @authenticated
    def unfollow(following_id):
        Follow.query.filter_by(follower_id=g.user.id, following_id=following_id).delete()
        db.session.commit()
        return "", 204

    # Legacy read URLs stay available only to their authenticated owner.
    @app.get("/users/<int:user_id>")
    @authenticated
    def user(user_id):
        return jsonify(g.user.to_dict())

    @app.get("/users/<int:user_id>/wishlist")
    @authenticated
    def wishlist(user_id):
        return jsonify([w.to_dict() for w in WantToGo.query.filter_by(user_id=user_id)])

    @app.get("/users/<int:user_id>/following")
    @authenticated
    def following(user_id):
        return jsonify([f.following.to_dict() for f in Follow.query.filter_by(follower_id=user_id)])

    @app.get("/users/<int:user_id>/badges")
    @authenticated
    def badges(user_id):
        return jsonify(patch_progress(user_id))

    register_social(app, authenticated, body)
    with app.app_context():
        upgrade()
        upgrade_visit_policy()
        upgrade_ranked_social()
    return app


if __name__ == "__main__":
    create_app().run(debug=True)
