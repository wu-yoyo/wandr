"""Versioned patch rules evaluated against DISTINCT, rated destinations.

Set membership lives in each definition, so adding catalog entries never moves a
collection's finish line. Unknown rules fail closed, never award a free patch.
"""
from sqlalchemy.orm import joinedload, selectinload
from db import db, Visit, Destination, Badge, UserBadge, Country


def validate_rule(rule_type, rule, target, available_keys=None, country_codes=None):
    if type(target) is not int or target < 1:
        raise ValueError("Patch targets must be positive integers")
    if not isinstance(rule, dict): raise ValueError("Patch rules must be objects")
    if rule_type == "destination_set":
        members = rule.get("members")
        if not isinstance(members, list) or not members or any(not isinstance(x, str) for x in members):
            raise ValueError("Destination sets need explicit catalog keys")
        if len(set(members)) != len(members) or target > len(members): raise ValueError("Invalid set target or duplicate members")
        if available_keys is not None and not set(members) <= available_keys: raise ValueError("Unknown destination in patch")
    elif rule_type == "country_set":
        members = rule.get("members")
        if not isinstance(members, list) or not members or any(not isinstance(x, str) or len(x) != 2 for x in members):
            raise ValueError("Country sets need explicit ISO codes")
        if len(set(members)) != len(members) or target > len(members): raise ValueError("Invalid country target or duplicate members")
        if country_codes is not None and not set(members) <= country_codes: raise ValueError("Unknown country in patch")
    elif rule_type in ("visit_count", "distinct_countries", "distinct_continents"):
        allowed = {"regions", "subtypes", "categories", "countries"}
        if set(rule) - allowed: raise ValueError("Unknown patch filter")
        for value in rule.values():
            if not isinstance(value, list) or not value or any(not isinstance(x, str) for x in value): raise ValueError("Filters must be nonempty string lists")
        if "categories" in rule and not set(rule["categories"]) <= {"city", "point_of_interest"}: raise ValueError("Invalid category")
        if country_codes is not None and not set(rule.get("countries", [])) <= country_codes: raise ValueError("Unknown country filter")
    else: raise ValueError("Unknown collection rule")


def matching(destinations, rule):
    return [d for d in destinations if
            (not rule.get("regions") or set(rule["regions"]) & {r.region_key for r in d.regions}) and
            (not rule.get("subtypes") or d.subtype in rule["subtypes"]) and
            (not rule.get("categories") or d.category in rule["categories"]) and
            (not rule.get("countries") or d.country_code in rule["countries"])]


def progress_for(badge, destinations, country_continents):
    rule = badge.rule_config or {}
    if badge.rule_type == "destination_set":
        matched = sorted({d.catalog_key for d in destinations} & set(rule.get("members", [])))
        return len(matched), matched
    if badge.rule_type == "country_set":
        matched = sorted({d.country_code for d in destinations if d.country_code} & set(rule.get("members", [])))
        return len(matched), matched
    filtered = matching(destinations, rule)
    if badge.rule_type == "visit_count": return len(filtered), []
    if badge.rule_type == "distinct_countries": return len({d.country_code for d in filtered if d.country_code}), []
    if badge.rule_type == "distinct_continents":
        return len({country_continents[d.country_code] for d in filtered if country_continents.get(d.country_code)}), []
    if badge.rule_type == "total_visits": return len(destinations), []
    if badge.rule_type == "subtype_visits": return sum(d.subtype == badge.rule_value for d in destinations), []
    if badge.rule_type == "state_visits": return sum(d.state == badge.rule_value for d in destinations), []
    if badge.rule_type == "destination": return sum(str(d.id) == badge.rule_value for d in destinations), []
    return 0, []


def patch_progress(user_id, include_requirements=False):
    visits = (Visit.query.options(joinedload(Visit.destination).selectinload(Destination.regions))
              .filter(Visit.user_id == user_id, Visit.rank_position.isnot(None)).all())
    destinations = list({v.destination_id: v.destination for v in visits}.values())
    earned = {b.badge_id for b in UserBadge.query.filter_by(user_id=user_id)}
    countries = {c.code: c.continent for c in Country.query.all()}
    result = []
    for badge in Badge.query.order_by(Badge.id):
        count, matched = progress_for(badge, destinations, countries)
        awarded = badge.id in earned
        entry = {**badge.to_dict(), "progress": min(count, badge.target_count),
                 "completed": count >= badge.target_count, "awarded": awarded, "locked": badge.secret and not awarded}
        if entry["locked"]:
            entry.update(name="Secret patch", description=badge.hint or "Keep exploring to discover this patch.",
                         rule_type="secret", rule_value=None, progress=0, completed=False, symbol="questionmark")
        elif include_requirements:
            entry.update(requirements=badge.rule_config or {}, matched_members=matched)
        result.append(entry)
    return result


def award_patches(user_id):
    # Evaluate actual definitions internally; never use redacted secret responses.
    visits = (Visit.query.options(joinedload(Visit.destination).selectinload(Destination.regions))
              .filter(Visit.user_id == user_id, Visit.rank_position.isnot(None)).all())
    destinations = list({v.destination_id: v.destination for v in visits}.values())
    earned = {b.badge_id for b in UserBadge.query.filter_by(user_id=user_id)}
    countries = {c.code: c.continent for c in Country.query.all()}
    for badge in Badge.query.all():
        if badge.id not in earned and progress_for(badge, destinations, countries)[0] >= badge.target_count:
            db.session.add(UserBadge(user_id=user_id, badge_id=badge.id))
