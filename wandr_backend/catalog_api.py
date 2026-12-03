"""Bounded catalog discovery, independent of the account snapshot."""
import math
import unicodedata
from flask import request
from sqlalchemy import or_, func
from werkzeug.exceptions import BadRequest
from db import db, Destination, DestinationRegion

SOURCES = [
    {"name": "GeoNames", "url": "https://www.geonames.org/", "license": "CC-BY-4.0", "license_url": "https://creativecommons.org/licenses/by/4.0/"},
    {"name": "Wikidata", "url": "https://www.wikidata.org/", "license": "CC0-1.0", "license_url": "https://creativecommons.org/publicdomain/zero/1.0/"},
]


def normalized(value):
    return "".join(c for c in unicodedata.normalize("NFKD", value).casefold() if not unicodedata.combining(c) and (c.isalnum() or c.isspace()))


def destination_page(query=None):
    if query is None:
        query = Destination.query
    category = request.args.get("category")
    if category and category not in ("city", "point_of_interest"): raise BadRequest("Invalid destination category.")
    for key in ("category", "state", "subtype", "review_status"):
        if request.args.get(key): query = query.filter(getattr(Destination, key) == request.args[key])
    if request.args.get("country"):
        code = request.args["country"].upper()
        if len(code) != 2 or not code.isalpha(): raise BadRequest("Use a two-letter country code.")
        query = query.filter_by(country_code=code)
    if request.args.get("region"):
        query = query.filter(Destination.regions.any(DestinationRegion.region_key == request.args["region"]))
    if request.args.get("q"):
        term = normalized(request.args["q"].strip())[:120]
        # Escaped LIKE: '%' and '_' cannot accidentally turn into unbounded wildcards.
        query = query.filter(or_(Destination.search_name.contains(term, autoescape=True), Destination.name.ilike(f"%{term}%")))
    if request.args.get("bbox"):
        try:
            west, south, east, north = [float(v) for v in request.args["bbox"].split(",")]
            if not all(math.isfinite(v) for v in (west, south, east, north)) or not (-180 <= west <= 180 and -180 <= east <= 180 and -90 <= south <= north <= 90): raise ValueError()
        except ValueError: raise BadRequest("bbox must be west,south,east,north in degrees.")
        query = query.filter(Destination.latitude.between(south, north))
        query = query.filter(Destination.longitude.between(west, east) if west <= east else or_(Destination.longitude >= west, Destination.longitude <= east))
    sort = request.args.get("sort", "prominence")
    if sort not in ("prominence", "name"): raise BadRequest("sort must be prominence or name.")
    query = query.order_by(Destination.prominence.desc(), Destination.id) if sort == "prominence" else query.order_by(Destination.name, Destination.id)
    page = request.args.get("page", 1, type=int)
    per_page = request.args.get("per_page", 30, type=int)
    if page < 1 or per_page < 1: raise BadRequest("Page and per_page must be positive.")
    per_page = min(100, per_page)
    result = query.paginate(page=page, per_page=per_page, error_out=False)
    return {"destinations": [d.to_dict() for d in result.items], "page": page, "per_page": per_page,
            "total": result.total, "pages": result.pages, "has_more": result.has_next,
            "prominence_note": "Population / Wikimedia coverage proxies; not measured visitor counts.", "attribution": SOURCES}


def bootstrap_catalog(referenced_ids):
    # Keep every destination needed by personal rankings and the bounded feed,
    # plus a small starting set. Clients discover the rest via /destinations.
    featured = (Destination.query.outerjoin(DestinationRegion, (DestinationRegion.destination_id == Destination.id) &
                (DestinationRegion.region_key == "greater-ithaca"))
                .order_by(DestinationRegion.id.desc().nullslast(), Destination.prominence.desc(), Destination.id).limit(200).all())
    selected = {d.id: d for d in featured}
    if referenced_ids:
        for row in Destination.query.filter(Destination.id.in_(referenced_ids)): selected[row.id] = row
    total = db.session.query(func.count(Destination.id)).scalar()
    return list(selected.values()), {"total": total, "loaded": len(selected), "has_more": len(selected) < total,
                                    "search_url": "/destinations", "attribution": SOURCES}
