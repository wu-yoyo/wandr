"""Fetch licensed sources and build a bounded catalog. Run from backend: python -m catalog.build.

Population / Wikimedia sitelinks are discovery proxies, NOT tourism counts.
Raw responses are cached; normalized data is reviewable JSONL. No database writes.
"""
import argparse
from datetime import datetime, timezone
import io
import json
import math
import re
import time
import unicodedata
import zipfile
from .sources import DATA, fetch, sparql, digest

BASE = "https://download.geonames.org/export/dump/"
TYPES = {"Q33506": "museum", "Q207694": "museum", "Q46169": "national_park", "Q22698": "urban_park",
         "Q34038": "waterfall", "Q40080": "beach", "Q12280": "bridge", "Q167346": "garden",
         "Q43501": "zoo", "Q228178": "aquarium", "Q2416723": "theme_park", "Q4989906": "monument",
         "Q570116": "landmark", "Q23413": "castle", "Q839954": "archaeological_site",
         "Q16970": "church", "Q44613": "monastery", "Q24354": "theatre", "Q11303": "skyscraper"}
PREFIX = '''PREFIX wd: <http://www.wikidata.org/entity/>
PREFIX wdt: <http://www.wikidata.org/prop/direct/>
PREFIX wikibase: <http://wikiba.se/ontology#>
PREFIX bd: <http://www.bigdata.com/rdf#>
PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
PREFIX geo: <http://www.opengis.net/ont/geosparql#>
'''


def normalize(value):
    return "".join(c for c in unicodedata.normalize("NFKD", value).casefold() if not unicodedata.combining(c))


def rows(text):
    return [line.split("\t") for line in text.decode("utf-8-sig").splitlines() if line and not line.startswith("#")]


def geonames(limit):
    countries = {r[0]: {"code": r[0], "name": r[4], "continent": r[8]} for r in rows(fetch(BASE + "countryInfo.txt", "countryInfo.txt")) if len(r) > 16}
    admins = {r[0]: r[1] for r in rows(fetch(BASE + "admin1CodesASCII.txt", "admin1CodesASCII.txt"))}
    archive = zipfile.ZipFile(io.BytesIO(fetch(BASE + "cities15000.zip", "cities15000.zip")))
    candidates = rows(archive.read("cities15000.txt"))
    candidates = [r for r in candidates if r[6] == "P" and r[7] not in ("PPLX", "PPLH", "PPLQ", "PPLW") and r[8] in countries]
    candidates.sort(key=lambda r: (-int(r[14] or 0), int(r[0])))
    chosen = {r[0]: r for r in candidates[:limit]}
    for row in candidates:
        if row[7] == "PPLC" or (row[8] == "US" and row[10] in ("CA", "NY")):
            chosen[row[0]] = row
    places = {}
    for row in chosen.values():
        gid, name, ascii_name, aliases, lat, lon, _, feature, code, _, admin, *rest = row
        latitude, longitude = float(lat), float(lon)
        regions = []
        if code == "US" and admin == "CA": regions.append("california")
        if code == "US" and 42.2 < latitude < 42.65 and -76.75 < longitude < -76.2: regions.append("greater-ithaca")
        if code == "US" and admin == "NY" and name in ("New York City", "Brooklyn", "Queens", "The Bronx", "Staten Island", "Manhattan"): regions.append("nyc")
        places[f"geonames:{gid}"] = dict(key=f"geonames:{gid}", name=name, category="city", subtype="capital" if feature == "PPLC" else "city", state=admins.get(f"{code}.{admin}"),
            country_code=code, country=countries[code]["name"], latitude=latitude, longitude=longitude, population=int(row[14] or 0),
            prominence=round(min(100, math.log10(max(1, int(row[14] or 0))) * 12), 2), prominence_basis="population",
            source_url=f"https://www.geonames.org/{gid}/", source_license="CC-BY-4.0", source_updated=row[18], regions=regions,
            aliases=list(dict.fromkeys([ascii_name] + aliases.split(",")))[:20])
    return countries, places


