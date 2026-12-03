"""Curated landmark enrichment using the entity API, independent of WDQS.

Search candidates are accepted only with matching names/aliases, expected country,
and (for regional entries) coordinates inside the review region. Ambiguous or
missing entries go to review.json and never become made-up destination rows.
"""
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import hashlib
import json
import math
import re
from difflib import SequenceMatcher
from urllib.parse import urlencode
import zipfile
from .sources import DATA, CACHE, fetch, digest
from .build import geonames, normalize

API = "https://www.wikidata.org/w/api.php?"


def api(parameters, name):
    return json.loads(fetch(API + urlencode({"format": "json", "maxlag": 5, **parameters}), name))


def read_curated():
    path = DATA.parent / "curated_places.tsv"
    return [dict(zip(["region", "subtype", "name", "country_code"], line.split("|"))) for line in path.read_text().splitlines() if line and not line.startswith("#")]


def search(record):
    name = record["name"]
    result = api({"action": "wbsearchentities", "search": name, "language": "en", "limit": 5}, "search-" + hashlib.sha256(name.encode()).hexdigest()[:20] + ".json")
    if "error" in result: raise RuntimeError(result["error"])
    return record, [r["id"] for r in result.get("search", [])]


def entities(ids):
    result = {}
    missing = []
    for qid in sorted(set(ids)):
        path = CACHE / ("entity-" + qid + ".json")
        if path.exists(): result[qid] = json.loads(path.read_text())
        else: missing.append(qid)
    for offset in range(0, len(missing), 40):
        chunk = missing[offset:offset+40]
        key = hashlib.sha256("|".join(chunk).encode()).hexdigest()[:20]
        response = api({"action": "wbgetentities", "ids": "|".join(chunk), "props": "labels|aliases|claims|sitelinks", "languages": "en"}, "entities-" + key + ".json")
        if "error" in response: raise RuntimeError(response["error"])
        for qid, value in response.get("entities", {}).items():
            result[qid] = value
            (CACHE / ("entity-" + qid + ".json")).write_text(json.dumps(value))
        print(f"Entity batch {min(offset+40,len(missing))}/{len(missing)}", flush=True)
    return result


def claims(entity, property):
    return [claim["mainsnak"]["datavalue"]["value"] for claim in entity.get("claims", {}).get(property, [])
            if claim.get("rank") != "deprecated" and "datavalue" in claim.get("mainsnak", {}) and "P582" not in claim.get("qualifiers", {})]


def key_name(name):
    return re.sub(r"[^a-z0-9]", "", normalize(name)).removeprefix("the")


def in_region(region, latitude, longitude):
    if region == "greater-ithaca": return 42.15 <= latitude <= 42.7 and -76.85 <= longitude <= -76.15
    if region == "nyc": return 40.48 <= latitude <= 40.93 and -74.27 <= longitude <= -73.69
    if region == "california": return 32.5 <= latitude <= 42.1 and -124.5 <= longitude <= -114.1
    return True


