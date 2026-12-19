# AI.md — Development Workflow for AI Agents

Guidance for AI coding agents working in this repository. Read this before making changes.

## What this project is

**Jebat** is the C2 (command & control) server for Badang implants. Rust/axum backend with three protocol listeners (HTTPS, DNS, SMB), a React web UI, an operator CLI, and an implant-config builder. Named after Hang Jebat — the warrior who takes command.

> **Jawatan:** Jebat **Panglima** — *the Commander*. This repo is the C2; it commands the implants.

Part of the five-repo red-team framework. The server **must speak the exact wire protocol** that Badang's `src/comms/` implements — any drift between the two breaks checkin/tasking.

---

## Build & Test Commands

This is a Cargo **workspace** with two members: `server` (crate `jebat-panglima`) and `cli` (crate `jebat-cli`). Run from the repo root.

```bash
# Build everything (workspace)
cargo build --release

# Build just the server
cargo build --release -p jebat
# Build just the operator CLI
cargo build --release -p jebat-cli

# Server binary is `target/release/jebat` (NOT `jebat-server` — the README is wrong here)
# CLI binary is `target/release/jebat-cli`

# Tests (protocol round-trip tests live in server/src/tests.rs)
cargo test

# Lint / format
cargo clippy --all-targets -- -D warnings
cargo fmt --check
```

**Run the server:**

```bash
# one-time: init the SQLite DB
./target/release/jebat init-db --config config/jebat.toml

# start (listeners + REST API + web UI)
./target/release/jebat serve --config config/jebat.toml
```

Subcommands: `serve` and `init-db` (defined in `server/src/main.rs`). The server auto-initializes the DB on `serve` too, but `init-db` is explicit.

**Web UI** (optional, built separately):

```bash
cd web && npm install && npm run build && cd ..
```

---

## Architecture

```
jebat-panglima/
├── server/                 Rust backend (crate: jebat, bin: jebat)
│   └── src/
│       ├── main.rs         Entrypoint — clap subcommands (serve, init-db)
│       ├── config.rs       TOML config structs (ServerConfig, ListenerConfig)
│       ├── state.rs        AppState (shared db, task queue, event bus, files)
│       ├── protocol/       wire.rs (framing) + crypto.rs (RC4) + tasks.rs (TaskType)
│       ├── listeners/      https.rs, dns.rs, smb.rs
│       ├── core/           implants.rs, taskqueue.rs, events.rs, filestore.rs
│       ├── storage/        db.rs (SQLite via rusqlite bundled)
│       ├── api/            REST + WebSocket endpoints (mod.rs assembles the router)
│       │   └── campaigns.rs  Campaign Builder (POST /api/campaigns/build, GET /api/campaigns/artifacts)
│       └── tests.rs        wire-protocol round-trip tests
├── cli/                    Operator CLI (crate: jebat-cli, bin: jebat-cli)
│   └── src/                main.rs (clap) + client.rs (API client) + repl.rs (REPL)
├── web/                    React + TypeScript dashboard
├── config/                 jebat.toml + profiles/
└── Cargo.toml              workspace root
```

Key facts:

- **Config** is loaded via `config::Config::load(path)` → TOML. `ListenerConfig` has `protocol`, `bind`, `port`, `beacon_path`, `result_path`, `tls_cert`, `tls_key`, `rc4_key`, `domain`. `rc4_key` is **hex-encoded** (decoded via `hex::decode`).
- **Listeners are per-protocol async tasks** spawned in `main.rs`. Each protocol has its own framing:
  - HTTPS: axum routes on `beacon_path`/`result_path`, RC4 body, TLS via rustls.
  - SMB: TCP with 4-byte LE length framing.
  - DNS: UDP, subdomain encoding `c.<hex>.<domain>` / `r.<hex>.<domain>`, TXT response.
- **State is `AppState`** (in `state.rs`) — cloned into each listener/task via `tokio::spawn`.
- **Events** flow through an internal broadcast channel (`core/events.rs`) pushed to the web UI over WebSocket.

---

## The Wire Protocol Contract (CRITICAL)

`server/src/protocol/{wire,crypto,tasks}.rs` must stay **byte-for-byte identical** to Badang's `src/comms/protocol.rs` (and its `rc4_crypt` in `src/payload/encrypt.rs`). If you change one, mirror it in the other repo immediately — the two are tested together in Tuah's kill chain.

