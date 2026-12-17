# Quake 4 protocol 2.85 (Stage 1 S1.0 harness & Gate G1 findings)

Offline/local protocol `2.85` tooling and live Gate G1 wire findings for bringing retail Quake 4 1.4.2 (`q4mp`) and Q4Max 0.82 multiplayer to native arm64 Metal 3 `openQ4` (blueprint: Phases P1 & P2).

## Gate G1 verdict (2026-12-10 CET)

Probed read-only from `jd-ai-server` against `q4master.idsoftware.com:27650`, `master.quakehub.net:27650`, and two live `q4mp` servers (`2.56.99.191:28004` FoxTare, `linux-x86`; `74.91.114.56:28004` High Table, `win-x86`). Zero CD keys, zero real GUIDs, and zero player slots were touched (every probe stopped before `pureClient`).

### 1. Master servers & `srvAuth` / CD-key admission

| Endpoint | DNS / IP | `getServers` (2.85) | `srvAuth` / auth behavior |
|---|---|---|---|
| `q4master.idsoftware.com:27650` | `172.174.30.187` | No UDP reply within 2.5 s | Unresponsive during 2026-12-10 probe; both live servers timed out waiting on auth |
| `master.quakehub.net:27650` | `149.28.241.196` | Replied `servers` (96 bytes, 16 IPv4 entries) | Community list master; relays auth packets to `q4master.idsoftware.com:27650` |

Live `connect` handshake behavior on **both** FoxTare (`linux-x86`) and High Table (`win-x86`) with no CD key (`gameAuth` never sent):

- At `+0.00 s` through `+10.01 s`, every `connect` returned two OOB packets:
  1. `authrequired` (15 bytes: `ff ff "authrequired\0"`).
  2. `print` with `opcode = 0` (`SERVER_PRINT_MISC`) and text `"#str_107204"` (`"Waiting for authorization"` in `zpak_english.pk4:strings/english_code.lang`).
