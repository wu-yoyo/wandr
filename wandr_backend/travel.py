"""Travel invariants shared by API routes. Caller owns the transaction."""
from datetime import date
from werkzeug.exceptions import BadRequest, Conflict
from db import db, Visit, Destination, WantToGo
from patches import patch_progress, award_patches


def group(user_id, category, sentiment, excluding=None):
    return (Visit.query.join(Destination).filter(
        Visit.user_id == user_id, Destination.category == category,
        Visit.sentiment == sentiment, Visit.destination_id != (excluding or -1))
        .order_by(Visit.rank_position.asc().nullslast(), Visit.id).all())


def reindex(rows):
    for position, row in enumerate(rows, 1):
        row.rank_position = position


def save_visit(user_id, destination, data):
    sentiment = data.get("sentiment")
    if sentiment not in ("good", "neutral", "bad"):
        raise BadRequest("Choose how you felt about this place.")
    notes = data.get("notes", "")
    if not isinstance(notes, str) or len(notes) > 280:
        raise BadRequest("Reviews must be at most 280 characters.")
    audience = data.get("audience")
    if audience not in ("public", "friends", "private"):
        raise BadRequest("Choose Public, Followers, or Only me.")
    try:
        visited_at = date.fromisoformat(data.get("visited_at", ""))
    except (TypeError, ValueError):
        raise BadRequest("A visit date is required.")
    if visited_at > date.today():
        raise BadRequest("Visit dates cannot be in the future.")
    mode = data.get("mode", "past")
    if mode not in ("past", "checkin", "edit"):
        raise BadRequest("Invalid visit mode.")
    peers = group(user_id, destination.category, sentiment, destination.id)
    expected = data.get("expected_order")
    if not isinstance(expected, list) or any(type(i) is not int for i in expected):
        raise BadRequest("Complete the ranking comparisons before saving.")
    if expected != [v.destination_id for v in peers]:
        raise Conflict("Your rankings changed. Refresh and compare again.")
    position = data.get("rank_position")
    if type(position) is not int or not 1 <= position <= len(peers) + 1:
        raise BadRequest("A valid ranking position is required.")
    visit = Visit.query.filter_by(user_id=user_id, destination_id=destination.id).with_for_update().first()
    previous = (visit.sentiment, visit.rank_position, visit.audience, visit.notes, visit.visited_at) if visit else None
    if mode == "edit" and visit is None:
        raise Conflict("This visit was removed. Refresh and log it again.")
    if visit:
        old_group = group(user_id, destination.category, visit.sentiment, destination.id)
        reindex(old_group)
    else:
        visit = Visit(user_id=user_id, destination_id=destination.id)
        db.session.add(visit)
    visit.sentiment = sentiment
    visit.notes = notes.strip()
    visit.audience = audience
    visit.visited_at = visited_at
    # Visits are self-reported. Preserve historical verification, never claim
    # that a new visit was GPS-verified. This legacy field is not eligibility.
    visit.verified_checkin = bool(visit.verified_checkin)
    peers.insert(position - 1, visit)
    reindex(peers)
    WantToGo.query.filter_by(user_id=user_id, destination_id=destination.id).delete()
    db.session.flush()
    award_patches(user_id)
    from social import record_visit
    record_visit(visit, previous)
    return visit

