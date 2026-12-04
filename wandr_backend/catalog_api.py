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
    response = {"destinations": [d.to_dict() for d in result.items], "page": page, "per_page": per_page,
            "total": result.total, "pages": result.pages, "has_more": result.has_next,
            "prominence_note": "Population / Wikimedia coverage proxies; not measured visitor counts.", "attribution": SOURCES}
    if request.args.get("map") == "true":
        try:
            zoom = int(request.args.get("zoom", ""))
            if not 0 <= zoom <= 20: raise ValueError()
        except ValueError:
            raise BadRequest("Map zoom must be an integer between 0 and 20.")
        response["map"] = map_features(query, zoom)
    return response


def map_features(query, zoom):
    """Account for every matching point, independently of list pagination.

    Project a slim coordinate query into a world-anchored 64-pixel grid. Dense
    cells become counted clusters, and zooming divides them into smaller cells.
    Adapt the grid for unusually large requested bounds to cap response features
    at 500 without silently discarding destinations. No full destination records
    or relationships are loaded for the points represented only by clusters.
    """
    rows = query.order_by(None).with_entities(Destination.id, Destination.name,
        Destination.category, Destination.latitude, Destination.longitude).all()
    west = float(request.args["bbox"].split(",")[0]) if request.args.get("bbox") else -180
    world = 256 * 2 ** zoom
    points = []
    for row in rows:
        longitude = row.longitude + (360 if row.longitude < west else 0)
        latitude = max(-85.05112878, min(85.05112878, row.latitude))
        sine = math.sin(math.radians(latitude))
        x = (longitude + 180) / 360 * world
        y = (0.5 - math.log((1 + sine) / (1 - sine)) / (4 * math.pi)) * world
        points.append((row, longitude, x, y))
    cell_size = 64
    while True:
        cells = {}
        for point in points:
            key = (math.floor(point[2] / cell_size), math.floor(point[3] / cell_size))
            cells.setdefault(key, []).append(point)
        if len(cells) <= 500: break
        cell_size *= 2

    def bounds(members):
        if not members: return None
        return [min(p[1] for p in members), min(p[0].latitude for p in members),
                max(p[1] for p in members), max(p[0].latitude for p in members)]

    features = []
    for key, members in sorted(cells.items()):
        if len(members) == 1:
            row, longitude, _, _ = members[0]
            features.append({"type": "destination", "id": row.id, "name": row.name,
                "category": row.category, "latitude": row.latitude, "longitude": longitude, "count": 1})
        else:
            features.append({"type": "cluster", "id": f"{zoom}:{cell_size}:{key[0]}:{key[1]}",
                "latitude": sum(p[0].latitude for p in members) / len(members),
                "longitude": sum(p[1] for p in members) / len(members),
                "count": len(members), "bounds": bounds(members)})
    cities = sum(row.category == "city" for row in rows)
    return {"features": features, "total": len(rows), "cities": cities, "places": len(rows) - cities,
            "bounds": bounds(points), "zoom": zoom, "cell_size": cell_size}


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
