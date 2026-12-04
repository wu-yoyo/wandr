"""Additive upgrade for the original classroom SQLite schema; never resets data."""
from sqlalchemy import inspect, text
from db import db


def upgrade():
    db.create_all()
    additions = {
        "users": {"password_hash": "VARCHAR(255)"},
        "visits": {"audience": "VARCHAR(10) NOT NULL DEFAULT 'private'",
                   "verified_checkin": "BOOLEAN NOT NULL DEFAULT FALSE"},
        "destinations": {"country_code": "VARCHAR(2)", "population": "BIGINT",
                         "prominence": "FLOAT NOT NULL DEFAULT 0", "prominence_basis": "VARCHAR(40)",
                         "source_url": "VARCHAR(500)", "source_license": "VARCHAR(40)",
                         "source_updated": "VARCHAR(30)", "search_name": "TEXT", "review_status": "VARCHAR(30)"},
        "badges": {"rule_config": "JSON", "series": "VARCHAR(60)", "difficulty": "VARCHAR(20)",
                   "secret": "BOOLEAN NOT NULL DEFAULT FALSE", "hint": "VARCHAR(300)",
                   "symbol": "VARCHAR(60)", "version": "INTEGER NOT NULL DEFAULT 1"},
    }
    with db.engine.begin() as connection:
        for table, fields in additions.items():
            columns = {c["name"] for c in inspect(connection).get_columns(table)}
            for name, definition in fields.items():
                if name not in columns:
                    connection.execute(text(f"ALTER TABLE {table} ADD COLUMN {name} {definition}"))
        connection.execute(text("CREATE INDEX IF NOT EXISTS ix_destination_coordinates ON destinations (latitude, longitude)"))
        connection.execute(text("CREATE INDEX IF NOT EXISTS ix_destination_prominence ON destinations (prominence, id)"))
        connection.execute(text("CREATE INDEX IF NOT EXISTS ix_destinations_country_code ON destinations (country_code)"))


def upgrade_visit_policy():
    """One-time award backfill when all rated visits become eligible for patches."""
    from db import User
    from patches import award_patches
    with db.engine.begin() as connection:
        connection.execute(text("CREATE TABLE IF NOT EXISTS wandr_migrations (name VARCHAR(100) PRIMARY KEY)"))
    if db.engine.dialect.name == "sqlite":
        db.session.execute(text("BEGIN IMMEDIATE"))
    key = "rated_visits_earn_patches_v1"
    if not db.session.execute(text("SELECT name FROM wandr_migrations WHERE name = :name"), {"name": key}).first():
        for user in User.query.order_by(User.id).with_for_update():
            award_patches(user.id)
            db.session.flush()
        db.session.execute(text("INSERT INTO wandr_migrations (name) VALUES (:name) ON CONFLICT (name) DO NOTHING"), {"name": key})
    db.session.commit()


def upgrade_ranked_social():
    """Give legacy visits contiguous ranks; preserve privacy and create social IDs."""
    from db import Visit, Destination, User
    from patches import award_patches
    from social import ensure_post
    if db.engine.dialect.name == 'sqlite': db.session.execute(text('BEGIN IMMEDIATE'))
    key='ranked_social_v1'
    if not db.session.execute(text('SELECT name FROM wandr_migrations WHERE name=:name'),{'name':key}).first():
        groups={}
        for visit in Visit.query.join(Destination).order_by(Visit.user_id,Destination.category,Visit.sentiment,Visit.rank_position.asc().nullslast(),Visit.id):
            bucket=(visit.user_id,visit.destination.category,visit.sentiment)
            groups[bucket]=groups.get(bucket,0)+1
            visit.rank_position=groups[bucket]
            ensure_post(visit)
        db.session.flush()
        for user in User.query.order_by(User.id).with_for_update(): award_patches(user.id)
        db.session.execute(text('INSERT INTO wandr_migrations (name) VALUES (:name) ON CONFLICT (name) DO NOTHING'),{'name':key})
    db.session.commit()
