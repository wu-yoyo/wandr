# Wandr API

Python 3.10+, Flask 3, Flask-SQLAlchemy 3. Install `requirements.txt`, run `python seed.py`, then `flask --app app run`. The app factory accepts a configuration dictionary for tests. The default database is `instance/wandr.db`; `DATABASE_URL` overrides it.

## Accounts

`POST /auth/register` with `username`, `display_name`, and `password` creates an account and returns `{token, user}`. Usernames contain 3–30 letters, digits or underscores; passwords contain 8–128 characters. `POST /auth/login` takes username/password. Authenticated requests use `Authorization: Bearer <token>`. Sessions expire after 30 days; token hashes and password hashes are stored on the server. `POST /auth/logout` revokes the current token. The iOS app stores credentials in Keychain; the browser stores its session token in local storage.

The old `POST /users` is a registration alias and now requires a password. Legacy users without a password cannot sign in; this deliberately does not expose an unauthenticated account-claim flow. Use a new account for development or provision a password through a trusted administrative process.

## Read data

- `GET /destinations?q=&category=&state=&country=&region=&subtype=&bbox=&sort=prominence&page=1&per_page=30` — public, paginated, max 100 per page.
- `GET /following/destinations` — authenticated paginated discovery among followed travelers’ shared visits; accepts normal destination filters.
- `GET /destinations/<id>` — public destination details.
- `GET /sync` — authenticated own visits, wishlist IDs, current user, followed people, shared activity, destination catalog, patch definitions/progress/awards. The catalog portion is bounded to 200 starter destinations plus places referenced by personal visits, wishlist, the latest 100 followed visits, and legacy individual patches. `catalog.has_more` signals that clients must use `/destinations` for additional browsing and search.
- `GET /people?q=` — authenticated username discovery, capped at 100.
- Legacy `GET /users/<id>`, `/wishlist`, `/following`, `/badges` are restricted to the authenticated owner. The old unauthenticated map route and write-by-user-ID routes have been removed.

## Save a rated visit

`PUT /visits/<destination_id>` creates or replaces your one current visit/rating for that place:

```json
{
  "sentiment": "good",
  "notes": "A peaceful afternoon walk.",
  "audience": "public",
  "visited_at": "2026-12-02",
  "mode": "past",
  "rank_position": 2,
  "expected_order": [12, 8, 3]
}
```

Sentiments: `good`, `neutral`, `bad`. Audiences: `public` (all signed-in accounts), `friends` (followers), `private` (owner only). Modes: `past`, `checkin`, `edit`. Reviews are optional and limited to 280 Unicode code points. Dates cannot be in the future.

`expected_order` contains the ordered **destination IDs** in your same category/sentiment group, excluding the destination being saved. `rank_position` is the final one-based insertion position after pairwise comparisons, between 1 and group size + 1. For the first item use `expected_order: []` and position 1. Missing sentiment or ranking fields returns 400; outdated group order returns 409. The client must refresh and restart comparisons on conflict. An edit of a removed visit returns 409.

The server validates all fields before writing, reindexes both affected groups when sentiment changes, removes the place from the wishlist, and awards eligible patches in one transaction. SQLite mutations use `BEGIN IMMEDIATE`; other database engines lock the authenticated user's row. Check-in submissions are idempotent for the current visit and awards. `DELETE /visits/<id>` removes your visit and closes rank gaps. Earned patches remain collected after deletion.

Check-ins are self-reported. `mode: "checkin"` uses the same required rating/comparison fields and does **not** require a `location` object. Both current and past visits earn patches, including private visits. Location payloads sent by old clients are ignored and not stored. The legacy `verified_checkin` response remains for compatibility: old true values are preserved, but new self-reported visits are false and this flag never determines patch eligibility.

## Wishlist and following

`PUT /wishlist/<destination_id>` saves an unvisited place; `DELETE` removes it. Both are idempotent. Visited places cannot be wishlisted.

`PUT /following/<user_id>` follows a traveler; `DELETE` unfollows. The compatibility `/sync` activity includes public and followers-only visits from followed accounts. Changing a visit to private removes it from other accounts' subsequent API responses, including old post links, comments, and notifications.

## Ranked posts and notifications

Own visits and social posts expose `score`, `group_size`, and `post_id`. Scores use the author's full category/sentiment group, including private visits: good 6.8–10, neutral 3.3–6.7, bad 0–3. For a group of size `n > 1`, `score = high - (high - low) * (rank - 1) / (n - 1)`; singletons use the midpoint. Values round half-up to one decimal and are computed on read, so inserts, rerankings, sentiment changes and deletion cannot leave stale stored scores.

All social endpoints require authentication and check the underlying visit's current visibility:

- `GET /feed?scope=all|following&reviews=true&page=1&per_page=30` — paginated posts ordered by latest edit; public discovery or followed travelers. Private visits are excluded.
- `GET /people/<id>/posts` — shared profile and paginated posts.
- `GET /posts/<id>` — author, scored visit, counts, and viewer's liked state.
- `PUT /posts/<id>/like`, `DELETE /posts/<id>/like` — idempotent like/unlike; repeated likes do not spam notifications.
- `GET /posts/<id>/comments`, `POST /posts/<id>/comments` with `{ "text": "..." }` — paginated comments, 1–1,000 characters.
- `DELETE /posts/<id>/comments/<comment_id>` — comment author or post owner only.
- `POST /posts/<id>/shares` with `{ "recipient_id": 123 }` — one persistent share per post/sender/recipient; recipient must have access. This is an in-app share, not external messaging. Browser links use `/?post=<id>` and open after authentication.
- `GET /notifications` — paginated inbox, unread count, latest visible notification ID. Ranking events notify followers; likes/comments notify the post owner; shares notify their recipient. No self-notifications.
- `PUT /notifications/read` with `{ "ids": [1, 2] }` or `{ "through_id": 42 }` — marks only the current user's specified notifications; later arrivals remain unread.

