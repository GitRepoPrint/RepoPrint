# Analysis history

Every time you open a repository's dashboard, RepoPrint saves that analysis, so you can come back to it later. An entry is a **whole analysis**: the data flow diagram and the Git statistics, saved as the JSON the page itself works from (stored as BSON, encrypted), and shown by the very same pages as a live analysis. There are no types, tabs or save buttons. STRIDE and LINDDUN are planned and will become more parts of the same entry (see "Adding a part").

Code: `RepoPrint-Backend/app/services/history/` (storage, encryption, service), `app/routers/history.py` (endpoints) and `RepoPrint-Frontend/src/components/history/` (pages), `src/lib/api/history.ts` (client), `src/lib/history-record.ts` (when to save).

## What happens

- **Saving is automatic.** Opening the dashboard of a repository that is yours builds the full diagram in the browser (configuration, plus the code when the code analysis service is available) and sends it to the backend, which adds the Git statistics itself and stores the entry. Nothing is shown to the user.
- **Not repeated.** The same commit is not saved again within an hour (`HISTORY_MIN_INTERVAL_MINUTES`) when the earlier entry already has both parts. The frontend checks the entry summaries first, so a visit that saves nothing does not even build the diagram. A new commit, or a later visit, saves a new entry.
- **Rolling.** A repository keeps its latest `HISTORY_MAX_PER_REPO` (50) entries; when full, the oldest one makes room, so the automatic save never stops working. Entries also expire after `HISTORY_RETENTION_DAYS` (365).
- **If the diagram cannot be built** (no network to GitHub, no access), the Git statistics are still saved, and a later visit can save a fuller entry. A failure to save is never shown on the dashboard.
- **The History page** (`/repositories/<repo>/history`, linked from the dashboard header) is one list: when, commit, a line per part, and when it expires. Entries can be deleted.
- **Opening an entry** shows the real dashboard, not a copy of it. The saved data is handed to the same `DashboardView` and the same full-diagram page that a live analysis uses, so both look and behave the same: the same tabs, the same diagram preview, the same "Edit DFD in Full Canvas", the same Team and Hygiene view, the same PDF export. The only differences, on purpose: a note at the top saying it is a saved copy (when it was saved, the commit, when it expires), no "Scan Now" (there is nothing to scan), the back button goes to the history, and nothing is recorded again. The full diagram lives at `/repositories/<repo>/history/<id>/dfd`; edits made there are kept in the browser under a key per saved copy, so they never touch the live diagram.
- Entries are also removed when the repository is removed or the account is deleted, and `GET /me/export` lists their metadata and summary.

## Data model

One MongoDB collection, `analysis_snapshots`, one document per entry:

| Field | Stored as | Notes |
|---|---|---|
| `_id`, `user_id`, `repository_id` | text (UUIDs) | `user_id` and `repository_id` are the Postgres ids; every query filters on the owner |
| `kind`, `schema_version` | text, number | always `analysis` today |
| `created_at`, `expires_at` | date | `expires_at` has a TTL index, so MongoDB deletes the document by itself |
| `commit_sha`, `branch` | text or null | from the Git statistics |
| `summary` | document, **plain** | `parts` (which parts the entry has) and counts per part, so the list needs no decryption |
| `crypto` | document | `key_id`, `wrapped_key`, `wrap_nonce`, `nonce`, `ciphertext` |
| `payload_bytes` | number | size of the compressed content |

The analysis itself exists only inside `crypto.ciphertext`, as `{dfd: {overview, detail, partial}, git}`:

- `dfd.overview`: the diagram inferred from the repository's configuration (what the DFD tab shows first), `dfd.detail`: the graph from the code analysis when there was one (or `null`), and `dfd.partial`: whether some files could not be read. They are kept apart, exactly as the page uses them, so the saved page goes through the same code as the live one (it combines them itself, and derives the same notices and counts).
- `git`: the Git statistics the dashboard is built from.

Only the current format (`schema_version` 2) is listed and opened. Entries from earlier versions of this feature (per-type entries, or a single merged diagram) are ignored and expire on their own; they can be removed with `db.analysis_snapshots.deleteMany({schema_version: {$ne: 2}})`.

## How the content is protected

BSON is only an encoding: anyone with `bsondump` can read it. The privacy comes from encryption.

1. The content is serialized as BSON and compressed with zlib. The size limit is checked before compressing and again while decompressing, so a small file that expands hugely (a zip bomb) is refused.
2. A fresh random 256-bit **data key** encrypts it with AES-256-GCM.
3. The data key is itself encrypted ("wrapped") with the **master key** named by `HISTORY_ACTIVE_KEY_ID`, taken from `HISTORY_MASTER_KEYS`. Master keys live only in the environment, never in the database.
4. Both encryptions bind an **AAD** made of the snapshot id, the user id, the kind and the schema version. A ciphertext copied to another record or user fails to open.