def curated_landmarks(countries):
    records = read_curated()
    resolutions = json.loads((DATA.parent / "resolutions.json").read_text()) if (DATA.parent / "resolutions.json").exists() else {}
    title_overrides = json.loads((DATA.parent / "title_overrides.json").read_text()) if (DATA.parent / "title_overrides.json").exists() else {}
    matches = []
    direct = {}
    for offset in range(0, len(records), 40):
        titles = [title_overrides.get(r["name"], r["name"]) for r in records[offset:offset+40]]
        key = hashlib.sha256("|".join(titles).encode()).hexdigest()[:20]
        response = api({"action": "wbgetentities", "sites": "enwiki", "titles": "|".join(titles),
                        "props": "labels|aliases|claims|sitelinks", "languages": "en"}, "title-batch-v2-" + key + ".json")
        if "error" in response: raise RuntimeError(response["error"])
        for qid, entity in response.get("entities", {}).items():
            if not qid.startswith("Q"): continue
            (CACHE / ("entity-" + qid + ".json")).write_text(json.dumps(entity))
            title = entity.get("sitelinks", {}).get("enwiki", {}).get("title")
            if title: direct[title] = qid
            for alias in [entity.get("labels", {}).get("en", {}).get("value", "")] + [v["value"] for v in entity.get("aliases", {}).get("en", [])]:
                if alias in titles: direct.setdefault(alias, qid)
        print(f"Batch-resolved titles {min(offset+40,len(records))}/{len(records)}", flush=True)
    for name, title in title_overrides.items():
        if title in direct: direct[name] = direct[title]
    direct.update(resolutions)
    unresolved = [r for r in records if r["name"] not in direct]
    # Reuse already cached search results; search only titles not found in batches.
    with ThreadPoolExecutor(max_workers=3) as pool:
        for index, result in enumerate(pool.map(search, unresolved), 1):
            matches.append(result)
            if index % 10 == 0: print(f"Resolved fallback {index}/{len(unresolved)}", flush=True)
    matches.extend((r, [direct[r["name"]]]) for r in records if r["name"] in direct)
    data = entities([qid for _, qids in matches for qid in qids])
    country_ids = {v["id"] for e in data.values() for v in claims(e, "P17") if isinstance(v, dict) and "id" in v}
    country_entities = entities(country_ids)
    iso = {qid: claims(e, "P297") for qid, e in country_entities.items()}
    # Some constituent countries (e.g. Netherlands) put ISO codes on the
    # sovereign parent. Follow an explicit country claim only when code is absent.
    parents = entities([v["id"] for qid,e in country_entities.items() if not iso[qid] for v in claims(e,"P17") if isinstance(v,dict) and "id" in v])
    for qid,e in country_entities.items():
        if not iso[qid]: iso[qid] = [code for v in claims(e,"P17") if isinstance(v,dict) for code in claims(parents.get(v.get("id"),{}),"P297")]
    accepted, review = {}, []
    for record, candidates in matches:
        expected = key_name(record["name"])
        valid = []
        for qid in candidates:
            entity = data.get(qid, {})
            name = entity.get("labels", {}).get("en", {}).get("value", "")
            aliases = [v["value"] for v in entity.get("aliases", {}).get("en", [])]
            labels = [key_name(n) for n in [name] + aliases]
            coords = claims(entity, "P625")
            codes = {code for c in claims(entity, "P17") if isinstance(c, dict) for code in iso.get(c.get("id"), [])}
            if not coords or record["country_code"] not in codes: continue
            fix = next((c for c in coords if c.get("globe", "").endswith("Q2") and in_region(record["region"], c["latitude"], c["longitude"])), None)
            if fix is None: continue
            if expected not in labels and resolutions.get(record["name"]) != qid and record["name"] not in title_overrides: continue
            valid.append((qid, entity, name, aliases, fix))
        if len(valid) != 1:
            review.append({**record, "candidates": [{"id": q, "label": data.get(q, {}).get("labels", {}).get("en", {}).get("value"), "coordinates": claims(data.get(q, {}), "P625")[:1]} for q in candidates], "reason": "ambiguous" if len(valid) > 1 else "no validated match"})
            continue
        qid, entity, name, aliases, fix = valid[0]
        key = "wikidata:" + qid
        regions = [] if record["region"] == "world" else [record["region"]]
        links = len(entity.get("sitelinks", {}))
        accepted[key] = dict(key=key, name=name, curated_name=record["name"], category="point_of_interest", subtype=record["subtype"],
            country_code=record["country_code"], country=countries[record["country_code"]]["name"],
            state="New York" if record["region"] in ("nyc", "greater-ithaca") else "California" if record["region"] == "california" else None,
            latitude=fix["latitude"], longitude=fix["longitude"], prominence=round(min(100, math.log10(links + 1) * 40), 2),
            prominence_basis="wikimedia_sitelinks", source_url=f"https://www.wikidata.org/wiki/{qid}", source_license="CC0-1.0",
            source_updated=str(entity.get("lastrevid", "")), source_revision=entity.get("lastrevid"),
            regions=regions, aliases=list(dict.fromkeys([record["name"]] + aliases))[:20], sitelinks=links,
            geonames_ids=[str(v) for v in claims(entity, "P1566")], review_status="curated_identity")
    return accepted, review


