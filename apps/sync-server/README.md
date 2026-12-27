# Personal BBPlayer cloud sync — local development

This is a separate Go/SQLite operation-log service for the existing macOS and Android personal applications. It is not the inherited Cloudflare backend. The backend and native Android library have passed local builds/tests; the port-free cross-client integration test also passed. No AWS deployment, live HTTPS or physical-device connection has been tested.

## Scope

- Transport version 1 transfers existing network-playlist entries/order, song source metadata, app-local likes and explicit lyric selections. Both client engines still resolve concurrent edits and project the same library data.
- The server stores causal operations and per-device delivery acknowledgements transactionally. Unknown actor events, operation-ID/sequence collisions, missing dependencies, conflicting source ownership and non-portable fields are rejected. Offline devices can catch up; acknowledged operations are retained (no automatic tombstone/log compaction).
- Each request identifies its configured realm and device actor. Device-specific tokens are verified by SHA-256 hashes using constant-time comparison. The initial registration configuration accepts hashes only, not plaintext tokens. No real credentials, certificates or addresses are created by the code in this checkout.
- Direct HTTPS with standard client trust; no insecure certificate bypass, forwarding trust, or redirects. Server requests are authenticated before body processing, with bounded requests, pages, timeouts and authenticated-device rate limiting. TLS at this stage terminates in the Go server.
- Clients store user-provided profiles in their protected credential stores. Connection creates a protective backup and retains the existing actor and local database. Cloud and LAN transports are mutually exclusive. They use different peer IDs/ACK scopes. Do not use the LAN rebaseline operation to connect to the cloud.
- Audio, original file paths, download/cache contents, history, playback progress, preferences, Bilibili credentials and automatic playback handoff are outside this first transport iteration.

## Prerequisites and local tests

Go 1.22 or newer (official toolchain from https://go.dev/dl/) and modernc.org/sqlite v1.34.5 (pure-Go SQLite driver, https://pkg.go.dev/modernc.org/sqlite). The pinned module and its dependency checksums are now recorded in go.mod and go.sum. Reuse the existing module cache; do not run an online Go dependency command automatically.

Once the toolchain and dependencies have been approved and provisioned, run the following from repository root:

    (cd apps/sync-server && GOTOOLCHAIN=local GOPROXY=off GOFLAGS=-mod=readonly go test ./...)

The test handler uses in-process HTTP recorders and fixed fake credentials, not listeners, accounts or externally usable tokens. Tests cover shared Mac/Android fixture interoperability, upload/download and replay, restart, invalid TLS/authentication/realm, transactional rejection, historical import, bounded pagination, revocation, source ownership conflicts, rollback witnesses and premature acknowledgement rejection. The full Go tests, go vet and race tests passed with the cached toolchain on 2026-12-27. There is no implicit dependency installation in this project.

## Port-free cross-client integration

The opt-in Swift test launches the Go test binary over stdin/stdout and calls the Android production JavaScript sync state machine using its SQLite projection fixture. It uses a temporary, marked fixture directory and fixed synthetic test identities; it never starts the Go listener, accesses the live library or creates real credentials. The HTTP handler receives a synthetic TLS marker, so the fixture is not a real TLS/HTTP network test. Native Android HTTPS and platform credential/backup integration still require real-device acceptance.

From the repository root, with already cached Go/Swift/Node dependencies:

    work=$(mktemp -d)
    (cd apps/sync-server && GOTOOLCHAIN=local GOPROXY=off GOFLAGS=-mod=readonly go test -c -o "$work/cloud-bridge")
    BBPLAYER_TEST_BRIDGE_BIN="$work/cloud-bridge" BBPLAYER_TEST_NODE="$(command -v node)" \
      swift test --package-path apps/macos --skip-update --disable-automatic-resolution --disable-prefetching \
      --filter CloudSyncIntegrationTests

The integration test removes its temporary SQLite databases. The compiled test binary remains at `$work/cloud-bridge` until the temporary directory is removed. Ordinary Go and Node test runs skip the opt-in bridge/peer case.

## Protocol

POST /v1/cloud/sync, HTTPS only:

- Headers: Authorization: Bearer (provisioned-device-token), X-BBPlayer-Device: (local-sync-actor).
- Body: version 1, serverID (realm UUID), deviceID (local actor UUID), operations, acknowledged (IDs previously received and committed), revision (the complete locally applied actor/sequence vector), and confirmed (latest locally server-confirmed operation ID per actor, at most 64). All are required; use empty arrays/object when appropriate.
- Response: version 1, deviceID and actor (both realm UUID), operations, acknowledged (submitted and committed IDs), remaining.
- Request maximum 2 MiB; operation maximum 1 MiB; preferred page payload 128 KiB except a single larger operation, at most 200 operations/ACKs. Clients poll incrementally and acknowledge only after the local commit. Every submitted ID must be acknowledged exactly once in a successful response. Incoming operations and upload acknowledgements are committed together; incomplete or colliding pages roll back. An HTTP 409 must stop the conflicted transfer, not silently replace the library. The server rejects client vectors behind its known acknowledged history, and rejects confirmed IDs missing from its own log. This detects acknowledged rollback, not arbitrary database tampering or every divergent history. The updated cloud request is intentionally incompatible with the earlier undeployed implementation; update all three components together. The LAN protocol is unchanged.

The Go command requires an explicit private config file, database path, and existing HTTPS certificate/key files. It defaults to a loopback listen address; it will never create a certificate, token or realm. The server does not enable a proxy or modify firewall rules. Configuration fields: realmID, devices (object keyed by actor UUID, values containing tokenSHA256 and optional importActors). Provisioning and revocation are administrator configuration changes followed by an explicitly authorized service restart. The client disconnect only removes its local profile, not the server's authorization. Keep all configuration, credentials, database, backups and TLS files outside tracked source. No real configuration example is committed.

## Migration and later deployment gates

1. Inventory current server resources and choose HTTPS endpoint/certificate strategy. No changes to existing WireGuard, proxy routing or firewall without separate approval.
2. Complete Go tests, Android native build, Mac/Android real cross-device test with isolated test databases, and verify resource usage under realistic page sizes. Test offline and conflicting edits, database restart, revocation, interruption/retry and backup restoration.
3. Preserve a complete protection backup of each library. Disable LAN transport before cloud migration. Preserve the Mac's established actor and realm selection; use Mac first as the existing shared baseline. If Mac has prior LAN operations, its settings show historical actor IDs; explicitly authorize those actor imports for the initial seeding phase only. Do not authorize those other devices as active actors until the Mac seed finishes. Remove import permissions before activating each device. The server rejects an import actor that is also an active configured device.
4. Existing LAN-paired phone with the same stable library can reconnect using its current actor. A clean phone can use its empty baseline and receive server operations. Independently developed local libraries with conflicting source identities require explicit reconciliation; no automatic destructive reset or cross-library ID merging is implemented here.
5. Back up SQLite using a consistent SQLite snapshot (not just a live main file without its WAL). Keep a separate recovery copy, test it and compare revision vectors before reusing the realm. Never silently reuse a realm after losing acknowledged operations; choose new coordinated baseline/replay after explicit confirmation. No automatic database compaction or server-side history/progress migration is included.
6. Only after these gates and separate authorization should the service be installed on AWS, credentials provisioned and a public HTTPS port considered. Keep database access private. Measure actual memory, disk, transfer reliability and log growth.
