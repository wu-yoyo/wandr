"""Position-derived personal scores, never independent star ratings."""
from decimal import Decimal, ROUND_HALF_UP
from sqlalchemy import func
from db import db, Visit, Destination, VisitPost

BANDS = {'good': (Decimal('6.8'), Decimal('10.0')),
         'neutral': (Decimal('3.3'), Decimal('6.7')),
         'bad': (Decimal('0.0'), Decimal('3.0'))}


def rank_score(sentiment, position, count):
    if sentiment not in BANDS or type(position) is not int or not 1 <= position <= count:
        return None
    low, high = BANDS[sentiment]
    value = (low + high) / 2 if count == 1 else high - (high - low) * Decimal(position - 1) / Decimal(count - 1)
    return float(value.quantize(Decimal('0.1'), rounding=ROUND_HALF_UP))


def visit_scores(visits):
    """One grouped query for the authors represented in this response."""
    if not visits: return {}
    authors = {v.user_id for v in visits}
    counts = {(uid, category, sentiment): n for uid, category, sentiment, n in
              db.session.query(Visit.user_id, Destination.category, Visit.sentiment, func.count(Visit.id))
              .join(Destination).filter(Visit.user_id.in_(authors))
              .group_by(Visit.user_id, Destination.category, Visit.sentiment).all()}
    post_ids = dict(db.session.query(VisitPost.visit_id,VisitPost.id).filter(VisitPost.visit_id.in_([v.id for v in visits])).all())
    return {v.id: {'post_id':post_ids.get(v.id), 'score': rank_score(v.sentiment, v.rank_position,
                counts[(v.user_id, v.destination.category, v.sentiment)]),
                'group_size': counts[(v.user_id, v.destination.category, v.sentiment)]} for v in visits}


def scored_visit(visit, scores=None):
    scores = visit_scores([visit]) if scores is None else scores
    return {**visit.to_dict(), **scores.get(visit.id, {})}