- At `+11.00 s` (observed admission between `+10.01 s` and `+11.00 s`, longer than Doom 3's 5,000 ms `AUTHORIZE_TIMEOUT`), **both** FoxTare and High Table fell through `CDK_WAIT` and admitted the client straight into `pureServer` with **no CD key**.

**Decision for Stage 1 S1.2:**

- Live `q4mp` servers admit an unauthenticated client today after ~10–11 s of `connect` retries (treating `authrequired` and `print(0, "#str_107204")` as non-fatal wait states rather than disconnecting).
- Because `q4master.idsoftware.com:27650` has had documented churn (moving IPs and intermittently answering `srvAuth` as recently as July 2026 per `booskibro/quakehub-q4master`), S1.2 should still keep an optional `gameAuth` path for a player's own Steam Quake 4 key (`q4base/q4key` or user entry) so connections do not stall if id's auth daemon returns.
- Local check on Jan's Mac (read-only, zero key material read): no `q4key` file exists on disk in `Quakes on Mac/games/quake4/`, `Steam/.../depot_2211/q4base/`, or `work/bottle/`.

### 2. Confirmed retail `2.85` wire layouts

1. **`challenge` (C→S, 5-byte body):**
   `int16(-1)` + `"challenge\0"` + `int32(clientId)` + `uint8(isDedicated = 0)`.
2. **`challengeResponse` (S→C, confirmed 0 trailing bytes on both servers):**
   `int16(-1)` + `"challengeResponse\0"` + `int32(challenge)` + `int16(serverId)` + `cstring(fs_game_base)` + `cstring(fs_game)`.
   - FoxTare (`len=32`): `fs_game_base = ""`, `fs_game = "q4mp"`, `tail_len = 0`.
   - High Table: `fs_game_base = "q4mp"`, `fs_game = "q4mp"`, `tail_len = 0`.
3. **`pureServer` (S→C, differs from Doom 3 / `openQ4`):**
   Doom 3 / `openQ4` sends checksums only (`int32[]`, `0`, `int32 gamePak`). Retail Quake 4 `2.85` sends **interleaved `(checksum, path)` pairs** followed by a **0-terminated list of game-pak checksums** for the declared OS:
   ```text
   int16(-1) + "pureServer\0"
   repeat until checksum == 0:
       int32   pak_checksum
       cstring pak_path          (e.g. "q4base/pak022.pk4\0")
   int32(0)                      (pak list terminator)
   repeat until game_pak == 0:
       int32   game_pak_checksum (OS-0 Windows q4mp: 0x540bbe81)
   int32(0)                      (game-pak list terminator)
   ```
   Confirmed identically on FoxTare (`487` bytes, `21` paks, `tail = 81be0b54 00000000`) and High Table (`845` bytes, `35` paks, `tail = 81be0b54 00000000`). Stage 1 S1.3 must parse this retail layout rather than Doom 3's checksum-only layout.
4. **`infoResponse` (S→C) Quake 4 player `clan` & trailer:**
   In retail `2.85`, each player record carries `uint8(slot)` + `int16(ping)` + `int32(rate)` + `cstring(name)` + `cstring(clan)` (for example `"[BOT]"` on populated servers such as `185.216.147.188:28004`, or `""` when unset). After `uint8(32)` and `int32(os_mask)` (`7` on Linux/Windows servers carrying Windows/macOS/Linux game paks), Quake 4 `1.4.2` appends a 5-byte trailer observed on FoxTare and `185.216.147.188:28004` as `cstring("dm")` + `uint8(0x00)` + `uint8(0x01)`.
5. **`downloadRequest` (C→S) & `downloadInfo` (S→C, observed read-only on `Quake for Newbies` `linux-x86` and `Quake4.net UK` `win-x86`, 2026-12-11 CET):**
   - Retail `1.4.2` uses HTTP/HTTPS URL redirects (`SERVER_DL_LIST` / `SERVER_DL_REDIRECT`); there is no UDP chunked pak transfer in protocol `2.85`. Both live servers returned plain `http://` URLs (`net_serverDownload 2` + `net_serverDlTable`).
   - **C→S `downloadRequest`:** `int16(-1)` + `"downloadRequest\0"` + `int32(challenge)` + `int16(clientId)` + `int32(dlRequest)` + `int32(gamePakChecksum = 0)` + `int32[] missingPakChecksums` + `int32(0)` (checksums only, no filenames).
   - **S→C `downloadInfo`:** `int16(-1)` + `"downloadInfo\0"` + `int32(dlRequest)` + `uint8(infoType)` (`1 = SERVER_DL_REDIRECT` + `cstring(url)`, `2 = SERVER_DL_LIST`, `3 = SERVER_DL_NONE`). For `SERVER_DL_LIST`, entries arrive in request order (slot `0` = game pak, slots `1..N` = requested asset paks) until `uint8(2)` (`SERVER_PAK_END`):
     - `uint8(1)` (`SERVER_PAK_YES`): `cstring(relpath)` + `cstring(url)` + `int32(size)`.
     - `uint8(0)` (`SERVER_PAK_NO`): `cstring(relpath)` (empty `""` on both live servers).
   - **Server URL buffer truncation (`MAX_STRING_CHARS = 1024`):** When `30+` paks are requested in one `downloadRequest` (observed on `Quake4.net UK`, 53 pure paks), the server truncates its internal 1,024-byte `urls` concatenation buffer mid-URL (the 44th entry arrived with `"http://db.q"`) and stops early with `SERVER_PAK_END`. Clients must request missing paks in small batches (4 paks per `downloadRequest`, adaptively shrinking down to 1 on truncation) using fresh secure-random `dlRequest` IDs.

## Ground-truth retail checksums (`id_perftest.ndmo85` & Steam `depot_2211`)

Verified read-only on Jan's Mac against Steam app `2210` (`depot_2211/q4mp/demos/id_perftest.ndmo85` and `id_serverdemo.ndmo85`) using `tools/q4proto/q4proto_proxy.py`:

| Artifact | Value | Notes |
|---|---|---|
| Retail `clientDataChecksum` | `991314264` (`0x3b164158`) | Identical in both `id_perftest.ndmo85` (OS 0 client demo) and `id_serverdemo.ndmo85` (OS 2 server demo) |
| `id_perftest.ndmo85` decode | `2177` packets, `1892` snapshots, `2322` game/apply reliables (`1892 APPLYSNAPSHOT` + `430 GAME`), plus `2 CLIENTINFO` outside that total, `285 PING`, `9463` usercmds, `151287 ms`, `0` dropped | Matches `openQ4` `retail_netdemo_contract.py` pinned counts exactly |
| `id_serverdemo.ndmo85` decode | `922` packets, `922` snapshots, `3050` reliables (`3050 GAME`), `0` usercmds, `58944 ms`, `0` dropped | Matches `openQ4` `retail_netdemo_contract.py` pinned counts exactly |
| `q4mp/game000.pk4` (OS 0 Windows) | `1410055809` (`0x540bbe81`) | Exact match across Steam `depot_2211` MD4, both `.ndmo85` headers, FoxTare `pureServer`, and High Table `pureServer` |
| `q4mp/game200.pk4` (OS 1 macOS) | `874814290` (`0x34249b52`) | Exact match across Steam `depot_2211` MD4 and both `.ndmo85` headers |
| `q4mp/game100.pk4` (OS 2 Linux) | `298680599` (`0x11cd8117`) | Exact match across Steam `depot_2211` MD4 and both `.ndmo85` headers |
| `q4base/game300.pk4` | `1761317041` (`0x68fb90b1`) | Matches `openQ4`'s fixed compatible-game token |
| Base `q4base/pak001..022.pk4` (21 paks, excluding `pak018`) | `pak022 = 0x4e390eec` … `pak001 = 0xf2cbc998` | All 21 checksums match between `id_perftest.ndmo85`, `id_serverdemo.ndmo85`, Steam `depot_2211`, FoxTare, and High Table |

**Stage 1 S1.3 note on Steam `1.4.3` paks and decl counts:** Steam `depot_2211/q4base/` also contains `pak023.pk4` (`0x7c1fd3a5`), `pak024.pk4` (`0x5546d551`), and `pak025.pk4` (`0xcaeec1fd`). Neither `id_perftest.ndmo85` nor FoxTare (`1.4.2`) lists `pak023..025` in `pureServer`. In retail pure mode, `pureClient` must report only the server-requested paks in server order (omitting unreferenced `pak023..025` as well as `baseoq4`). Note also that `.ndmo85` container headers do not store per-type decl counts (confirmed against `openQ4`'s `RetailNetDemo.cpp` `ParseContainer`); retail decl counts come from parsing retail paks via `BuildDeclRemap` (1,804 entityDefs and 329 skins per `openQ4` docs), while `.ndmo85` provides the ground-truth `clientDataChecksum` (`0x3b164158`).

## Stage 1 S1.3 implementation (`patches/openq4/0009-proto285-pure.patch`)

Implemented retail `si_pure 1` negotiation and bit-exact retail decl checksum computation without altering `openQ4` 2.43 behavior:

- **`baseoq4` `PURE_NEVER` & `pak018.pk4` exclusion (`FileSystem.cpp`):**
  - When `net_clientRetail285` is active, every pack under `baseoq4` returns `PURE_NEVER` in `GetPackStatus` (tracked with a `pureStatusRetail285` cache flag so switching between 2.43 and 2.85 never uses stale status). `baseoq4` packs remain readable for `openQ4` menus, fonts, strings, and `default.cfg`, and never appear in `serverPaks` or `pureClient`.
  - In retail 2.85 mode, the `officialInfo->pureBase` shortcut is skipped so `pak018.pk4` (audio/video only) evaluates `pureExclusions` and resolves to `PURE_NEVER`, matching retail 1.4.2.
- **Retail `pureServer` parsing & `PURE_RESTART` (`AsyncClient.cpp`, `FileSystem.cpp`):**
  - `ParseRetailPureServerMessage` parses interleaved `(int32 checksum, cstring path)` pairs terminated by `0` (rejecting duplicate checksums) followed by a `0`-terminated `int32[]` list of server game-pak checksums.
  - `FS_SetRetailPureServerChecksums` enforces exact pak order and exact set membership against non-`baseoq4` mounted packs: extra Steam `1.4.3` packs (`pak023..025.pk4`, `q4cmp_pak001.pk4`), out-of-order packs, or loose directory reads trigger `PURE_RESTART`, preserving `net_clientRetail285` and `pendingRetail285Reconnect` across `disconnect` / `reloadEngine` so the client remounts with only the server-requested packs locked in server order and reconnects automatically.
  - `FS_ResolveRetailOS0GamePakChecksum` matches the server's game-pak list against real Windows OS-0 game packs on disk (scanning mounted non-`baseoq4` packs containing `gamex86.dll` and unmounted `game*.pk4` files under active `fs_game`, `fs_game_base`, and `q4base` via read-only zip central-directory MD4 over non-empty file CRCs, with zero extraction, execution, or hardcoded fallback hashes). Missing asset packs return `PURE_MISSING` (logged with requested paths/checksums) and missing OS-0 game packs return `PURE_NODLL`.
  - `FS_GetRetailPureChecksums` writes only the server-requested asset paks in server order plus the matched OS-0 game-pak checksum into `pureClient`. `retailGamePakChecksum` is stored separately from `openQ4`'s `gamePakChecksum`, and `LoadGameDLL` restores `0x68fb90b1` after a `PURE_RESTART`.
- **Bit-exact retail decl MD5 (`DeclManager.cpp`):**
  - `DeclManager_GetRetailChecksum` (exposed via `openq4_retailDeclChecksum` and wired into retail `connect` packets in `AsyncClient.cpp`) computes `clientDataChecksum` over only retail-pak decls (`q4base` and non-`baseoq4` `fs_game` / `fs_game_base`) in retail file-load + line order, substituting shadowed stock decl checksums where `*_openq4.*` files override them and excluding `openQ4`-only effect aliases and layered copies.
  - **Retail `inlineGuide` parity (`rvDeclGuide::RemoveOuterBracingRetail`):** Retail Quake 4 1.4.2 trims `mDefinition.Left( closeBrace - 1 )` on `inlineGuide` definitions (stripping one trailing character before `}`), whereas `openQ4` trims `Left( closeBrace )`. `DeclManager.cpp` keeps `openQ4`'s `RemoveOuterBracing()` and `idDeclManagerLocal::GetChecksum()` untouched for 2.43 parity while computing `retailChecksum` with a separate `retailInlineGuideTable` only for decls that mention `inlineGuide`.
  - **Steam `1.4.3` on `si_pure 0` vs `si_pure 1`:** With no pure lock, full Steam `depot_2211` mounts `pak025.pk4` (overriding `materials/gui.mtr` and adding 1 decl in `sound/cinematics.sndshd`), producing `0x19357ad7` (`17085` decls) — matching retail `1.4.3` behavior where unpure `1.4.3` or mod (`q4max`) servers require a checksum over mounted paks. Against `si_pure 1` `1.4.2` servers (including live public `q4mp` servers), `PURE_RESTART` locks out `pak023..025.pk4` and `q4cmp_pak001.pk4`, producing exact `0x3b164158` (`17084` decls).
  - **Repeatable retail contract check:** `scripts/q4-proto-harness.zsh client-e2e --retail-dir "/path/to/Quake 4" --retail-only` (or setting `Q4PROTO_RETAIL_DIR` when running `client-e2e`) runs Scenario 6, asserting that clean 1.4.2 `openq4_retailDeclChecksum` equals `parse_ndmo85(id_perftest.ndmo85)["client_data_checksum"]` (`0x3b164158`) and that the full retail directory completes `PURE_RESTART -> connect (0x3b164158) -> pureClient (21 paks + 0x540bbe81) -> connectResponse -> ENTERGAME + USERCMD` with zero `baseoq4` leakage and zero proxy decode errors.

## Stage 1 S1.4 + S1.5 implementation (`patches/openq4/0010-proto285-channel-messages.patch`)

Implemented the bidirectional retail `2.85` message channel, engine reliable/unreliable message maps, and retail `1.4.2` C→S `USERCMD` delta writer without altering `openQ4` `2.43` behavior:

- **S1.4 Bidirectional retail `idMsgChannel` (`MsgChannel.h`, `MsgChannel.cpp`):**
  - `idMsgChannel::Init(..., bool retail285 = false)` selects retail `2.85` wire framing when `retail285` is true: 6-byte packet header (`id` + `sequence`, omitting `openQ4`'s 2-byte `Net_PacketTag` on both send and receive), `1,300`-byte fragments (`MAX_PACKETLEN - 100 = 1400 - 100`) in both directions (including trailing empty terminator on exact multiples), and 3-bit zero-run compression (`idCompressor_RunLength_ZeroBased`, word length 3) in both directions.
  - When `retail285` is false (default), `openQ4` `2.43` keeps its 8-byte tagged header and `1,132`-byte fragments unchanged (verified by Scenario 5's `Net_PacketTag` check).
- **S1.5 Engine message maps & live handling (`AsyncClient.h`, `AsyncClient.cpp`):**
  - `ProcessConnectResponseMessage` initializes the retail channel (`channel.Init(from, clientId, serverChallenge, true)`), runs `InitGame`, and enables `ProcessMessage`, `SendEmptyToServer`, and `CLIENT_RELIABLE_MESSAGE_DISCONNECT` over the retail channel.
  - S→C reliables `0..9` (`openq4_retail::RETAIL_RELIABLE_*`) are mapped cleanly without colliding with `openQ4`'s `SERVER_RELIABLE_MESSAGE_PRINT`:
    - `0 PURE`: parses retail `(checksum, path)` list via `ValidateRetailPureServerChecksums` and replies with `CLIENT_RELIABLE_MESSAGE_PURE` (`FS_GetRetailPureChecksums`).
    - `1 RELOAD`: triggers `reconnect`.
    - `2 CLIENTINFO`: reads `clientNum`, 1-bit `haveBase`, the mandatory retail 32-bit checksum field (absent in `openQ4` `2.43` where `ID_CLIENTINFO_TAGS` is `0`), and `ReadDeltaDict`.
    - `3 SYNCEDCVARS`: applies `CVAR_NETWORKSYNC` delta updates and saves original local cvars for `RestoreSyncedCVars()` on disconnect.
    - `4 DISCONNECT`: reads `clientNum` and optional localized reason string; disconnects self or announces remote client departure.
    - `5 APPLYSNAPSHOT` & `6 GAME`: validated and consumed cleanly (live game-module retail snapshot/entity/reliable execution arrives in S1.7).
    - `7 ENTERGAME`: queues a full `CLIENT_RELIABLE_MESSAGE_CLIENTINFO` (ID `1`), updates `game->SetUserInfo`, and marks retail game entry.
    - `8 CLIENT_TAGS`: consumed cleanly without disconnecting or crashing.
    - `9 RESEND_USERINFO`: re-sends a full `CLIENT_RELIABLE_MESSAGE_CLIENTINFO` (null delta base) so the server always receives the complete userinfo dictionary.
  - S→C unreliables `0..3` (`EMPTY`, `PING`, `GAMEINIT`, `SNAPSHOT`) omit `openQ4`'s `commandSlack` short in `SNAPSHOT`, validate timing against retail tick bounds (`4..34 ms/frame`), answer `PING` with `CLIENT_UNRELIABLE_MESSAGE_PINGRESPONSE`, and transition `CS_CONNECTED -> CS_INGAME` on the first valid `SNAPSHOT`. `openQ4`-only `VOICE` (ID `4` S→C / ID `3` C→S) is rejected in retail `2.85` mode.
  - S1.5 boundary: map loading (`ExecuteMapChange`), runtime `90`/`250 Hz` simulation ticks, and live game-module `ClientReadSnapshot`/`ClientApplySnapshot`/`ClientPrediction` remain deferred to S1.6 (`#170`) and S1.7 (`#171`).
- **1.4.2 C→S `USERCMD` delta writer (`AsyncNetwork.h`, `AsyncNetwork.cpp`, `q4proto_proxy.py`):**
  - `idAsyncNetwork::WriteRetailUserCmdDelta` writes the exact inverse of `openq4_retail::ReadRelayedUsercmd` (`Quake4.exe 1.4.2` `idAsyncNetwork::ReadUserCmdDelta`, verified against `id_perftest.ndmo85`): `buttons` masked to retail bits `0x01FF` (delta from `0x12` when `base == NULL`), 2-bit movement coding (`0` -> `0`, `1` -> `+127`, `2` -> `-127`, `3` + signed 8-bit char) for `forwardmove`/`rightmove`/`upmove`, and `angles[0..2]` (`angles[0..1]` full 16-bit and `angles[2]` delta from `0` when `base == NULL`, all three delta shorts when `base != NULL`).
  - **Inference disclosure (C→S wire details not yet verified against a live `Quake4.exe 1.4.2` capture):** `ReadRelayedUsercmd` (`idAsyncNetwork::ReadUserCmdDelta`) is verified against retail `1.4.2` `.ndmo85` server snapshots, and id Tech 4 uses the same `WriteUserCmdDelta`/`ReadUserCmdDelta` codec in both directions. However, four client-to-server wire details come from `openQ4`/Doom 3 and are inferred rather than captured from a live `Quake4.exe 1.4.2` client yet (the proxy and mock server share these encoders, so E2E proves mutual consistency rather than retail server acceptance):
    1. **C→S `CLIENTINFO` (first item to check in a live capture):** `SendUserInfoToServer` sends `WriteDeltaDict` immediately after message ID `1` with no extra prefix. Because retail S→C `CLIENTINFO` carries an extra 32-bit checksum before its delta dict that Doom 3 omits, retail C→S `CLIENTINFO` may also carry a checksum or prefix.
    2. **C→S `USERCMD` packet framing:** `serverMessageSequence`, `gameInitId`, `snapshotSequence`, `id=2`, `clientPrediction`, `gameFrame`, `numUsercmds`, followed by `WriteRetailUserCmdDelta`.
    3. **C→S `PURE` and `DISCONNECT` reliable payloads:** their layouts follow `openQ4`/Doom 3 (`gameInitId`, zero-terminated pak checksums, `gamePakChecksum`; and reason string).
    4. **Retail `usercmd_t::buttons` bitmask (`0x01FF`):** assumes `openQ4`'s lower nine `BUTTON_*` bits match retail `1.4.2`'s button definitions.
    All four remain to be confirmed against a real retail client capture using the proxy command below (or against a local `quake4ded.x86` server).
  - `tools/q4proto/q4proto_proxy.py` decodes C→S `USERCMD` delta payloads bit-for-bit (`decode_retail_usercmd_delta`), and `tools/q4proto/e2e_client_285.py` proves `openQ4-client -> q4proto_proxy.py -> mock_server_285.py` through `si_pure 1`, bidirectional `1,300`-byte fragmentation, `ENTERGAME`, `SYNCEDCVARS` apply + disconnect restore, `CLIENT_TAGS`, `RESEND_USERINFO`, decoded `USERCMD`s, and `c2s:DISCONNECT` with `0` proxy decode errors.

## Stage 1 S1.6 implementation (`patches/openq4/0011-proto285-runtime-tick.patch`)

Replaced openQ4's compile-time `60 Hz` tick (`USERCMD_HZ` / `USERCMD_MSEC`) with an atomic runtime tick rate driven by `si_fps` (`30..240`) while keeping `idCommon`'s vtable and `GAME_API_VERSION = 66` unchanged:

- **Retail `1.4.2` integer msec formula & `60 Hz` preservation (`Common.h`, `Common.cpp`, `Session.cpp`, `Session_menu.cpp`, `SysCvar.cpp`):**
  - Default local / single-player / `2.43` `si_fps 60` stays on openQ4's exact `60 Hz` (`16/17/17 ms` scheduler ladder, `16 ms` game step).
  - Non-`60` `si_fps` and retail `2.85` connections use `msec = 1000 / clamp(si_fps, 30, 250)` and `hz = 1000 / msec` (`90` -> `11 ms` / `90 Hz`, `240` -> `4 ms` / `250 Hz`, `30` -> `33 ms` / `30 Hz`) for both `GetUserCmdMSec()`/`GetUserCmdDeltaMsec()` and `idCommonLocal::Async()`.
  - `Common_GetMonotonicTicTime()` rebases `(ticEpochTic, ticEpochMs)` under the async critical section on rate changes so `com_frameTime` stays monotonic across `60 <-> 90 <-> 240 Hz` transitions, while an atomic generation counter lets `idCommonLocal::Async()` re-anchor without races.
  - `si_fps` CVar and the Create Server tick-rate slider accept `30..240`. `openq4_tickInfo` prints active `hz`, `msec`, `delta`, `exact60`, and `si_fps`.
- **Automatic `si_fps` pickup & lifecycle restore (`AsyncClient.cpp`, `AsyncServer.cpp`, `NetworkSystem.h`, `NetworkSystem.cpp`):**
  - `idAsyncClient::InitGame`, `SYNCEDCVARS` (`2.85` and `2.43`), and `idNetworkSystem::ClientSetServerInfo` (retail `2.85` or pre-game `2.43`) pick up `si_fps` from server info/cvars automatically. `connectResponse` (with deferred `GAME_INIT_ID_INVALID` support) and `GAMEINIT` validate frame/time timing against the incoming `si_fps` via `AsyncClient_ValidNetworkTimingForRate` while preserving the exact `60 Hz` frame limit.
  - `idAsyncServer::ExecuteMapChange` applies the hosted server's `si_fps` before map load; `DisconnectFromServer`, `Shutdown`, `AsyncServer::Kill`, and single-player `Session::ExecuteMapChange` restore exact `60 Hz`.
- **Game module parity (`Game_local.cpp`, `Game_network.cpp`, `Player.cpp`, `VehicleParts.cpp`):**
  - `idGameLocal` refreshes `mHz`/`msec` in `SetServerInfo`, `RunFrame` (MP), `ClientReadSnapshot`, and `ClientPrediction`; `rvVehicleWeapon::GetCrosshairSignals` uses `gameLocal.GetMSec()` instead of compile-time `USERCMD_MSEC`.
  - `idPlayer::UpdateAir` preserves bit-identical `60 Hz` (including single-player `timescale`) when `common->GetUserCmdHz() == 60 && common->GetUserCmdMSec() == 16`, and uses exact msec-scaled Bresenham steps at non-`60` rates so vacuum (`30 s`), drowning (`12 s`), and regain (`15 s`) timers remain tick-rate invariant across `30 / 60 / 90 / 240 Hz`.
- **Verification (`tools/q4proto/test_tick_runtime.py`, `tools/q4proto/e2e_client_285.py` Scenarios 7 & 8):**
  - Compiled production C++ fixtures extract and execute real `Common.cpp` tick/monotonic clock helpers, `AsyncClient.cpp` `AsyncClient_ValidNetworkTimingForRate` bounds, `Player.cpp` `UpdateAir` drain/regain math, and `AsyncClient` + `idPredictionMargin` closed-loop prediction at `60 Hz`, `90 Hz` (`11 ms`), and `240 Hz` (`4 ms` = `250 Hz`).
  - Real `openQ4-client` Scenario 7 verifies retail `2.85` `90 Hz` (`11 ms`) and `240 Hz` (`4 ms` = `250 Hz`) `USERCMD` pacing over `q4proto_proxy.py`, live `SYNCEDCVARS` `90 -> 240` switching, `si_fps` clamping (`30..240`), and `60 Hz` restore on disconnect.
  - Real two-process `openQ4-client` Scenario 8 spawns a dedicated server and connects a remote client over loopback UDP on `mp/liquid_lab` at `si_fps 60`, `90`, and `240`, exercising real `idAsyncServer::RunFrame`, `idGameLocal::RunFrame`, `ClientReadSnapshot`, `ClientPrediction`, and `idPhysics_Player` movement/jump via `presentationClockSample` with zero frame-counter desyncs and clean `60 Hz` restore.

## Stage 1 S1.7 + S1.8 implementation (`patches/openq4/0012-proto285-game-live.patch`)

Wired the live game module (`game_x64.so` / `game_arm64.dylib`) onto retail `2.85` connections so `openQ4-client` loads retail maps, runs real `1.4.2` snapshot/event/reliable parsing and local prediction at the server's `si_fps`, remaps decl indices in both directions, and keeps `openQ4`-only protocol/physics extensions off the wire:

- **Engine-to-game ABI & bidirectional decl remap (`RetailNetDemo.{h,cpp}`, `NetworkSystem.{h,cpp}`):**
  - `openq4_retail::BuildDeclRemapForGame(fsGame, fsGameBase)` builds both the forward retail-to-local decl table and the new reverse local-to-retail table (`ReverseDeclIndex`) for the active server mod (`q4base` + `fs_game_base` + `fs_game`, excluding `baseoq4`).
  - Appended `RetailDemoReverseDeclIndex(declType, localIndex)` and `IsRetail285Live()` to `idNetworkSystem` (preserving `GAME_API_VERSION = 66` and existing virtual slot order). `idGameLocal::RetailLiveConnection()`, `RetailSnapshotFormat()`, and `LegacySnapshotFormat()` now return true on live `retail285` sessions as well as `.ndmo85` playback.
- **Full live `AsyncClient` game pipeline (`AsyncClient.{h,cpp}`):**
  - Removed the S1.5/S1.6 early skips in `ProcessConnectResponseMessage`, `ProcessUnreliableServerMessage`, `ProcessReliableRetailServerMessage`, `ProcessReliableMessagePure`, and `RunFrame`.
  - Live `retail285` now builds the retail decl remap at `InitGame` and `ProcessReliableMessagePure`, runs `sessLocal.ExecuteMapChange(true)`, parses live `1.4.2` snapshots through `game->ClientReadSnapshot` + `openq4_retail::ReadRelayedUsercmd`, applies them via `game->ClientApplySnapshot`, dispatches S→C game reliables via `game->ClientProcessReliableMessage`, and runs `ThrottleUserInfo`, `ClientRun`, `ClientPrediction`, replay, and `ClientEndFrame` at the negotiated tick rate.
  - `SendReliableGameMessage` enforces a defense-in-depth retail gate: drops any game reliable before `ENTERGAME` (`!retailEnteredGame`) or with ID `> NETDEMO_MAX_GAME_RELIABLE_ID` (`38`, `GAME_RELIABLE_MESSAGE_EVENT_ACK`).
  - `RETAIL_RELIABLE_RELOAD` and retail mod-switch `reloadEngine` queue `reconnect` via `CMD_EXEC_INSERT` so scripted/CLI connects reconnect before trailing commands.
- **Retail `1.4.2` game write side, suppression, and physics parity (`Game_local.{h,cpp}`, `Game_network.cpp`, `MultiplayerGame.cpp`, `Player.cpp`, `MapDatabaseHost.cpp`, `IdentityHost.cpp`):**
  - `InitAsyncNetwork` sizes `entityDefBits` from `NetworkDeclCount(DECL_ENTITYDEF)` and `idGameLocal::WriteDecl` translates local decl indices through `NetworkWriteDeclIndex` (`RetailDemoReverseDeclIndex`) when writing C→S decl references.
  - C→S game reliables match `1.4.2`: `PrepareVoteKickTarget` allows retail slot-only kicks without requiring openQ4's `si_uiTargetProtocol >= 2`; `ClientCallPackedVote` refuses any ballot carrying `openQ4`-only flags (`& ~0x0FFF`) with a console notice and otherwise writes 16-bit retail vote flags with zero `openQ4` extension/identity fields; `ClientCallVote` omits `kickIdentity`; `SendReady` sets `ui_ready` userinfo instead of sending `GAME_RELIABLE_MESSAGE_READY`.
  - All `openQ4`-only game reliables (`> 38`: `CENTERPRINT`, `READY`, `MATCH_*`, `ANNOUNCER`, `ROUNDRESTART`, `MAPDB`, `MODERATION`, `IDENTITY`), `ClientVoiceMute` (`VOICECHAT_MUTING`, id `26`, already gated by `si_uiTargetProtocol >= 1`), and `openQ4`-only `EVENT_SPECTATOR_FOLLOW` are suppressed on live `retail285` connections; S→C game reliables `> 38` are ignored.
  - `classicRuleset`, `enhancedPhysics`, and `openQ4` gameplay modifiers stay disabled in `RetailSnapshotFormat()` so local prediction matches retail `1.4.2` server physics.
- **Verification (`tools/q4proto/test_retail_live.py`, `tools/q4proto/e2e_client_285.py` Scenarios 6 & 9):**
  - Compiled production C++ fixture (`tools/q4proto/retail_live_fixture.cpp`) extracts `BuildDeclRemapForGame`/`RemapDeclIndex`/`ReverseDeclIndex` from `RetailNetDemo.cpp` and verifies bidirectional decl remapping, empty-`fsGame` base-only behavior, and `baseoq4` exclusion.
  - `tools/q4proto/q4proto_proxy.py` decodes C→S game reliables (`CHAT`, `TCHAT`, `CALLVOTE`, `CASTVOTE`, `VCHAT`, `EVENT`, `STAT`, `CALLPACKEDVOTE`) strictly and raises a proxy decode error on any leaked `openQ4`-only reliable ID `> 38` or trailing `openQ4` vote bytes.
  - `tools/q4proto/e2e_client_285.py` Scenario 9 runs a full live `2.85` session through `q4proto_proxy.py` against `mock_server_285.py` with real `game_x64.so` / `game_arm64.dylib`: `fs_game="q4mp"` reload -> `pureServer`/`pureClient` -> `GAMEINIT` -> `ENTERGAME` -> `SPAWN_PLAYER` + `GAMESTATE` + `EVENT_SPECTATE(false)` -> shifted decl remap -> live `90 Hz` snapshots -> movement + weapon-fire prediction -> C→S `CHAT`/`CALLPACKEDVOTE` (map + retail kick, rejecting `ruleset classic`)/`CASTVOTE`/`VCHAT`/`KILL` -> S→C `DEATH` + dead/respawn snapshot cycle -> suppressed `ready`/`mymap`/`ghost` -> mid-session map change (`GAMEINIT` + `PURE`) -> `RELOAD` reconnect -> clean `disconnect` with `0` proxy errors. Scenario 6 exercises real retail `depot_2211` `q4base`+`q4mp` `mp/q4dm1` off-screen on macOS.

## Stage 2A P7 implementation: Native Q4Max `0.82` `Duel240` (`patches/openq4/0013-proto285-q4max-duel240.patch`)

Added a native Q4Max `0.82` `Duel240` wire & prediction layer inside `game_arm64.dylib` / `game_x64.so` + `FileSystem.cpp` + `AsyncClient.cpp` driven strictly by live wire captures (see `docs/games/q4max-wire-spec.md` Section 4), preserving 100% of existing `openQ4` `2.43` and vanilla `1.4.2` `q4mp` `2.85` behavior:

- **Pure mod OS-0 game-pak resolution & user `q4max/` paks (`FileSystem.cpp`, `DeclManager.cpp`, `RetailNetDemo.cpp`, `scripts/q4-metal.zsh`):**
  - `ResolveRetailOS0GamePakChecksum` scans `.pk4` files in non-`q4base`/non-`baseoq4` mod directories (`q4max/`) in addition to official `q4base`/`q4mp` `game*.pk4` files so `q4max/zz-q4max-game-082.pk4` (`0x422cf46b`) is matched directly from disk with zero hardcoded hashes.
  - Retail `clientDataChecksum` is computed from mounted retail + `q4max` paks (excluding `baseoq4` and unreferenced Steam `1.4.3` paks), and `BuildDeclRemapForGame` skips layered/effect-alias decls via `DeclManager_IsRetailHiddenDecl` so mod `.def` overrides (`def/aas.def`, `def/items.def`, etc.) preserve exact retail `entityDef` numbering (`1825` decls on Q4Max `0.82`). `AsyncClient` preserves active retail demo decl remaps when clearing non-`retail285Mode` client state.
  - FirstStart / `scripts/q4-metal.zsh` data import copies optional sibling `q4mp/*.pk4` and `q4max/*.pk4` (accounting for mod pak bytes in `import_total`), preserves existing store `q4max/*.pk4` on `q4base`-only re-imports, and lets players place their own `q4max/` folder beside `q4base/` inside `~/Library/Application Support/Quakes on Mac/games/quake4/data/current/` (proprietary paks are never bundled).
- **Live retail `authrequired` backoff (`AsyncClient.h`, `AsyncClient.cpp`):**
  - While waiting on `authrequired` / `#str_107204`, `connect` retries use progressive backoff (`1500 ms` on retry 1, then `11500 ms` thereafter, resetting on `pureServer` so post-pure `connect` fires immediately), avoiding the `1000 ms` `SETUP_CONNECTION_RESEND_TIME` loop that resets retail `1.4.2` / Q4Max `0.82` `CDK_WAIT` (~10 s) on live public servers while keeping loopback mock tests fast.
- **Q4Max `0.82` mode detection & snapshot/reliable/unreliable decoders (`Game_local.{h,cpp}`, `Game_network.cpp`, `Player.cpp`, `Projectile.cpp`, `MultiplayerGame.cpp`, `mp/GameState.{h,cpp}`, `mp/Duel.{h,cpp}`, `MultiViewDemo.cpp`, `RetailNetDemo.cpp`):**
  - `idGameLocal::RetailQ4MaxFormat()` latches true only when `RetailSnapshotFormat()` is active and server info `gamename` starts with `"Q4MAX"` or `fs_game == "q4max"` (zero ABI or vtable changes).
  - **Spawnclass mapping & 240 Hz demo/relay support:** maps Q4Max-only `BotPlayer` / `TutorBot` -> `idPlayer` and `DominationPoint` -> `idItem` in `SpawnEntityDef`; raises the per-client relayed usercmd ceiling from `10` (`60 Hz`) to `MAX_USERCMD_BACKUP` (`256`) whenever `common->GetUserCmdHz() > 60`; and enables `playNetDemo` / `playNetTimeDemo` on `30..250 Hz` retail `.ndmo85` demos (tolerating `<= NETDEMO_USERCMD_BACKUP` ring-buffer overlap).
  - **Tagless snapshots (`ASYNC_WRITE_TAGS = 0`):** skips `tagSeed`, `unrelTag`, and per-entity `entityTag`.
  - **`idPlayer`:** reads `+32`-bit `lastDamageTime` (`lastDmgTime`) after `armor`, omits `connectTime`, reads `lastKillerEntity` + `4` fixed delta fields (`1+2+1+1 = 5` bits) before `cash`; local player state reads `10`-bit `ammo[0..15]` (`1023 = -1`), `+2`-bit tail after `ammo[15]`, and active-only `powerupEndTime[i]` (`inventory.powerups & (1 << i)`); remote players (`entityNumber < MAX_CLIENTS`, `hasPlayerState == 0`) consume the `16` x `1`-bit weapon/ammo delta tail in both `ClientReadSnapshot` and `ReadNetworkInfo`.
  - **`idProjectile`:** omits `ownerNum` (6 bits) after `launchDir`, infers the firing `idPlayer` owner from nearest active non-spectating player bounds/eye origin on launch, and gates the unsigned `LAUNCHED` state check behind `RetailQ4MaxFormat()`.
  - **`GameState` (`ent 4095`) & Duel contenders:** reads the Q4Max `1`-bit delta field immediately before the per-client `ping[i]` loop in `idMultiplayerGame::ReadFromSnapshot`, and populates `rvDuelGameState::contenders[0..1]` via `SyncQ4MaxContenders()` from active non-spectating players.
  - **Q4Max unreliables & reliables:** handles compact `id=2` (`HITSCAN` omitting `fxOrigin`), `id=5` (`12` B `vec3`), `id=6` (`28` B compact `EFFECT`), compact `2` B / `6` B `id=21` (`GAMESTATE` for DM and Duel), `id=42` (`1` B), and `id=47` (`4` B `gameFrame`), safely skipping and debug-logging any other unknown Q4Max unreliable (`>= 4`) or reliable (`> 38`) IDs before `openQ4`'s message enum checks.
- **250 Hz (`4 ms`) verification (`tools/q4proto/e2e_client_285.py` Scenario 10 & real 59,823-snapshot C++ combat replay):**
  - Scenario 10 exercises a full `si_pure 1`, `si_fps 240` (`4 ms` / `250 Hz`), `fs_game="q4max"`, `si_mode="DUEL240"` session through `q4proto_proxy.py` with synthetic `q4max` asset + OS-0 game paks, observed tagless Q4Max snapshots (local + remote `idPlayer`, `idProjectile` with owner inference, `GameState` with varying ping after the Q4Max bit, active-only powerups, 10-bit ammo), Q4Max unreliables (`id=2, 5, 6` with a real `DECL_EFFECT`, `9`), Q4Max reliables (`id=21` compact `01 28` / `1a <frame> 28` / `03 28` with `oq4_announce_general_fight` assertion, `id=42`, `id=47`, `id=55`), movement + fire prediction, frag/respawn, and clean `disconnect` with `0` proxy decode errors and `0` desyncs.
  - Real 240 Hz Q4Max `0.82` combat `.ndmo85` replay through `openQ4-client_arm64` `playNetTimeDemo` (`FFA240`, `mp/q4dm1`, `63,644` packets, `59,823` snapshots, `61,092` reliables, `475,987` simulation tics, `1,908.3 s` match) completed (`MVD_TIMEDEMO complete=1`) with `0` malformed/truncated/overflow/mismatch/desync errors, plus `56,524` Metal 3 off-screen rendered combat frames (`pso_after_frame1=0`).

## Retail `2.85` auto-download implementation (`patches/openq4/0015-proto285-auto-download.patch`)

Implemented safe retail `2.85` HTTP/HTTPS `.pk4` auto-download directly inside `openQ4` without adding any build-time or link-time dependencies:

- **Runtime `dlopen` `libcurl` transport (`sys_update.h`, `posix_update.cpp`, `FileSystem.cpp`):**
  - Reuses the single `std::call_once` `dlopen` loader (`libcurl.so.4` on Linux, `/usr/lib/libcurl.4.dylib` on macOS) via `Sys_PakHttpAvailable` / `Sys_PakHttpGet`.
  - Allows `http://` and `https://` (`idURLPolicy::IsAllowedHTTPURL` + `CURLOPT_PROTOCOLS_STR` `"http,https"` / `CURLOPT_PROTOCOLS`), disables HTTP redirects (`CURLOPT_FOLLOWLOCATION = 0`, `CURLOPT_MAXREDIRS = 0`, requiring `200 <= status < 300`), enforces TLS 1.2+ peer/host verification on `https://`, applies bounded timeouts (15 s connect, 1 KB/s for 30 s low-speed, 3600 s total), and caps single-pak size at `net_clientDownloadMaxBytes` (default `256 MiB`, range `1 MiB..1 GiB`).
- **Batched `downloadRequest` / `downloadInfo` negotiation (`AsyncClient.{h,cpp}`):**
  - On retail `PURE_MISSING` (when `net_clientDownload != 0`), pre-validates missing paths/checksums and requests missing asset paks (never game-pak slot `0`) in batches of `4` with fresh secure-random `dlRequest` IDs, retrying timed-out batches and adaptively halving batch size down to `1` if the server truncates `downloadInfo` near `MAX_STRING_CHARS` (`1024` bytes).
  - Enforces exact case-insensitive path binding against `pureServer`'s list, two-segment `<gamedir>/<file>.pk4` allowlist (`q4base` or active `fs_game` / `fs_game_base`, never `baseoq4` or `q4xbase`), protection against stock retail paks (`pak001..025.pk4`, `zpak_*.pk4`, `q4cmp_pak001.pk4`, `game*.pk4`) and any pak already present in any search root, and no executable binaries (`.dll`/`.so`/`.dylib`/`.exe`) inside downloaded data paks.
- **Staged verification, progress UI & seamless `PURE_RESTART` (`FileSystem.{h,cpp}`, `Session_menu.cpp`, `AsyncClient.cpp`):**
  - Downloads into a random `.q4dl-<hex>.tmp` file opened with `O_CREAT | O_EXCL | O_NOFOLLOW` under `fs_savepath/<gamedir>/` (refusing symlink directories or targets), verifies exact byte count and exact MD4 zip-CRC checksum BEFORE atomically committing via non-overwriting `link`+`unlink` and mounting via `FS_AddVerifiedZipFile`, and deletes the temp file on any error/cancel/mismatch.
  - Presents cancelable progress (filename, `N/M`, bytes, percent, speed/ETA) in RetainedUI `msgbox.rui` (`DownloadProgressBox`), automatically triggers `PURE_RESTART` once all missing paks finish so the client reconnects into `ENTERGAME`, and restores `fs_game` to `baseoq4` with a clear `MessageBox` on denial (`SERVER_DL_NONE` / `SERVER_PAK_NO`), error, or cancel.
- **Verification (`tools/q4proto/test_q4proto.py`, `tools/q4proto/e2e_client_285.py` Scenario 12):**
  - Unit tests cover `downloadRequest`/`downloadInfo` codecs, live `Quake4.net UK` truncated packet decoding, and loopback `MockServer285` truncation.
  - Scenario 12 exercises real `openQ4-client` over `q4proto_proxy.py` + loopback HTTP for 6-pak `4+2` batched auto-download -> MD4 -> `PURE_RESTART` -> `ENTERGAME`, UK truncation recovery, bad-MD4 rejection + temp cleanup, path-traversal rejection, `baseoq4` refusal, HTTP `302` redirect refusal, `SERVER_PAK_NO`, symlink directory refusal, and unsolicited game-pak slot `0` refusal with `0` proxy decode errors.

## Local test harness & `jd-ai-server` 32-bit x86 check

- `jd-ai-server` (`Ubuntu 26.04 x86_64`) has **no 32-bit x86 multilib** (`/lib/ld-linux.so.2` and `/lib32/` absent, `dpkg --print-foreign-architectures` empty), so `quake4ded.x86` cannot execute natively here without installing `i386` runtime libraries.
- `tools/q4proto/mock_server_285.py` provides a pure-Python loopback protocol `2.85` responder (`getInfo` with Q4 trailer, 5-byte `challenge`, `challengeResponse`, optional `authrequired` + `#str_107204` delay, retail `(checksum, path)` `pureServer`, `pureClient` verification, `connectResponse`, and 1.4.2 fragmented/zero-run channel reliables + snapshots) so all Linux CI and local contract tests run with zero 32-bit binaries or retail assets.
- All runtime scratch files live strictly under `work/q4proto/` (gitignored). Never commit `.pk4`, `.ndmo85`, `quake4ded.x86`, `q4key`, `com_guid`, or unsanitized captures.

### Tools and commands

```zsh
# Inspect host readiness (arch, i386 multilib, work/q4proto)
scripts/q4-proto-harness.zsh env

# Run full Python unit test suite + loopback harness selftest
python3 -m unittest discover -s tools/q4proto -v
scripts/q4-proto-harness.zsh test

# Run real openQ4-client E2E tests against mock_server_285.py + q4proto_proxy.py (requires scripts/q4-metal.zsh build + fixture)
scripts/q4-proto-harness.zsh client-e2e

# Optional: verify against a local retail Quake 4 directory containing q4mp/demos/id_perftest.ndmo85
Q4PROTO_RETAIL_DIR="/path/to/Quake 4" python3 -m unittest discover -s tools/q4proto -v
scripts/q4-proto-harness.zsh client-e2e --retail-dir "/path/to/Quake 4" --retail-only

# Start local loopback mock 2.85 server (port 28004)
scripts/q4-proto-harness.zsh mock-server --host 127.0.0.1 --port 28004

# Start sanitizing UDP decoding proxy (client connects to 127.0.0.1:28014 -> target 127.0.0.1:28004)
scripts/q4-proto-harness.zsh proxy \
  --listen-host 127.0.0.1 --listen-port 28014 \
  --target-host 127.0.0.1 --target-port 28004 \
  --capture work/q4proto/captures/session.q4pcap

# Inspect a .ndmo85 demo or .q4pcap capture
scripts/q4-proto-harness.zsh inspect-demo /path/to/id_perftest.ndmo85
scripts/q4-proto-harness.zsh inspect-capture work/q4proto/captures/session.q4pcap

# Launch real quake4ded.x86 in LAN mode (on an i386-capable Linux host with paks in work/q4proto/retail/)
scripts/q4-proto-harness.zsh retail-server
```

## One-command live retail client capture (for Jan)

To capture the exact retail 1.4.2 C→S `USERCMD` delta layout and client reliables from `Quake4.exe` (when you are ready to launch the retail client on your Mac; CD keys, `com_guid`, passwords, and player names are redacted by default):

```zsh
scripts/q4-proto-harness.zsh proxy \
  --listen-host 127.0.0.1 --listen-port 28014 \
  --target-host 2.56.99.191 --target-port 28004 \
  --capture work/q4proto/captures/retail-c2s.q4pcap
```

Then in the retail Quake 4 console, run `connect 127.0.0.1:28014`, spawn and move briefly for 5–10 seconds, disconnect, stop the proxy with `Ctrl-C`, and summarize with `scripts/q4-proto-harness.zsh inspect-capture work/q4proto/captures/retail-c2s.q4pcap`.

### Playing Q4Max Duel recordings

Use an isolated save path and the MP client. Put the recording in
`<save>/q4max/demos/match.ndmo85`. The base path should contain the Steam
`q4base` paks, the tournament map paks and `q4max/zz-q4max-media-082.pk4`
(checksum `0x84855b3b`). No retail DLL is needed. Append these startup arguments
to the built client command, substituting the two absolute paths.

```sh
+set fs_basepath /path/to/data +set fs_savepath /path/to/save \
+set com_nextGameModule game_mp +set net_clientRetail285 1 +set fs_game q4max \
+set fs_searchAddons 1 +set mvd_enforceContent 0 +playNetDemo match.ndmo85
```

When the recorder omitted `ui_showGun`, the recorded view uses the viewer's
setting at playback start. An explicit recorded value still wins.

The retail flag mounts Q4Max without a native mod manifest. Addon search
includes Phrantic in `q4cmp_pak001.pk4`. Relaxed playback still needs the map
and the recorded mod media. The 2007 ESWC 0.78d Monsoon and Phrantic headers
request `zz-q4max-media-078c.pk4` (`0x586dbc71`). Their player definition
is 495 instead of 491 and their weapon indices shift differently. Playback
with that exact older pack remains unverified. Keep each version in its own root.

On the 2009 iudas vs Bilan L4DM4 recording, entity 78 holds definition 1806
in a 45-byte state. Vanilla numbering ends at 1803. Loading extra map packs
can also shift the table (`00playq4netduel_pak101.pk4` inserts an entity at
index zero). For Q4Max recordings with a pure list, official base packs and
recorded packs contribute .def files. Some servers omit pak015 from their
referenced list even though it supplies 51 stock definitions. During playback an old acknowledged state can differ
from a newly spawned local entity. Keep the state for subsequent deltas
without applying it to the replacement. Phrantic uses that baseline for
`player_viewweapon` at snapshot 190905 in the 2011 Cooller vs ash demo.

Two Phrantic recordings continue writing commands for the next map. Only a
Q4Max command sequence restarting at frame and time zero, advancing one
frame per tick, with a matching GAMEINIT in the decoded channel can be
discarded at that boundary. Playback ends at the original map change.

After a build and fixture, run the following for each recording. The probe
checks bad media, an invalid definition and a spurious clock reset, plays 40
frames, then seeks through the remaining records and checks completion.

```sh
python3 -B tools/q4proto/e2e_q4max_demo.py --retail-dir /path/to/data /path/to/duel.ndmo85
```
