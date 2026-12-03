"""100 designed collection challenges, frozen to this catalog snapshot."""
import json
import csv
from .sources import DATA, digest
from patches import validate_rule


def build(places, countries):
    curated = {p.get("curated_name"): p for p in places if p.get("curated_name")}
    output, omitted = [], []

    def add(code, name, rule_type, target, rule, series, symbol="seal", description=None, secret=False, hint=None):
        validate_rule(rule_type, rule, target, {p["key"] for p in places}, set(countries))
        difficulty = "easy" if target <= 3 else "medium" if target <= 10 else "hard" if target <= 25 else "epic"
        output.append(dict(code=code, name=name, description=description or f"Visit and rate {target} distinct destinations in this collection.",
            rule_type=rule_type, target_count=target, rule=rule, series=series, difficulty=difficulty,
            symbol=symbol, secret=secret, hint=hint, version=1))

    def count(code, name, target, series, **filters):
        add(code, name, "visit_count", target, filters, series)

    def collection(code, name, names, series, minimum=2, secret=False, hint=None):
        members = [curated[name]["key"] for name in names if name in curated]
        missing = [name for name in names if name not in curated]
        if missing: omitted.append({"patch": code, "excluded_unresolved_names": missing})
        if len(members) < minimum: raise ValueError(f"{code}: only {len(members)} validated members, need {minimum}; missing {missing}")
        members = sorted(set(members))
        add(code, name, "destination_set", len(members), {"members": members}, series, secret=secret, hint=hint)

    # Greater Ithaca: approachable local loops and a longer personal grand tour.
    s="greater-ithaca"
    count("ithaca_first_weekend", "First Weekend in Ithaca", 3, s, regions=[s])
    count("ithaca_local", "Starting to Feel Local", 10, s, regions=[s])
    collection("ithaca_gorge_quad", "Gorge-ous Quartet", ["Ithaca Falls","Buttermilk Falls State Park","Robert H. Treman State Park","Taughannock Falls State Park"], s, minimum=4)
    collection("ithaca_falling_for_it", "Falling for Ithaca", ["Ithaca Falls","Lucifer Falls","Triphammer Falls"], s)
    collection("ithaca_campus_classics", "Campus Classics", ["Cornell University","McGraw Tower","Sage Chapel","Uris Library"], s)
    collection("ithaca_cornell_deep_dive", "Big Red Wanderer", ["Cornell University","McGraw Tower","Sage Chapel","Uris Library","Andrew Dickson White House","Beebe Lake","Cornell Botanic Gardens"], s, minimum=5)
    collection("ithaca_curious_minds", "Curious Minds", ["Herbert F. Johnson Museum of Art","Museum of the Earth","Sciencenter"], s, minimum=3)
    collection("ithaca_gardens_and_birds", "Leaves & Feathers", ["Cornell Botanic Gardens","Cornell Lab of Ornithology","Sapsucker Woods"], s)
    collection("ithaca_lake_break", "Take a Lake Break", ["Stewart Park","Allan H. Treman State Marine Park","Cayuga Nature Center"], s)
    collection("ithaca_curtain_call", "Ithaca Curtain Call", ["State Theatre of Ithaca","Hangar Theatre"], s)
    collection("ithaca_downtown_day", "Downtown Day Out", ["Ithaca Commons","Sciencenter","Ithaca Farmers Market"], s)
    collection("ithaca_two_campuses", "Two-Campus Tour", ["Cornell University","Ithaca College"], s)
    collection("ithaca_state_park_sampler", "Ithaca State Park Sampler", ["Buttermilk Falls State Park","Robert H. Treman State Park","Taughannock Falls State Park","Allan H. Treman State Marine Park"], s, minimum=3)
    count("ithaca_museum_duo", "A Little More Curious", 2, s, regions=[s], subtypes=["museum"])
    count("ithaca_green_six", "Six Shades of Green", 6, s, regions=[s], subtypes=["urban_park","state_park","forest","garden","nature_reserve"])
    count("ithaca_forest_bather", "Forest Bather", 3, s, regions=[s], subtypes=["forest"])
    collection("ithaca_lake_to_garden", "Lake to Garden", ["Beebe Lake","Cornell Botanic Gardens"], s)
    count("ithaca_waterfall_duo", "Follow the Water", 2, s, regions=[s], subtypes=["waterfall"])
    count("ithaca_twenty", "Ithaca, Twenty Ways", 20, s, regions=[s])
    collection("ithaca_grand_tour", "The Ithaca Collection", [p["curated_name"] for p in curated.values() if s in p["regions"]], s, minimum=20)

    s="nyc"
    count("nyc_first_bite", "First Bite of the Big Apple", 3, s, regions=[s])
    count("nyc_ten_stories", "Ten New York Stories", 10, s, regions=[s])
    count("nyc_city_regular", "City Regular", 25, s, regions=[s])
    collection("nyc_five_borough_sampler", "Five-Borough Sampler", ["Metropolitan Museum of Art","Brooklyn Museum","Unisphere","Bronx Zoo","Snug Harbor Cultural Center and Botanical Garden"], s, minimum=5)
    collection("nyc_skyline_trio", "Skyline Trio", ["Empire State Building","One World Trade Center","Chrysler Building"], s, minimum=3)
    collection("nyc_postcard", "New York Postcards", ["Statue of Liberty","Central Park","Brooklyn Bridge","Times Square","Grand Central Terminal"], s, minimum=5)
    collection("nyc_museum_mile", "A Mile of Art", ["Metropolitan Museum of Art","Solomon R. Guggenheim Museum","Cooper Hewitt, Smithsonian Design Museum","El Museo del Barrio"], s)
    collection("nyc_modern_art", "Modern State of Mind", ["Museum of Modern Art","Whitney Museum of American Art","Solomon R. Guggenheim Museum"], s)
    collection("nyc_local_stories", "The City's Stories", ["Tenement Museum","New York Transit Museum","Museum of the Moving Image"], s)
    collection("nyc_green_escapes", "Green Escapes", ["Central Park","Prospect Park","Bryant Park","Washington Square Park","High Line"], s)
    collection("nyc_east_river_bridges", "Across the East River", ["Brooklyn Bridge","Manhattan Bridge","Williamsburg Bridge"], s, minimum=3)
    collection("nyc_botanic_trio", "Botanic Boroughs", ["Brooklyn Botanic Garden","New York Botanical Garden","Queens Botanical Garden"], s)
    collection("nyc_island_hopper", "New York Island Hopper", ["Governors Island","Roosevelt Island","Ellis Island"], s)
    collection("nyc_stage_door", "Stage Door New York", ["Radio City Music Hall","Carnegie Hall","Apollo Theater"], s)
    collection("nyc_sacred_spaces", "Quiet in the City", ["St. Patrick's Cathedral","Cathedral of St. John the Divine","Trinity Church"], s)
    collection("nyc_places_of_memory", "Places of Memory", ["National September 11 Memorial & Museum","African Burial Ground National Monument","Stonewall National Monument"], s)
    collection("nyc_queens_day", "A Queens Kind of Day", ["Unisphere","Museum of the Moving Image","Gantry Plaza State Park"], s)
    collection("nyc_brooklyn_day", "Brooklyn in Bloom", ["Brooklyn Museum","Brooklyn Botanic Garden","Prospect Park"], s)
    collection("nyc_bronx_day", "Bronx Green Day", ["Bronx Zoo","New York Botanical Garden","Pelham Bay Park"], s)
    collection("nyc_unexpected_museums", "Beyond the Art Museum", ["New York Transit Museum","Intrepid Museum","Museum of the Moving Image"], s)

    s="california"
    count("california_first_five", "California Dreaming", 5, s, regions=[s])
    count("california_twenty_five", "Golden State Regular", 25, s, regions=[s])
    count("california_fifty", "Golden State of Mind", 50, s, regions=[s])
    collection("california_national_nine", "California's National Nine", ["Yosemite National Park","Joshua Tree National Park","Death Valley National Park","Sequoia National Park","Kings Canyon National Park","Lassen Volcanic National Park","Pinnacles National Park","Channel Islands National Park","Redwood National and State Parks"], s, minimum=9)
    collection("california_redwood_route", "Among Giants", ["Redwood National and State Parks","Muir Woods National Monument","Humboldt Redwoods State Park","Jedediah Smith Redwoods State Park"], s)
    collection("california_sf_icons", "San Francisco Postcards", ["Golden Gate Bridge","Alcatraz Island","Palace of Fine Arts","Coit Tower","Ferry Building"], s)
    collection("california_sf_museums", "Curious in San Francisco", ["de Young Museum","San Francisco Museum of Modern Art","Exploratorium","California Academy of Sciences"], s)
    collection("california_sf_gardens", "Golden Gate Greens", ["Japanese Tea Garden","Golden Gate Park","San Francisco Botanical Garden"], s)
    collection("california_la_icons", "Los Angeles, On Location", ["Hollywood Sign","Griffith Observatory","Hollywood Walk of Fame","Santa Monica Pier"], s)
    collection("california_la_art", "Art Under the Sun", ["Getty Center","Getty Villa","Los Angeles County Museum of Art","The Broad"], s)
    collection("california_la_curiosity", "LA Curiosity Cabinet", ["La Brea Tar Pits","California Science Center","Natural History Museum of Los Angeles County"], s)
    collection("california_san_diego", "San Diego Starter Pack", ["San Diego Zoo","Balboa Park","USS Midway Museum"], s)
    collection("california_aquariums", "Pacific Blue", ["Monterey Bay Aquarium","Aquarium of the Pacific","Birch Aquarium"], s)
    collection("california_big_sur", "Big Sur, Big Views", ["Bixby Creek Bridge","McWay Falls","Julia Pfeiffer Burns State Park"], s)
    collection("california_coastal_parks", "Coast With the Most", ["Point Lobos State Natural Reserve","Crystal Cove State Park","Leo Carrillo State Park"], s)
    collection("california_history", "California Chapters", ["Hearst Castle","California State Capitol","Mission Santa Barbara"], s)
    collection("california_desert", "Desert Detour", ["Joshua Tree National Park","Death Valley National Park","Anza-Borrego Desert State Park"], s)
    collection("california_big_trees", "Big Tree Energy", ["Sequoia National Park","Kings Canyon National Park","Calaveras Big Trees State Park"], s)
    collection("california_silicon_valley", "Silicon Valley Side Quest", ["Stanford University","Computer History Museum","Winchester Mystery House"], s)
    collection("california_theme_parks", "California Play Days", ["Disneyland","Universal Studios Hollywood","Knott's Berry Farm"], s)

    for target, name in [(1,"First Footstep"),(5,"Getting Out There"),(10,"Ten Places, Ten Stories"),(25,"Wander Habit"),(50,"A World of Memories"),(100,"The Hundred Club")]:
        count(f"journey_{target}",name,target,"milestones")
    for target in (3,10,25): count(f"cities_{target}",f"City Collector · {target}",target,"milestones",categories=["city"])
    for target in (3,5,10,25):
        add(f"countries_{target}",f"Passport Chapters · {target}","distinct_countries",target,{},"world",symbol="globe",description=f"Check in at destinations in {target} distinct countries or territories.")
    for target in (3,6):
        add(f"continents_{target}",f"Continental Drift · {target}","distinct_continents",target,{},"world",symbol="globe.americas",description=f"Check in on {target} distinct continents (GeoNames continent grouping).")
    for target,subtype,name in [(5,"museum","Museum Mood"),(10,"museum","Museum Marathon"),(5,"garden","Growing Places"),(5,"bridge","Bridge the Gap"),(5,"national_park","Park Passport")]:
        count(f"theme_{subtype}_{target}",name,target,"themes",subtypes=[subtype])

    # Explicit sovereign-country lists, NOT a live prefix query over changing labels.
    alphabet = {
        "A":"AF AL DZ AD AO AG AR AM AU AT AZ", "B":"BS BH BD BB BY BE BZ BJ BT BO BA BW BR BN BG BF BI",
        "C":"CV KH CM CA CF TD CL CN CO KM CR HR CU CY CZ",
        "D":"DK DJ DM DO CD", "E":"EC EG SV GQ ER EE SZ ET", "F":"FJ FI FR",
        "G":"GA GM GE DE GH GR GD GT GN GW GY", "I":"IS IN ID IR IQ IE IL IT CI",
        "J":"JM JP JO", "P":"PK PW PA PG PY PE PH PL PT PS"}
    for letter, codes in alphabet.items():
        members = codes.split()
        if any(not countries[code]["name"].startswith(letter) for code in members):
            raise ValueError(f"Country names changed in the {letter} collection; review its fixed membership")
        add("alphabet_"+letter.lower(),f"Around the World in {letter}","country_set",len(members),{"members":members},"alphabet",symbol="globe",description=f"Visit every country in this fixed {letter}-themed collection. See the checklist for the exact English-name convention.")
    # Uses the disclosed GeoNames English names: Democratic Republic of the
    # Congo is D, Ivory Coast is I, Eswatini is E. Exact checklists are frozen.
    collection("world_new_seven", "Seven Modern Wonders", ["Great Wall of China","Petra","Colosseum","Chichen Itza","Machu Picchu","Taj Mahal","Christ the Redeemer"], "world-collections", minimum=7)
    collection("world_paris", "Paris Postcards", ["Eiffel Tower","Louvre Museum","Notre-Dame de Paris","Arc de Triomphe","Musée d'Orsay"], "world-collections")
    collection("world_london", "London Calling", ["Tower of London","Tower Bridge","Big Ben","British Museum","Westminster Abbey"], "world-collections")
    collection("world_kyoto", "Kyoto in Three Stops", ["Fushimi Inari-taisha","Kiyomizu-dera","Kinkaku-ji"], "world-collections", minimum=3)
    collection("world_ancient", "Echoes of the Ancient World", ["Acropolis of Athens","Great Pyramid of Giza","Petra","Colosseum","Angkor Wat"], "world-collections")
    collection("secret_booked", "Booked & Busy", ["Uris Library","New York Public Library Main Branch"], "secret",secret=True,hint="Some of the best journeys start between the shelves.")
    collection("secret_screen_trip", "A Change of Scene", ["Museum of the Moving Image","Universal Studios Hollywood","Hollywood Sign"], "secret",secret=True,hint="Follow the story from one coast to the other.")
    collection("secret_coast_to_coast", "Coast to Coast", ["Golden Gate Bridge","Brooklyn Bridge"], "secret",secret=True,hint="Two coasts. Two iconic crossings.")
    add("secret_green_thumb","Green Thumb","visit_count",3,{"subtypes":["garden"]},"secret",secret=True,hint="A little green goes a long way.",symbol="leaf")
    add("secret_water_music","Water Music","visit_count",3,{"subtypes":["waterfall"]},"secret",secret=True,hint="Find a few places where the water does the talking.",symbol="water.waves")
    if len(output) != 100: raise ValueError(f"Expected 100 definitions, got {len(output)}")
    # No challenge should require a country or category absent from this release.
    represented = {p["country_code"] for p in places}
    continents = {countries[c]["continent"] for c in represented}
    for b in output:
        rule = b["rule"]
        if b["rule_type"] == "country_set" and not set(rule["members"]) <= represented: raise ValueError(f"Unrepresented countries in {b['code']}: {set(rule['members'])-represented}")
        if b["rule_type"] == "distinct_continents" and b["target_count"] > len(continents): raise ValueError("Unreachable continent target")
        if b["rule_type"] == "visit_count":
            eligible = [p for p in places if (not rule.get("regions") or set(p["regions"]) & set(rule["regions"])) and (not rule.get("subtypes") or p["subtype"] in rule["subtypes"]) and (not rule.get("categories") or p["category"] in rule["categories"])]
            if len(eligible) < b["target_count"]: raise ValueError(f"Unreachable target: {b['code']}")
    return output, omitted