def wikidata_query(scope, limit):
    # Direct recognized tourism classes keep the public endpoint query bounded.
    # Regional queries allow subclasses, starting with administrative membership.
    types = " ".join("wd:" + key for key in TYPES)
    if scope == "world":
        selector = f"VALUES ?type {{ {types} }} ?item wdt:P31 ?type; wdt:P625 ?coord; wikibase:sitelinks ?links. FILTER(?links >= 10)"
    elif scope == "greater-ithaca":
        selector = f'''SERVICE wikibase:around {{ ?item wdt:P625 ?coord. bd:serviceParam wikibase:center "Point(-76.50 42.44)"^^geo:wktLiteral; wikibase:radius "25". }}
        VALUES ?type {{ {types} wd:Q3918 wd:Q811979 wd:Q11315 wd:Q13226383 wd:Q39614 }}
        ?item wdt:P31/wdt:P279* ?type; wikibase:sitelinks ?links. FILTER(?links >= 1)'''
    else:
        location = "Q60" if scope == "nyc" else "Q99"
        selector = f"?item wdt:P131* wd:{location}; wdt:P625 ?coord; wikibase:sitelinks ?links. VALUES ?type {{ {types} }} ?item wdt:P31/wdt:P279* ?type. FILTER(?links >= 2)"
    return PREFIX + f'''SELECT ?item ?itemLabel ?coord ?countryCode ?links ?type WHERE {{
      {{ SELECT DISTINCT ?item ?coord ?links ?type WHERE {{ {selector} }} ORDER BY DESC(?links) ?item LIMIT {limit} }}
      ?item wdt:P17/wdt:P297 ?countryCode.
      SERVICE wikibase:label {{ bd:serviceParam wikibase:language "en". }}
    }}'''


def add_wikidata(bindings, places, countries, scope):
    for row in bindings:
        value = lambda key: row.get(key, {}).get("value", "")
        qid = value("item").rsplit("/", 1)[-1]
        name, code = value("itemLabel"), value("countryCode")
        coords = re.fullmatch(r"Point\(([-\d.eE+]+) ([-\d.eE+]+)\)", value("coord"))
        if not coords or not name or re.fullmatch(r"Q\d+", name) or code not in countries: continue
        longitude, latitude = map(float, coords.groups())
        if not (-90 <= latitude <= 90 and -180 <= longitude <= 180): continue
        key = f"wikidata:{qid}"
        region = [] if scope == "world" else [scope]
        if key in places:
            places[key]["regions"] = sorted(set(places[key]["regions"] + region))
            continue
        links = int(value("links"))
        places[key] = dict(key=key, name=name, category="point_of_interest", subtype=TYPES.get(value("type").rsplit("/", 1)[-1], "landmark"),
            country_code=code, country=countries[code]["name"], state="New York" if scope in ("nyc", "greater-ithaca") else "California" if scope == "california" else None,
            latitude=latitude, longitude=longitude, prominence=round(min(100, math.log10(links + 1) * 40), 2), prominence_basis="wikimedia_sitelinks",
            source_url=f"https://www.wikidata.org/wiki/{qid}", source_license="CC0-1.0", source_updated=datetime.now(timezone.utc).date().isoformat(),
            regions=region, sitelinks=links, aliases=[])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--city-limit", type=int, default=10000)
    parser.add_argument("--scopes", nargs="+", default=["greater-ithaca", "nyc", "california", "world"], choices=["greater-ithaca", "nyc", "california", "world"])
    args = parser.parse_args()
    DATA.mkdir(parents=True, exist_ok=True)
    countries, places = geonames(args.city_limit)
    (DATA / "countries.json").write_text(json.dumps(list(countries.values()), ensure_ascii=False, indent=2) + "\n")
    print(f"GeoNames: {len(places)} cities; {len(countries)} countries/territories", flush=True)
    failures = []
    for scope in args.scopes:
        before = len(places)
        try:
            result = sparql(wikidata_query(scope, 6000 if scope == "world" else 2000), "pois-" + scope + "-v1")
            add_wikidata(result, places, countries, scope)
            print(f"{scope}: {len(result)} source rows; {len(places) - before} new POIs", flush=True)
        except Exception as error:
            failures.append({"scope": scope, "error": str(error)})
            print(f"Source failed for {scope}: {error}", flush=True)
        # Respect the endpoint's temporary one-request-per-minute policy.
        if scope != args.scopes[-1]: time.sleep(65)
    path = DATA / "destinations.jsonl"
    with path.open("w") as output:
        for key in sorted(places): output.write(json.dumps(places[key], ensure_ascii=False, separators=(",", ":")) + "\n")
    report = dict(generated_at=datetime.now(timezone.utc).isoformat(), destination_count=len(places),
        city_count=sum(p["category"] == "city" for p in places.values()), poi_count=sum(p["category"] == "point_of_interest" for p in places.values()),
        regions={r: sum(r in p["regions"] for p in places.values()) for r in ("greater-ithaca", "nyc", "california")},
        sha256=digest(path), failures=failures, popularity_note="Population and Wikimedia sitelinks are discovery proxies, not visitor counts.",
        sources=[dict(name="GeoNames", url=BASE, license="CC-BY-4.0"), dict(name="Wikidata", url="https://www.wikidata.org/wiki/Wikidata:Data_access", license="CC0-1.0")])
    (DATA / "manifest.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2), flush=True)
    if failures: raise SystemExit("Partial catalog: review manifest before importing.")


if __name__ == "__main__": main()
