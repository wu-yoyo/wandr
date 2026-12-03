# Wandr

A browser and iPhone travel journal backed by Flask: discover places, save a wishlist, rate every visit, compare favorites, follow travelers, and collect patches.

## Present the browser app

From this repository:

```sh
./run-demo.sh
```

Open **http://127.0.0.1:5050** and choose **Explore the demo**. No Xcode, Node, API keys, account setup, or location permissions are needed. Python 3.10+ is required. The launcher creates a Python virtual environment and installs dependencies on the first run; dependencies have already been installed in this workspace.

The browser and API run together on the same server. The bundled catalog contains **11,992 destinations and 100 collections**, with Ithaca, NYC, California, and worldwide discovery. Search and pagination query the full catalog, rather than just the account bootstrap.

The presentation uses `wandr_backend/instance/presentation.db`, separate from the normal `wandr.db`. Each demo session gets its own Alex account, sample visits, wishlist, and followed travelers. Visits and changes are saved in the database; the browser remembers its session across reloads. **Settings → Start a fresh demo** starts another isolated sample account. Existing data is preserved. Normal account registration and sign-in also work.

Leave the terminal running while presenting; use Ctrl+C when finished. If the port is occupied, run `./run-demo.sh --port 5051`. To open it from a phone on the same Wi-Fi, use `./run-demo.sh --host 0.0.0.0` and your Mac's local-network address, port 5050. This is a local presentation server, not a deployed public URL.

Map tiles need internet access. The app, destination catalog, rankings, and collections are served locally; lists and place pins remain usable if tiles cannot load. The browser never requests geolocation. The map follows the displayed results; zooming does not automatically expand the search area.

### A short presentation walkthrough

1. Open the demo and show Explore's map/list, regional chips, and full-catalog search.
2. Search **Taughannock Falls State Park**. Choose **Check in & rate**, a sentiment, and optional review/privacy.
3. Compare against your existing places. Try Undo, then confirm the resulting rank.
4. Saving completes **Gorge-ous Quartet**. Open its four-place checklist and view the patch on Jacket.
5. Show **My Places → Ranked**, **Wishlist**, and friends' shared reviews in **Activity**.
6. Reload the page to show that the data was saved. Settings can start a fresh demo for the next walkthrough.

The four tabs, cream/forest palette, rating sheets, jacket, and collection layouts follow the saved Figma reference. Desktop uses a sidebar and a map/list split; mobile uses bottom navigation. Embroidered patches are represented by vector symbols, not final custom artwork.

## The travel loop

- **Explore:** worldwide search, regional/category filters, pagination, interactive map, following filter, destination details, and wishlist.
- **Visit:** choose Liked it / It was fine / Didn't like it, optional review/date, and Friends / Only me. Compare with existing visits in the same category and sentiment, then confirm. Canceling before confirmation writes nothing.
- **My Places:** visited history, separate city/place rankings grouped by sentiment, and wishlist. Editing reranks; deleting closes gaps. A saved visit leaves the wishlist.
- **Activity:** followed travelers' shared visits/reviews, profiles, and follow/unfollow. Private visits are excluded by the server.
- **Jacket:** earned patches, collection progress, destination/country checklists, qualifying-place discovery, and secret hints. Earned awards survive visit deletion.

**All rated visits count toward patches, including past and private visits. No location verification is required.** Existing ranked history is backfilled once when the backend upgrades. The legacy `verified_checkin` field remains for compatibility; new self-reported visits never claim GPS verification.

Cities and points of interest are separate ranking categories. Each sentiment group has its own ordered list, without artificial numeric review scores. Comparisons use binary insertion with undo. The first visit in a group still requires a sentiment and final confirmation. There is no “rank later” path.

## Run the normal API and browser app

```sh
cd wandr_backend
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
python -m catalog.importer --apply
flask --app app run --port 5000
```

Open http://127.0.0.1:5000 and create an account. The normal server disables the demo-account endpoint. Set `DATABASE_URL` to use a different database. Existing data is preserved by additive upgrades. [API details](wandr_backend/README.md).

## Run the iPhone app

Open `wandr_frontend/Wandr.xcodeproj` in **Xcode 15 or newer**, choose the **Wandr** scheme and an **iOS 17+** simulator, and run. Choose **Explore the demo** for the separate, device-local fixture, or **Get started** to connect to the API. Simulator defaults to `http://127.0.0.1:5000`; use port 5050 to connect an account to the presentation server. A physical device needs your signing team and the Mac's local-network address.

Native check-ins also no longer request GPS. The optional map-centering button uses location. The native offline demo persists separately and has a smaller sample catalog. **The browser is the presentation target:** the native client's full-catalog search and new collection checklists still need the same API integration, and an actual iOS build/simulator walkthrough remains unverified because full Xcode is not installed here.

## Verification

```sh
wandr_backend/.venv/bin/python -m unittest discover -s wandr_backend/tests -v
swiftc -module-cache-path /tmp/wandr-swift-cache \
  wandr_frontend/Wandr_frontend_details/Models.swift \
  wandr_frontend/Wandr_frontend_details/DemoData.swift \
  wandr_frontend/Tests/TravelCoreTests.swift -o /tmp/wandr-core-tests
/tmp/wandr-core-tests
swiftc -frontend -parse wandr_frontend/Wandr_frontend_details/*.swift
```

The 35 backend tests cover authentication, privacy, ranking conflicts/concurrency, visit validation, patch awards without GPS, migration backfill, catalog/checklist filters, demo isolation, and serving browser assets. Swift core tests cover 5,151 insertion positions, undo, category isolation, edits, wishlist, patches, and persistence.

For actual Chrome browser checks, start `./run-demo.sh`, then run:

```sh
python3 wandr_web/tests/browser_smoke.py
python3 wandr_web/tests/browser_edges.py
```

This requires Playwright and Chrome (both available on the development Mac). `CHROME_PATH` overrides the executable; `WANDR_URL` overrides the server URL. It creates disposable presentation accounts, clicks through the actual UI/API, checks reload persistence and responsive layouts, and saves screenshots to `artifacts/browser-qa/` (ignored by Git).

## Remaining launch work

This is suitable for a local walkthrough after the checks above, not a completed production launch. A shared public link needs a hosted Flask service/database and HTTPS. Account recovery, throttling, production backups/migrations, larger feed/history pagination, and catalog/editorial review remain future work. Custom patch artwork and further visual refinement remain open. [Catalog sources, quality boundaries, and rebuild instructions](wandr_backend/catalog/README.md).