Consequences:

- A database dump, a backup or someone browsing MongoDB sees ciphertext and the numeric summary, nothing else.
- **It does not protect against someone who has both the database and the master keys**, for example a compromised backend. That is the limit of any application-level encryption.
- Reading a snapshot is the only moment the content is decrypted, and that read is audited (`history.read`, with ids only).

Other protections: every operation is scoped to the signed-in user in the storage layer, someone else's repository or entry is a 404, identifiers must be plain strings (no query operators), responses are `Cache-Control: no-store` (and the Next proxy forwards that header), saving is rate limited and the history is capped per repository, and errors never include connection details, keys or content.

**What the client may send.** The Git statistics are always produced by the server and anything the client sends for them is ignored. The diagram is the exception: it is built in the browser (the configuration and the code are merged there; the server cannot rebuild it), so it arrives in the request body. It is therefore validated strictly before anything is stored: both graphs (the overview and the code detail) must have the right shape, unique component ids, connections only between components that exist, a known producer and a size limit, and they must be about the repository the entry belongs to (the Git statistics are checked the same way). Fields the schema does not know are kept as they came, so the saved view matches what was seen. A user can only put data in their own history, never in anyone else's, and the diagram is rendered as text by React.

## Setup

Add these to `.env` (names are in `.env.example`):

```sh
MONGO_ROOT_PASSWORD=...        # administrator, never used by the application
MONGO_APP_PASSWORD=...         # the backend's own user (readWrite on the history database only)
HISTORY_MASTER_KEYS=k1:<key>   # id:key[,id:key...]
HISTORY_ACTIVE_KEY_ID=k1
```

- Use only letters and digits in the two passwords: the backend receives its password inside a connection URL.
- Generate a master key with `python -c "import os,base64; print(base64.b64encode(os.urandom(32)).decode())"`.
- The keys are required: `docker compose` refuses to start without them. A backend started without Docker and without the keys answers 503 on the history endpoints: nothing is ever stored unencrypted.
- The MongoDB service publishes no port. To inspect it, use `docker compose exec mongo mongosh`.
- The application user is created once, when the data volume is first created (`mongo/init-app-user.js`). If you add MongoDB to an existing setup that already has a `repoprint-mongo` volume, remove the volume or create the user by hand.

Limits (backend settings): `HISTORY_RETENTION_DAYS` (365), `HISTORY_MAX_PER_REPO` (50, the oldest makes room), `HISTORY_MIN_INTERVAL_MINUTES` (60, the same commit is not saved again before then; 0 turns it off), `HISTORY_MAX_PAYLOAD_BYTES` (12 MiB), `HISTORY_RATE_LIMIT` / `HISTORY_RATE_WINDOW_SECONDS` (10 per 60 s).

## Rotating the master key

1. Add the new key next to the old one in `HISTORY_MASTER_KEYS` and set `HISTORY_ACTIVE_KEY_ID` to the new id. New snapshots use it at once; old ones still open.
2. From a checkout of `RepoPrint-Backend` (the script is not in the Docker image): `uv run python -m scripts.rotate_history_key --check`, then `uv run python -m scripts.rotate_history_key`.
3. When the report has no failures, remove the old key.

Rotation only re-wraps each snapshot's data key. The encrypted content is never read or rewritten, and each record is one guarded write, so a run can be repeated.

## Adding a part

An entry is made of parts (`dfd`, `git`). To add one (STRIDE, LINDDUN):

1. Add an entry to `PARTS` in `app/services/history/kinds.py`: how to validate and normalize it, which counts go in the plain `summary`, and which repository, commit and branch it is about.
2. Give `record_snapshot` in `app/routers/history.py` the data for it: either produce it on the server with the existing handler (keeps its rate limit, cache and private-repository access), or take it from the request body like the diagram.
3. In the frontend, teach `src/lib/api/history.ts` its summary and payload, `describeParts` how to show it, and the saved page what to render in its tab.

## Tests

Backend: `uv run pytest`. The MongoDB tests empty their collection, so they only run when `MONGO_URL` is set and `MONGO_DB` ends in `_test`; CI provides one. Frontend: `pnpm test`. Compose: `scripts/check-history-compose.sh`.

## Not done yet

- STRIDE and LINDDUN as parts of the entry (both now run in the frontend; the entry does not store them yet).
- Comparing two entries.
- The SQL-backed ownership test runs only with a Postgres test database (CI has one).
- Opening the dashboard of a repository for the first time runs the code analysis in the background so the entry has the full diagram. It is cached for 10 minutes and rate limited by the server, but it is real work on every visit that records something.
