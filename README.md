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

Map tiles need internet access. The app, destination catalog, rankings, and collections are served locally; lists and place pins remain usable if tiles cannot load. The browser never requests geolocation. Panning and zooming automatically load the visible map area. Numbered clusters represent every matching destination in that area, independently of the 30-row list page. Tap a cluster to zoom in; overlapping destinations can be opened in a checklist. World view covers the entire catalog. The area shortcuts move the camera without locking discovery to a region.

### A short presentation walkthrough

1. Open the demo and show Explore's map/list, pan/zoom discovery, World view, and full-catalog search.
2. Search **Taughannock Falls State Park**. Choose **Check in & rate**, a sentiment, and optional review/privacy.
3. Compare against your existing places. Try Undo, then confirm the resulting rank.
4. Saving completes **Gorge-ous Quartet**. Open its four-place checklist and view the patch on Jacket.
5. Show the rank-derived scores in **My Places → Ranked**, then **Activity → Everyone / Following**. Like a post, add a comment, or share it with another traveler. Open the bell to see notifications.
6. Reload the page to show that the data was saved. Settings can start a fresh demo for the next walkthrough.

The four tabs, cream/forest palette, rating sheets, jacket, and collection layouts follow the saved Figma reference. Desktop uses a sidebar and a map/list split; mobile uses bottom navigation. Embroidered patches are represented by vector symbols, not final custom artwork.

## The travel loop

- **Explore:** worldwide search, category filters, optional area shortcuts, paginated lists, an interactive map with viewport discovery and clusters, following filter, destination details, and wishlist.
- **Visit:** choose Liked it / It was fine / Didn't like it, optional review/date, and Public / Followers / Only me. New visits default to Public. Compare with existing visits in the same category and sentiment, then confirm. Canceling before confirmation writes nothing.
- **My Places:** every saved visit has a rank and calculated score, with separate city/place rankings grouped by sentiment. Editing reranks; deleting closes gaps. Unvisited wishlist entries have no rank yet.
- **Activity:** Everyone and Following feeds, profiles, likes, comments, and direct shares to another traveler's inbox or a copied post link. Public posts and interactions are visible to all signed-in accounts; followers-only and private visits retain their access restrictions.
- **Notifications:** a persistent inbox and red unread dot for followed travelers' new rankings/rerankings, likes/comments on your posts, and shares sent to you. Checks every 15 seconds while the browser is visible and on return to the app; these are in-app notifications, not OS push alerts.
- **Jacket:** earned patches, collection progress, destination/country checklists, qualifying-place discovery, and secret hints. Earned awards survive visit deletion.

**All rated visits count toward patches, including past and private visits. No location verification is required.** Existing ranked history is backfilled once when the backend upgrades. The legacy `verified_checkin` field remains for compatibility; new self-reported visits never claim GPS verification.

Cities and points of interest are separate ranking categories. Scores are derived from position within your category and sentiment: **Liked 6.8–10.0**, **Mid 3.3–6.7**, **Didn't like 0–3.0**. Two or more visits are spread evenly from the upper bound at rank 1 to the lower bound at the last rank; a lone visit uses the midpoint (8.4, 5.0, or 1.5). Scores round to one decimal and recalculate when the order changes. Comparisons use binary insertion with undo. The first visit still requires a sentiment and final confirmation. There is no “rank later” path. A one-time upgrade fills missing legacy ranks without changing their privacy.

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

Open `wandr_frontend/Wandr.xcodeproj` in **Xcode 15 or newer**, choose the **Wandr** scheme and an **iOS 17+** simulator, and run. Choose **Try the offline demo** for the separate, device-local fixture, or **Start your journey / Sign in** to connect to the API. Simulator defaults to `http://127.0.0.1:5000`; use port 5050 to connect an account to the presentation server. A physical device needs your signing team and the Mac's local-network address.

The native app now uses the same catalog and social endpoints as the website:

- **Explore:** worldwide text search, World view, Jump to Ithaca/NYC/California, city/place and Following filters, viewport-based clustered maps, and paginated lists. Search opens a worldwide results list; the map and non-search lists browse the current area. Tapping clusters zooms in; overlapping pins can be browsed as a list.
- **Activity:** Everyone/Following feeds, reviews filter, searchable travelers and profiles, likes, paginated comments, comment deletion, direct shares to inboxes, and system sharing of web post links. Privacy is enforced by the backend.
- **Notifications:** an inbox, explicit Mark read, and a red unread dot. Polls every 15 seconds while active and when returning to the app; no OS push notifications.
- **Collections and Jacket:** a dedicated Collections tab, series/earned filters, secret hints, destination/country checklists, qualifying-place maps, tappable jacket patches, and progress. My Places retains mandatory comparisons and position-derived scores.
- **Account:** Keychain sign-in, remembered server address, and the same persisted visits/wishlist/rankings as the web when using the same account **and backend URL**.