- **RC4** (KSA + PRGA) encrypts the entire message body with a shared hex key. `crypto.rs` has `encrypt`/`decrypt` (both just `rc4_crypt`).
- **Three message types:**
  - Checkin `0x01`: `[1B][16B agent_id][4B LE hostname_len][hostname][4B LE sleep_ms]`
  - Task list `0x02`: `[1B][4B LE count]` then per task `[4B LE id][1B type][4B LE data_len][data]`
  - Result `0x03`: `[1B][16B agent_id][4B LE task_id][1B success][4B LE output_len][output]`
- **11 task types** (`TaskType` enum in `protocol/tasks.rs`, `#[repr(u8)]`): Nop=0, Shell=1, SleepChange=2, Exit=3, FileUpload=4, FileDownload=5, CredDump=6, LateralMove=7, Exfil=8, SocksConnect=9, PortForward=10. Must match Badang's `TaskType` ordering exactly.

**Do not reorder, rename, or renumber `TaskType` variants** — the byte values are the wire contract. Adding a new task type means adding it to *both* `jebat-panglima/server/src/protocol/tasks.rs` *and* `badang-pahlawan/src/comms/protocol.rs` (and the dispatch in `badang-pahlawan/src/comms/task.rs`).

---

## Conventions

- **API pattern:** every endpoint is a `pub fn routes(state: AppState) -> Router` assembled in `api/mod.rs`. JWT auth via `api/auth.rs`.
- **Storage:** SQLite via `rusqlite` (bundled) in `storage/db.rs`; binary blobs (loot, uploads) go to the filesystem via `core/filestore.rs`.
- **Error handling:** `Result<T, String>` everywhere (no `anyhow`/`thiserror` in the hot path) — return `Err(format!(...))`.
- **Logging:** `tracing` (`info!`/`warn!`/`error!`). The HTTPS listener logs checkins; the SMB/DNS listeners publish events but log less — don't assume silence means no checkin (check the `implants` table or events instead).

---

## Testing with Badang + Tuah

The full loop (build Badang → start Jebat → detonate in Tuah sandbox → verify checkin) is orchestrated by `tuah-bendahara/killchain.sh` and `tuah-bendahara/test.sh`. Those scripts generate their own temp `jebat.toml` with an HTTPS **and** SMB listener.

Gotchas when testing the checkin loop:

1. **Badang's HTTPS/WinINet channel does not work under Wine** (Wine's `wininet.dll` TLS is incomplete — WinINet error 12029). The sandbox checkin test uses the **SMB channel** (raw TCP, works under Wine). On real Windows, HTTPS works fine.
2. The RC4 key must match between the Jebat listener config and the Badang implant `--comms-key`. Default everywhere: `aabbccddee112233`.
3. Jebat's SMB listener publishes `implant_checkin` via the event bus but does **not** emit an `info!` log line for checkins — verify checkins by querying the `implants` table or the API, not the log.

---

## Campaign Builder

The **Builder** web page + `/api/campaigns/build` endpoint drive the staged
multi-stage build (encrypt → host → deliver) with no command line.

- `POST /api/campaigns/build` — takes `{ stage_key, stage_url?, c2_host, c2_port?,
  c2_channel?, kasturi_server? }`, XOR-encrypts a **pre-built** `implant.exe`
  (in-process, byte-identical to Badang's `xor_encrypt`), hosts it in the
  `payloads_dir`, emits a VBS wrapper if a `stager.exe` is present, and returns
  the artifact list + URLs.
- `GET /api/campaigns/artifacts` — lists files in the `payloads_dir`.
- `/payloads/*` — static serve route for the payloads dir (stage-2 blobs, stager,
  wrapper). Wired via `nest_service` in `api/mod.rs`.

**Prerequisite:** the heavy `cargo build` (implant + baked stager) needs the
Rust+mingw toolchain, so it's **not** done in the endpoint — `implant.exe` (and
optionally `stager.exe`) must be pre-built and placed in the `payloads/` dir (or
a sibling `badang-pahlawan` repo, which `locate_implant()` searches). The endpoint does
the toolchain-free part: encrypt, host, and wrap.

The XOR key here is the **stage key** (raw string), distinct from the RC4 comms
key (hex). See `badang-pahlawan/docs/generate-flow.md` for the full flow.

---

## Verification Checklist (before you finish)

- [ ] `cargo build --release` (workspace) succeeds
- [ ] `cargo test` passes (wire-protocol round-trip tests)
- [ ] `cargo clippy --all-targets -- -D warnings` is clean
- [ ] Any `protocol/` change is mirrored in `badang-pahlawan/src/comms/protocol.rs` (and vice versa)
- [ ] Any new `TaskType` variant is added to both repos' enums + dispatch
- [ ] New API endpoints use the `routes(state) -> Router` pattern and are wired in `api/mod.rs`
- [ ] Config structs have serde `default` for optional fields (so old configs don't break)
