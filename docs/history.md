# Analysis history

A snapshot is a saved copy of one analysis of one of your repositories, so you can come back to it later. Today the kinds are `dfd` (the data flow diagram) and `git` (the Git statistics). STRIDE and LINDDUN are planned: they are already shown as "Soon" in the interface and need only a new entry in the backend's kind registry (see "Adding a kind").

Code: `RepoPrint-Backend/app/services/history/` (storage, encryption, service), `app/routers/history.py` (endpoints) and `RepoPrint-Frontend/src/components/history/` (pages), `src/lib/api/history.ts` (client).

## What a user can do

- **Save snapshot** (on `/repositories/<repo>/history`): choose the analyses to keep. The server runs them now.
- **List** the snapshots of a repository, filtered by type. The list shows a summary of numbers and never opens the content.
- **Open** one: the Git statistics use the same Team and Hygiene view as the dashboard, and a DFD shows its counts, the diagram preview and a table of every component.
- **Delete** one. They also disappear when the repository is removed, when the account is deleted, and after the retention period.
- `GET /me/export` includes each snapshot's metadata and summary.

## Data model

One MongoDB collection, `analysis_snapshots`, one document per snapshot:

| Field | Stored as | Notes |
|---|---|---|
| `_id`, `user_id`, `repository_id` | text (UUIDs) | `user_id` and `repository_id` are the Postgres ids; every query filters on the owner |
| `kind`, `schema_version` | text, number | which analysis, and the version of its format |
| `created_at`, `expires_at` | date | `expires_at` has a TTL index, so MongoDB deletes the document by itself |
| `commit_sha`, `branch` | text or null | where the analysis was taken |
| `summary` | document, **plain** | counts only (nodes, edges, commits, contributors...), so the list needs no decryption |
| `crypto` | document | `key_id`, `wrapped_key`, `wrap_nonce`, `nonce`, `ciphertext` |
| `payload_bytes` | number | size of the compressed content |

The analysis itself (the full DFD graph, or the full Git activity) exists only inside `crypto.ciphertext`.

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

Other protections: every operation is scoped to the signed-in user in the storage layer, someone else's repository or snapshot is a 404, identifiers must be plain strings (no query operators), responses are `Cache-Control: no-store` (and the Next proxy now forwards that header), the client never sends content to store (the server produces it), saving is rate limited and capped per repository, and errors never include connection details, keys or content.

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
- Without the keys the stack still starts, but the history endpoints answer 503: nothing is ever stored unencrypted.
- The MongoDB service publishes no port. To inspect it, use `docker compose exec mongo mongosh`.
- The application user is created once, when the data volume is first created (`mongo/init-app-user.js`). If you add MongoDB to an existing setup that already has a `repoprint-mongo` volume, remove the volume or create the user by hand.

Limits (backend settings): `HISTORY_RETENTION_DAYS` (365), `HISTORY_MAX_PER_REPO` (50), `HISTORY_MAX_PAYLOAD_BYTES` (12 MiB), `HISTORY_RATE_LIMIT` / `HISTORY_RATE_WINDOW_SECONDS` (10 per 60 s).

## Rotating the master key

1. Add the new key next to the old one in `HISTORY_MASTER_KEYS` and set `HISTORY_ACTIVE_KEY_ID` to the new id. New snapshots use it at once; old ones still open.
2. From a checkout of `RepoPrint-Backend` (the script is not in the Docker image): `uv run python -m scripts.rotate_history_key --check`, then `uv run python -m scripts.rotate_history_key`.
3. When the report has no failures, remove the old key.

Rotation only re-wraps each snapshot's data key. The encrypted content is never read or rewritten, and each record is one guarded write, so a run can be repeated.

## Adding a kind

1. Add an entry to `KINDS` in `app/services/history/kinds.py`: how to normalize the result, which counts go in the plain `summary`, and where the commit and branch come from.
2. Add a producer to `PRODUCERS` in `app/routers/history.py`, calling the existing handler for that analysis (this keeps its rate limit, cache and private-repository access).
3. In the frontend, add the kind to `AVAILABLE_KINDS` (moving it out of `RESERVED_KINDS`) in `src/lib/api/history.ts`, its summary and detail rendering, and `describeSummary`.

## Tests

Backend: `uv run pytest`. The MongoDB tests empty their collection, so they only run when `MONGO_URL` is set and `MONGO_DB` ends in `_test`; CI provides one. Frontend: `pnpm test`. Compose: `scripts/check-history-compose.sh`.

## Not done yet

- STRIDE and LINDDUN snapshots (waiting for those analyses to be in `dev`).
- Comparing two snapshots.
- Automated SQL-backed ownership tests run only with a Postgres test database (CI has one).