Check-ins do not request GPS; only optional map centering uses location. The offline demo remains a small, separate device-local sample. Its visits, likes, and comments persist locally; live sharing, notifications, and the full catalog require signing in. A native Share link opens the web post; Universal Links into the iOS app are not configured.

**Validation limit:** full Xcode is not installed on this machine. Swift core/API/network tests and source parsing have been run, but the final iOS build and simulator/device walkthrough still need Xcode. Before presenting: build the Wandr scheme, sign in against the running backend, search for Tokyo, pan/zoom and use Jump to, rate a visit, then verify it after relaunch. With a second account, check a public post’s likes/comments/share and the first account’s unread inbox. Open a collection and its checklist/map. Test both a phone-sized screen and keyboard dismissal.

## Verification

```sh
wandr_backend/.venv/bin/python -m unittest discover -s wandr_backend/tests -v
swiftc -module-cache-path /tmp/wandr-swift-cache \
  wandr_frontend/Wandr_frontend_details/Models.swift \
  wandr_frontend/Wandr_frontend_details/DiscoveryModels.swift \
  wandr_frontend/Wandr_frontend_details/DemoData.swift \
  wandr_frontend/Tests/TravelCoreTests.swift -o /tmp/wandr-core-tests
/tmp/wandr-core-tests
swiftc -frontend -parse wandr_frontend/Wandr_frontend_details/*.swift
```

Native API contracts use a **temporary in-memory backend** with the bundled catalog; they do not modify your saved databases:

```sh
wandr_backend/.venv/bin/python -B wandr_frontend/Tests/export_api_fixtures.py /tmp/wandr-native-fixtures
swiftc -module-cache-path /tmp/wandr-swift-cache \
  wandr_frontend/Wandr_frontend_details/Models.swift \
  wandr_frontend/Wandr_frontend_details/DiscoveryModels.swift \
  wandr_frontend/Wandr_frontend_details/DemoData.swift \
  wandr_frontend/Tests/NativeAPITests.swift -o /tmp/wandr-native-api-tests
/tmp/wandr-native-api-tests /tmp/wandr-native-fixtures
swiftc -module-cache-path /tmp/wandr-swift-cache \
  wandr_frontend/Wandr_frontend_details/Models.swift \
  wandr_frontend/Wandr_frontend_details/DiscoveryModels.swift \
  wandr_frontend/Wandr_frontend_details/DemoData.swift \
  wandr_frontend/Wandr_frontend_details/AppStore.swift \
  wandr_frontend/Tests/NativeNetworkTests.swift -o /tmp/wandr-native-network-tests
/tmp/wandr-native-network-tests
```

These tests check real API response decoding, complete worldwide cluster coverage, dateline queries, posts/comments, notification counts, country/destination checklists, secret redaction, query encoding, bearer authentication, HTTP errors, and offline social persistence. Network tests intercept requests in-process.

The 50 backend tests cover authentication, privacy, ranking conflicts/concurrency, position-derived score bands, public feeds, likes/comments/shares, notification ownership/read state, migration backfill, patch awards without GPS, catalog/checklist filters, complete map coverage and clustering, dateline bounds, demo isolation, and serving browser assets. Swift core tests cover 5,151 insertion positions, score recalculation, undo, category isolation, edits, wishlist, patches, and persistence.

For actual Chrome browser checks, start `./run-demo.sh`, then run:

```sh
python3 wandr_web/tests/browser_smoke.py
python3 wandr_web/tests/browser_edges.py
python3 wandr_web/tests/browser_map.py
python3 wandr_web/tests/browser_social.py
```

This requires Playwright and Chrome (both available on the development Mac). `CHROME_PATH` overrides the executable; `WANDR_URL` overrides the server URL. It creates disposable presentation accounts, clicks through the actual UI/API, checks reload persistence and responsive layouts, and saves screenshots to `artifacts/browser-qa/` (ignored by Git).

## Remaining launch work

This is suitable for a local walkthrough after the checks above, not a completed production launch. A shared public link needs a hosted Flask service/database and HTTPS. Account recovery, throttling, production backups/migrations, personal-history pagination, social moderation/reporting, and catalog/editorial review remain future work. Custom patch artwork and further visual refinement remain open. [Catalog sources, quality boundaries, and rebuild instructions](wandr_backend/catalog/README.md).