New browser/native visits default to public; existing privacy is preserved. Interactions and counts are visible to every viewer allowed to see the post. `VisitPost` has one row per current visit, with `PostLike`, `PostReply`, `PostShare`, and `Notification` rows cascading on deletion. Browser notification polling runs every 15 seconds while visible and when returning to the app; OS push is not implemented.

## Patches and schema

`Badge` definitions are independent of destination records. Starter rules: `destination` (rule value is a destination ID), `total_visits`, `subtype_visits`, `state_visits`. New collection rules: `destination_set`, `country_set`, `visit_count`, `distinct_countries`, `distinct_continents`, with validated JSON definitions and immutable published membership. **Rated visits** with completed rankings advance patch progress, including past and private visits. `UserBadge` persists earned awards, including when a visit is later deleted. Legacy `Post`/`Comment` tables remain intact; the new social endpoints use ranked visit posts.

`migrations.upgrade()` adds password hashes, visit privacy, check-in status, and session storage to the original schema without deleting data. Existing visits default to private and unverified. `upgrade_visit_policy()` performs a one-time award backfill for existing ranked visits, without modifying historical verification flags. `upgrade_ranked_social()` normalizes every legacy category/sentiment group, preserves existing order with ID tie-breaking, appends null ranks, backfills visit posts and eligible awards, and records a one-time marker. It does not change privacy or generate historical notifications. New API writes always require ranks. These upgrades target the known original schema; they are not a general migration framework.

## Tests and deployment boundaries

```sh
python -m unittest discover -s tests -v
```

Tests use temporary databases and do not alter the checked-in database. Production deployment still needs HTTPS, request throttling, account recovery, operational migrations/backups, personal-history pagination, and moderation/reporting. Use a production WSGI server rather than Flask's development server.


## Destination catalog and collection challenges

See [catalog/README.md](catalog/README.md) for data selection, attribution, quality boundaries, rebuilding and importing. The release count is recorded in `catalog/data/manifest.json`; the challenge list is available as both JSON and CSV. The importer defaults to validation only; use `python -m catalog.importer --apply` to perform a transactional upsert.

- `GET /catalog/sources` — GeoNames/Wikidata attribution and license URLs.
- `GET /catalog/countries` — country/territory codes, English names and continent codes.
- `GET /catalog/regions` — named region keys and destination counts.
- `GET /destinations?region=greater-ithaca&category=point_of_interest` — regional discovery.
- `GET /destinations?country=US&state=California&subtype=museum` — combined filters.
- `GET /destinations?bbox=-74.27,40.48,-73.69,40.93` — map viewport in west,south,east,north order. West greater than east crosses the antimeridian.
- `GET /destinations?review_status=curated_identity` — source-checked shortlist, excluding unranked regional additions.
- `GET /patches?series=greater-ithaca&earned=true&page=1&per_page=30` — authenticated paginated progress.
- `GET /patches/<id>` — authenticated checklist, matched members and destination/country details. Secret requirements remain hidden until earned.
- `GET /patches/<id>/destinations` — authenticated paginated qualifying destinations, including combined filters and fixed collection membership. Add `following=true` for followed travelers’ shared visits. Locked secrets return 404.

Map clients add `map=true&zoom=<0..20>` to the destination, following-destination, or patch-destination endpoints, with the current `bbox`. The normal list remains paginated. The additional `map` object includes all matching destinations as individual pins or counted clusters, plus exact total/city/place counts and result bounds. Cluster counts sum to the full matching total; list pagination never drops map destinations. A 64-pixel grid in Web Mercator splits as zoom increases. For oversized bounds the grid adapts to return at most 500 features without losing counts. The current implementation reads slim coordinate rows for the matching viewport; a future catalog of millions will need database spatial aggregation/indexing. Global text searches can omit `bbox`, fit the returned bounds, then query the visible area at the new zoom. Longitudes in returned bounds can exceed 180 to keep dateline-crossing results contiguous.

`prominence` is a discovery proxy based on population or Wikimedia coverage, not measured tourism popularity. Geographic imported destinations expose `catalog_key`, country code, regions, source URL/license, prominence basis and review status. Source credits must remain visible in clients.

The existing SwiftUI demo remains independent. The native live-client catalog browsing still needs to adopt the paginated search/viewport endpoints; `/sync` deliberately does not return every catalog destination. Its original 200-place bootstrap and personal ranking references remain compatible.

## Browser presentation

`GET /` serves `wandr_web/index.html`; `/assets/*` serves bundled browser assets. `GET /health` verifies database connectivity. `GET /app-config` reports whether the server permits presentation accounts.

From the repository root, `./run-demo.sh` starts `presentation.py` on loopback port 5050 with a separate `instance/presentation.db` and the bundled catalog. `POST /demo/start` only exists operationally when `PRESENTATION_MODE` is explicitly enabled; it otherwise returns 404. Each call creates a synthetic sample traveler with a normal hashed bearer session and independent saved visits. The fixture's friend accounts use random passwords. There are no hardcoded production passwords, authentication bypasses for ordinary accounts, or external API keys. Restarting the server preserves demo data. Starting a fresh demo signs out the current session and creates another account; it does not erase anyone else's data.

The browser uses the real API for authentication, catalog discovery, wishlist, ranked visits, follows/activity, patch progress and checklists. All assets except online map tiles are served locally; no frontend build step is needed.
