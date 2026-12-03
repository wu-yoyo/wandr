"""Validate an entire snapshot before upserting. Keeps existing visit identities."""
import argparse
import json
import math
import re
import unicodedata
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from sqlalchemy import select
from app import create_app
from db import db, Destination, DestinationRegion, Country, Badge
from patches import validate_rule, matching
from .sources import DATA, digest


def normalized(value):
    return "".join(c for c in unicodedata.normalize("NFKD", value).casefold() if not unicodedata.combining(c) and (c.isalnum() or c.isspace()))


def validate_places(places, countries):
    keys = set()
    for p in places:
        key = p.get("key", "")
        if not re.fullmatch(r"(geonames:\d+|wikidata:Q\d+|wandr:[a-z0-9_-]+)", key) or key in keys: raise ValueError(f"Invalid/duplicate key: {key}")
        keys.add(key)
        if not isinstance(p.get("name"), str) or not 1 <= len(p["name"]) <= 150: raise ValueError(f"Invalid name: {key}")
        if p.get("category") not in ("city", "point_of_interest"): raise ValueError(f"Invalid category: {key}")
        if p.get("country_code") not in countries: raise ValueError(f"Unknown country: {key}")
        for field, limit in (("latitude", 90), ("longitude", 180)):
            v = p.get(field)
            if type(v) not in (int, float) or not math.isfinite(v) or abs(v) > limit: raise ValueError(f"Invalid coordinates: {key}")
        if p.get("source_license") not in ("CC-BY-4.0", "CC0-1.0"): raise ValueError(f"Unreviewed license: {key}")
        if not str(p.get("source_url", "")).startswith("https://"): raise ValueError(f"Missing source URL: {key}")
        if type(p.get("prominence")) not in (int, float) or not math.isfinite(p["prominence"]) or not 0 <= p["prominence"] <= 100: raise ValueError(f"Invalid prominence: {key}")
        if not isinstance(p.get("regions", []), list) or not isinstance(p.get("aliases", []), list): raise ValueError(f"Invalid region/alias list: {key}")
        if any(not re.fullmatch(r"[a-z0-9-]{1,50}", region) for region in p.get("regions", [])): raise ValueError(f"Invalid region: {key}")
    return keys


def load_snapshot(directory=DATA):
    directory = Path(directory)
    countries = {c["code"]: c for c in json.loads((directory / "countries.json").read_text())}
    places = [json.loads(line) for line in (directory / "destinations.jsonl").read_text().splitlines() if line]
    keys = validate_places(places, countries)
    definitions = json.loads((directory / "patches.json").read_text()) if (directory / "patches.json").exists() else []
    codes = set()
    for b in definitions:
        if not re.fullmatch(r"[a-z0-9_]{1,80}", b["code"]) or b["code"] in codes: raise ValueError("Invalid/duplicate patch code")
        codes.add(b["code"])
        validate_rule(b["rule_type"], b["rule"], b["target_count"], keys, set(countries))
    manifest = json.loads((directory / "manifest.json").read_text())
    if manifest.get("sha256") != digest(directory / "destinations.jsonl"): raise ValueError("Catalog checksum mismatch")
    if manifest.get("countries_sha256") != digest(directory / "countries.json"): raise ValueError("Country checksum missing or mismatched; rebuild the challenges")
    if definitions and manifest.get("patches_sha256") != digest(directory / "patches.json"): raise ValueError("Patch checksum missing or mismatched; rebuild the challenges")
    if manifest.get("failures"): raise ValueError("Source failures require resolution before import")
    return countries, places, definitions


def import_snapshot(countries, places, definitions):
    # Called in one transaction. Never deletes missing upstream places or awards.
    for code, record in countries.items():
        row = db.session.get(Country, code) or Country(code=code)
        row.name = record["name"]; row.continent = record["continent"]
        db.session.add(row)
    existing = Destination.query.all()
    by_key = {d.catalog_key: d for d in existing}
    legacy = {}
    for d in existing:
        if not d.external_source: legacy.setdefault((normalized(d.name), d.category), []).append(d)
    aliases = {"herbert f johnson museum of art": "johnson museum of art", "washington": "washington dc"}
    stats = Counter()
    adopted = []
    for record in places:
        key = record["key"]
        row = by_key.get(key)
        if row is None:
            name = normalized(record["name"])
            choices = legacy.get((aliases.get(name, name), record["category"]), [])
            nearby = [d for d in choices if abs(d.latitude - record["latitude"]) < (0.3 if record["subtype"] == "national_park" else 0.03)
                      and abs(d.longitude - record["longitude"]) < (0.3 if record["subtype"] == "national_park" else 0.03)]
            if len(nearby) == 1:
                row = nearby[0]; choices.remove(row)
                adopted.append({"id": row.id, "name": row.name, "catalog_key": key})
            else:
                row = Destination(); db.session.add(row); stats["created"] += 1
        else: stats["updated"] += 1
        source, external_id = key.split(":", 1)
        # Categories on ranked destinations cannot change through an import.
        if row.id and row.category != record["category"]: raise ValueError(f"Category changed for {key}; explicit rank migration required")
        row.external_source, row.external_id = source, external_id
        for field in ("name", "category", "subtype", "state", "country", "country_code", "latitude", "longitude", "population", "prominence", "prominence_basis", "source_url", "source_license", "source_updated", "review_status"):
            setattr(row, field, record.get(field))
        row.search_name = normalized(" ".join([record["name"], record["country"], record.get("state") or ""] + record.get("aliases", [])))
        present = {r.region_key for r in row.regions}
        for region in record.get("regions", []):
            if region not in present: row.regions.append(DestinationRegion(region_key=region))
        by_key[key] = row
    db.session.flush()
    definitions_by_code = {b.code: b for b in Badge.query.all()}
    for b in definitions:
        row = definitions_by_code.get(b["code"])
        if row and (row.rule_config != b["rule"] or row.target_count != b["target_count"] or row.rule_type != b["rule_type"]):
            raise ValueError(f"Published challenge {b['code']} changed; use a new version/code to preserve earned awards")
        if row is None: row = Badge(code=b["code"]); db.session.add(row)
        for field in ("name", "description", "rule_type", "target_count", "series", "difficulty", "secret", "hint", "symbol", "version"):
            setattr(row, field, b.get(field, False if field == "secret" else 1 if field == "version" else None))
        row.rule_config = b["rule"]
    db.session.flush()
    return {**stats, "adopted_legacy": adopted, "patches": len(definitions), "countries": len(countries)}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--data-dir", type=Path, default=DATA)
    parser.add_argument("--apply", action="store_true", help="Commit the validated catalog; default is validation only")
    args = parser.parse_args()
    countries, places, definitions = load_snapshot(args.data_dir)
    print(f"Validated {len(places)} destinations and {len(definitions)} challenges")
    if args.apply:
        with create_app().app_context():
            try:
                result = import_snapshot(countries, places, definitions)
                db.session.commit()
            except Exception:
                db.session.rollback(); raise
            print(json.dumps(result, indent=2))
    else: print("No database changes. Pass --apply to import.")


if __name__ == "__main__": main()