def main():
    places = [json.loads(line) for line in (DATA / "destinations.jsonl").read_text().splitlines()]
    countries = {c["code"]: c for c in json.loads((DATA / "countries.json").read_text())}
    definitions, omitted = build(places,countries)
    (DATA / "patches.json").write_text(json.dumps(definitions, ensure_ascii=False, indent=2) + "\n")
    (DATA / "patch_design_notes.json").write_text(json.dumps(omitted, ensure_ascii=False, indent=2) + "\n")
    manifest = json.loads((DATA / "manifest.json").read_text())
    manifest.update(patch_count=len(definitions), countries_sha256=digest(DATA / "countries.json"), patches_sha256=digest(DATA / "patches.json"))
    (DATA / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    names = {p["key"]: p["name"] for p in places}
    with (DATA / "patches.csv").open("w", newline="") as file:
        writer = csv.DictWriter(file, fieldnames=["code","name","series","difficulty","target_count","rule_type","secret","requirements"])
        writer.writeheader()
        for b in definitions:
            members = b["rule"].get("members", [])
            readable = [names[m] if b["rule_type"] == "destination_set" else countries[m]["name"] for m in members]
            writer.writerow({**{key:b[key] for key in writer.fieldnames if key != "requirements"},
                             "requirements":"; ".join(readable) if members else json.dumps(b["rule"],ensure_ascii=False)})
    print(f"Created {len(definitions)} validated definitions; {len(omitted)} collections omit unresolved source candidates")


if __name__ == "__main__": main()
