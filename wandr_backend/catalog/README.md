# Destination catalog and collection challenges

This is an initial searchable catalog, not a claim to know the world's most visited 100,000 places. Global city discovery uses population as a proxy. Curated landmarks use Wikimedia sitelink counts as a notability proxy. Supplementary regional records have no popularity score and are explicitly marked `source_imported`.

The checked-in `data/manifest.json` contains the actual record counts, source licenses, exclusion counts and destination checksum. `data/destinations.jsonl` is the normalized catalog. `data/patches.json` contains the fixed, versioned challenge definitions. No API keys or paid services are required.

## Sources and attribution

- **GeoNames**: https://www.geonames.org/ — [Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/). Uses `cities15000.zip`, `countryInfo.txt`, `admin1CodesASCII.txt`, and selected records from `US.zip`. Source files: https://download.geonames.org/export/dump/ . City selection retains the 10,000 largest eligible populated places, national capitals, and extra New York/California cities. Some municipalities and boroughs are separate source entities; this is not a list of unique metro areas.
- **Wikidata**: https://www.wikidata.org/ — [CC0](https://creativecommons.org/publicdomain/zero/1.0/). Curated place identities, coordinates, country claims and sitelinks are fetched from the [entity API](https://www.wikidata.org/wiki/Wikidata:Data_access), with source identities and snapshot checksums recorded (revision IDs are retained when provided by the API response). English labels and aliases are checked against the intended names; countries and regional coordinates must agree. The data does not include scraped travel-guide descriptions or copied photos.
- Regional editorial references: [Visit Ithaca](https://www.visitithaca.com/things-to-do/attractions/), [New York State tourism](https://www.iloveny.com/places-to-go/new-york-city-guide/spotlight-new-york-city/), [Visit California national parks](https://www.visitcalifornia.com/things-to-do/national-parks/). These inform the emphasis, not statistical popularity rankings.

Display GeoNames attribution in clients that expose this catalog. Attribution and per-record source/license fields are included in API responses, and `/catalog/sources` provides the credit links.

## Rebuild and import

Run from `wandr_backend` using its Python environment:

```sh
python -m catalog.enrich
python -m catalog.challenges
python -m catalog.importer          # validate only
python -m catalog.importer --apply  # one transactional upsert
```

The first rebuild needs network access. Raw downloads are cached under `catalog/.cache/` (ignored by Git); `WANDR_CATALOG_CACHE` overrides that location. To rebuild from scratch, use a new cache directory. `catalog.enrich` uses batched Wikipedia-title entity lookups, then a small number of name-search fallbacks. It downloads the GeoNames city/lookup files and uses the US extract for regional nature destinations. No live API request fetches upstream data.

`catalog.build` is the optional SPARQL route for broader global POI research. The public query service reported an outage/rate limit during this release; the published snapshot uses the working entity API instead. A partial/failed SPARQL build is marked in its manifest and cannot be imported. Re-run `catalog.enrich` to produce the supported release snapshot.

`curated_places.tsv` is the intended editorial shortlist. Unresolved or ambiguous records go to `data/review.json`, **not** to the published catalog. `resolutions.json` records manually reviewed Wikidata IDs where the expected name differs from the source label. `data/deduplicated.json` records GeoNames records suppressed because they matched a curated identity or another regional record. Exact keys are unique. Name-and-location matching also avoids duplicate starter destinations and preserves their visit IDs. Broader fuzzy duplicate review is still worthwhile before a public launch.

Imports never delete missing upstream destinations, visits, ratings or earned awards. Existing ranked destinations cannot change category through an import. Imports reject invalid coordinates, unknown licenses/country codes, invalid collection members and changed published rules. To materially change a published challenge, publish a new code (with a new version) instead of moving its finish line.

## Patch rules

There are 100 collection definitions in this release design:

- 20 Greater Ithaca challenges
- 20 NYC challenges
- 20 California challenges
- 20 general travel, city, country, continent, and theme milestones
- 10 country-alphabet collections
- 5 named international landmark collections
- 5 secret discoveries

Starter individual-place patches remain separate; importing the catalog does **not** generate thousands of one-place badges. These are backend rules with names, hints, difficulty, series and symbol metadata—not 100 finished embroidered image assets.

`destination_set`: explicit catalog keys, with a fixed required count. `country_set`: explicit ISO country codes. `visit_count`: unique destinations, optionally filtered by regions, subtypes, categories or countries. `distinct_countries` and `distinct_continents`: diversity counts using country metadata. The previous starter rule types remain supported.

Progress uses **rated visits with completed rankings**, including past and private visits. No location verification is required. A destination contributes once; repeated edits cannot farm progress. Country collections count distinct country codes, not city counts. Earned awards persist if visits are later removed. Secret names, rules and members are withheld until earned; hints remain visible.

Alphabet collections use the frozen, disclosed GeoNames English names (for example, Ivory Coast under I and Democratic Republic of the Congo under D), and exclude dependent territories from the named alphabet lists. General country milestones count countries **and territories**, matching the catalog's ISO-style geographic coverage. Continent milestones use GeoNames' six inhabited-continent grouping; Oceania is one region. Countries themselves are geographic metadata, not fake point-of-interest pins to rank against museums.

## Remaining data work

Coordinates are source reference points; broad parks, islands, and long landmarks do not have imported boundary polygons. Visits are self-reported; location is not used to validate patch eligibility. Opening hours, closures, accessibility, ticket rules and safe public access are not verified by this import. `curated_identity` means identity/name/country/location were checked against sources, not that somebody visited and audited the destination. Review records and source-imported regional POIs before treating them as an editorial recommendation list.

Global landmark coverage is intentionally smaller than city coverage. Future expansion should add reviewed POIs in country/region batches, retain source identities and licenses, add spatial boundaries, and adopt an actual audience/visitation metric only when a suitable licensed dataset is available.