def regional_nature(countries, existing):
    # Supplement curated landmarks with state/national parks, named beaches,
    # museums, and nature reserves. Exclude historical/closed records and tiny
    # generic playgrounds. GeoNames has no visitor-popularity metric for these.
    if not (CACHE / "US.zip").exists():
        fetch("https://download.geonames.org/export/dump/US.zip", "US.zip")
    archive = zipfile.ZipFile(CACHE / "US.zip")
    feature_types = {"MUS": "museum", "BCH": "beach", "FRST": "forest", "FLLS": "waterfall", "GDN": "garden", "ZOO": "zoo", "RESN": "nature_reserve", "MNMT": "monument"}
    names = {}
    ids = {gid for p in existing.values() for gid in p.get("geonames_ids", [])}
    for p in existing.values():
        for name in [p["name"], p.get("curated_name", "")] + p.get("aliases", []): names.setdefault(key_name(name), []).append(p)
    result, duplicates = {}, []
    with archive.open("US.txt") as source:
        for line in source:
            r = line.decode().rstrip("\n").split("\t")
            if len(r) < 19: continue
            lat, lon = float(r[4]), float(r[5])
            region = "california" if r[10] == "CA" else "greater-ithaca" if r[10] == "NY" and in_region("greater-ithaca", lat, lon) else "nyc" if r[10] == "NY" and r[11] in {"005", "047", "061", "081", "085"} else None
            if not region: continue
            subtype = feature_types.get(r[7])
            if r[7] == "PRK":
                if re.search(r"\bnational park\b", r[1], re.I):
                    # California's nine parks already have reviewed Wikidata
                    # identities; don't add aggregate/alternate park records.
                    continue
                elif re.search(r"\bstate (park|beach|historic|natural|marine)", r[1], re.I): subtype = "state_park"
                elif region == "greater-ithaca": subtype = "urban_park"
                else: continue
            if not subtype or re.search(r"historical|closed|dissolved|disolved|former|playground|cemetery|pool|\bfield\b|sports complex|alumni|ranger district|land use area|forest service", r[1], re.I): continue
            nearby = [p for p in names.get(key_name(r[1]), []) if abs(p["latitude"]-lat) < 0.15 and abs(p["longitude"]-lon) < 0.15]
            if not nearby:
                # A near-identical name + subtype + tight location match can
                # resolve source spelling variants such as Alan/Allan Treman.
                nearby = [p for p in existing.values() if p["subtype"] == subtype and abs(p["latitude"]-lat) < 0.015 and abs(p["longitude"]-lon) < 0.015 and SequenceMatcher(None,key_name(r[1]),key_name(p["name"])).ratio() >= 0.94]
            if r[0] in ids or nearby:
                duplicates.append({"geonames_id": r[0], "name": r[1], "matched": nearby[0]["key"] if nearby else "Wikidata P1566"}); continue
            key = "geonames:" + r[0]
            p = dict(key=key, name=r[1], category="point_of_interest", subtype=subtype, country_code="US", country=countries["US"]["name"], state="California" if region == "california" else "New York",
                latitude=lat, longitude=lon, prominence=0, prominence_basis="unranked_regional_source", source_url=f"https://www.geonames.org/{r[0]}/", source_license="CC-BY-4.0", source_updated=r[18], regions=[region], aliases=[r[2]], review_status="source_imported")
            result[key] = p
            names.setdefault(key_name(r[1]), []).append(p)
    return result, duplicates


def main():
    countries, cities = geonames(10000)
    accepted, review = curated_landmarks(countries)
    print(f"Validated {len(accepted)} curated landmarks; {len(review)} require review", flush=True)
    regional, duplicates = regional_nature(countries, accepted)
    places = {**cities, **regional, **accepted}
    DATA.mkdir(parents=True, exist_ok=True)
    path = DATA / "destinations.jsonl"
    with path.open("w") as output:
        for key in sorted(places): output.write(json.dumps(places[key], ensure_ascii=False, separators=(",", ":")) + "\n")
    (DATA / "countries.json").write_text(json.dumps(list(countries.values()), ensure_ascii=False, indent=2) + "\n")
    (DATA / "review.json").write_text(json.dumps(review, ensure_ascii=False, indent=2) + "\n")
    (DATA / "deduplicated.json").write_text(json.dumps(duplicates, ensure_ascii=False, indent=2) + "\n")
    report = dict(generated_at=datetime.now(timezone.utc).isoformat(), destination_count=len(places), city_count=len(cities),
        curated_landmarks=len(accepted), regional_source_pois=len(regional), poi_count=len(accepted)+len(regional),
        regions={r: sum(r in p["regions"] for p in places.values()) for r in ("greater-ithaca", "nyc", "california")},
        excluded_pending_review=len(review), deduplicated=len(duplicates), sha256=digest(path), failures=[],
        popularity_note="City population and Wikimedia sitelinks are discovery proxies, not visitor counts. Unranked regional records are not represented as popular or manually verified.",
        sources=[dict(name="GeoNames cities15000 and US dump", url="https://download.geonames.org/export/dump/", license="CC-BY-4.0"), dict(name="Wikidata entity API", url="https://www.wikidata.org/wiki/Wikidata:Data_access", license="CC0-1.0")])
    (DATA / "manifest.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2), flush=True)


if __name__ == "__main__": main()
