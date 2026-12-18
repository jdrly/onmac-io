# Q4Max 0.82 observation-only wire-delta and discovery spec (Stage 2A / Phase P6)

This document specifies the observation-only method and tooling (`tools/q4proto/q4max_diff.py`) for discovering Q4Max `0.82` snapshot bit-length deltas and reliable/unreliable message additions over retail Quake 4 `1.4.2` (protocol `2.85`), starting with `Duel240` (Phase P7) and cataloging other modes for Phase P8.

Zero binary disassembly is used or permitted. Every checksum, decl count, protocol layout, and baseline bit length below comes strictly from read-only inspection of retail `.ndmo85` demos, `q4max082.zip` zip metadata and text declarations, live public server `getInfo` / `pureServer` packets (stopping before `pureClient`, occupying zero player slots), and `openQ4` reference source.

## Verification status

| Area | Status (2026-12-10 CET) | Evidence |
|---|---|---|
| Tag-synced snapshot resynchronizer (`idRandom` + PVS invariant) | Verified | `11` portable unit tests + `1` retail demo contract test gated on `Q4PROTO_RETAIL_DIR` (`tools/q4proto/test_q4max_diff.py`), including synthetic Q4Max diffs, local/remote `idPlayer` split, `1,100`-entity iterative stack decode, false-tag collision backtracking, and sanitizing proxy capture |
| Vanilla `1.4.2` (`q4mp`) snapshot entity bit-boundaries and reliable IDs | Verified | `1,892/1,892` snapshots (`9,930` entities, `430` game reliables) in `id_perftest.ndmo85` and `922/922` snapshots (`8,742` entities, `3,050` game reliables) in `id_serverdemo.ndmo85`, `0` failures, `0` unresolved classes |
| Q4Max `0.82` pak MD4 checksums and OS-0 game-pak checksum | Verified | Exact match between read-only `q4max082.zip` (`0x84855b3b`, `0x422cf46b`) and live `BaseQ.fr` `pureServer` (`185.157.244.204:28005`) |
| Q4Max `0.82` decls, spawnclasses, serverinfo keys, and gametype catalog | Verified | Read-only scan of `zz-q4max-media-082.pk4` + `q4max/docs/` + live `getInfo` across 5 public Q4Max `0.82` servers |
| Live Q4Max `0.82` `Duel240` entity bit-length deltas and new game reliable IDs (`> 38`) | Verified (2026-12-11 CET) | Live off-screen `openQ4-client_arm64` captures on empty `Quake4.net EU DUEL240` (`64.31.29.251:28004`, `si_fps 240`, `si_pure 1`, `127` snapshots) and `zagrajme` (`193.86.149.121:28004`, `579` snapshots), cross-checked against `59,813/59,823` consecutive combat snapshots of a real 240 Hz Q4Max `0.82` POV `.ndmo85` demo (`FFA240`, `63,644` packets, `1,516` S->C game reliables) with `0` bit-offset errors |

## 1. Tag-synced snapshot resynchronization (`idRandom` + PVS invariant)

Retail Quake 4 `1.4.2` (`q4mp`) uses `LegacySnapshotFormat` check-tag framing (`ASYNC_WRITE_TAGS = 1`, `Game_network.cpp:2103-2267`). Live Q4Max `0.82` (`Duel240`, `zagrajme`, and `FFA240`) compiles with **`ASYNC_WRITE_TAGS = 0`**, omitting `tagSeed`, `unrelTag`, and per-entity `entityTag` (snapshots begin directly at byte 20 with `uint16 encodedSize` for the unreliable queue). Every vanilla `1.4.2` `SERVER_UNRELIABLE_MESSAGE_SNAPSHOT` (ID `3`) carries this bit layout after its 20-byte engine header (`gameInitId`, `id=3`, `snapshotSequence`, `gameFrame`, `gameTime`, `numDuplicatedUsercmds`, `aheadOfServer`):

1. `tagSeed` (`int32`, 32 bits, byte-aligned at byte 20): seeds `idRandom`.
2. Unreliable message queue (`idMsgQueue::ReadFrom`): `uint16 encodedSize` followed by `encodedSize` bytes of nested `(uint16 recSize, byte[recSize])` game unreliable messages.
   - In client snapshots, byte 0 of each record is `GAME_UNRELIABLE_MESSAGE_*` (`0..3` in vanilla).
   - In server demos, each record starts with a routing prefix: `0` (`CLIENTNUM`, +1 byte client), `1` (`AREAS`, +8 bytes `area[2]`), or `2` (`AREAS_INSTANCE`, +9 bytes `area[2]` + `instance`), followed by `GAME_UNRELIABLE_MESSAGE_*`.
3. Unreliable check tag (`int32`, 32 bits): must equal the first `tagRandom.RandomInt()` output.
4. Entity loop, repeating until `entityNum == 4095` (`ENTITYNUM_NONE`, 12 bits):
   - `entityNum` (12 bits, `0..4093`).
   - Entity delta body (`body_bits`, matching `ent->snapshotBits` in `Game_network.cpp:2141, 2252`):
     - When `entityNum` has no applied base: `spawnId` (20 bits) + `entityDefNumber` (`entityDefBits`, 12 bits) + class `WriteToSnapshot` bits (+ 1-bit `hasPlayerState` and `WritePlayerStateToSnapshot` for `entityNum < 32`).
     - When `entityNum` has an applied base: 1-bit `spawnId` changed flag (+20 bits if 1) + 1-bit `entityDefNumber` changed flag (+`entityDefBits` if 1) + delta `WriteToSnapshot` bits.
   - Entity check tag (`int32`, 32 bits, unaligned at the exact ending bit of the entity body): must equal the next `tagRandom.RandomInt()` output.
5. `ENTITYNUM_NONE` (`4095`, 12 bits).
6. Entity PVS (`128` `ReadDeltaLong` words: `0` = 1 bit unchanged, `1` + 32 bits updated word). `ASYNC_WRITE_PVS` is `0` in retail `1.4.2`.
7. Post-PVS tail (`post_pvs_bits`): `WriteGameStateToSnapshot` (`12` `globalShaderParms` delta floats + `mpGame.WriteToSnapshot`), followed in client snapshots by relayed usercmds (`uint8 client` + `ReadRelayedUsercmd` until `client >= 32`), plus `0..7` zero padding bits to the final byte boundary.

### `idRandom` LCG formula (`idlib/math/Random.h:43-49`)

```python
next_seed = (69069 * (seed & 0xFFFFFFFF) + 1) & 0xFFFFFFFF
seed = to_i32(next_seed)
tag = next_seed & 0x7FFF  # written as 32-bit little-endian integer (upper 17 bits zero)
```

### Handling rare false tag collisions with the PVS invariant

Scanning for a 32-bit tag across all 8 bit alignments finds the exact end of each entity without knowing `WriteToSnapshot`'s field layout. On real retail `1.4.2` traffic, an entity's own payload occasionally contains the exact 32-bit tag value expected at its end (observed `3` times across `18,672` entities, `0.016%`: `id_perftest.ndmo85` `seq=14735` tag `17011`, `seq=14903` tag `88`, and `id_serverdemo.ndmo85` `seq=870` tag `5`).

`tools/q4proto/q4max_diff.py` resolves these deterministically by combining bounded iterative backtracking, candidate priority ordering (preferring known bases and `ENTITYNUM_NONE`), and an exact engine invariant (`Game_network.cpp:1058`): every entity written into a snapshot has its bit set to `1` in `snapshot->pvs[ent_num >> 5]`. Reconstructing `snapshot->pvs` from the `128` `ReadDeltaLong` words rejects any split that invents a phantom entity absent from `snapshot->pvs`, recovering 100% of true entity boundaries on both retail demos.

### Server-demo game reliable routing (`Game.h:57-62`, `Game_network.cpp:3017-3085`)

In client snapshots and live captures, `SERVER_RELIABLE_MESSAGE_GAME` (engine ID `6`) starts directly with the 1-byte `GAME_RELIABLE_MESSAGE_*` ID. In server demos (`.ndmo85` with `server_demo == true`), each `GAME` reliable carries a routing prefix before the game reliable ID:

- `0` (`DEMO_RECORD_CLIENTNUM`): `1` route byte + `1` target client byte (`2` bytes before game reliable ID).
- `1` (`DEMO_RECORD_EXCLUDE`): `1` route byte + `1` excluded client byte (`2` bytes before game reliable ID).
- `2` (`DEMO_RECORD_INSTANCE`): `1` route byte + `1` excluded client byte + `1` instance byte (`3` bytes before game reliable ID).

## 2. Verified vanilla `1.4.2` (`q4mp`) baseline

Measured read-only on Apple Silicon macOS against Steam `depot_2211/q4base` (`1,804` entityDefs, `entityDefBits = 12`) and `depot_2211/q4mp/demos/{id_perftest,id_serverdemo}.ndmo85` using `tools/q4proto/q4max_diff.py`:

| Metric | `id_perftest.ndmo85` (client demo) | `id_serverdemo.ndmo85` (server demo) |
|---|---|---|
| Snapshots decoded / seen / failed | `1,892` / `1,892` / `0` | `922` / `922` / `0` |
| Entity updates decoded (full / delta) | `9,930` (`0` / `9,930`) | `8,742` (`133` / `8,609`) |
| Unique entityDef classes / unresolved | `29` / `0` | `32` / `0` |
| PVS bits (min / median / max) | `128` / `128` / `608` | `128` / `160` / `640` |
| `post_pvs_bits` (min / median / max) | `74` / `411` / `748` (`GameState` + relayed cmds + pad) | `594` / `692` / `1,848` (`GameState` + pad) |
| Engine S->C reliables | `APPLYSNAPSHOT: 1892`, `GAME: 430`, `CLIENTINFO: 2` | `GAME: 3050` |
| Unknown game reliable / unreliable IDs | `0` / `0` | `0` / `0` |
| Wall-clock decode time (Python) | `0.58 s` | `0.54 s` |

### Vanilla `1.4.2` per-spawnclass `state_bits` baseline

`state_bits` equals `body_bits - header_bits` (excluding `entityNum`, `spawnId`, `entityDefNumber`, and the 32-bit check tag).

| Spawnclass | Representative `entityDef`s | Full `state_bits` (`id_serverdemo`) | Delta `state_bits` (`id_serverdemo`) | Delta `state_bits` (`id_perftest`) |
|---|---|---:|---:|---:|
| `rvViewWeapon` | `player_viewweapon` (`def 501`) | `0` (`n=8`) | - | - |
| `idAnimatedEntity` | `player_animatedentity` (`def 502`) | `0` (`n=8`) | - | - |
| `idItem` (static map pickup) | `item_health_*`, `ammo_*`, `item_armor_*` | `1` (`n=64`) | `2` (`n=117`) | `2` (`n=243`) |
| `idItem` (dropped weapon) | `weapon_*_mp` (`def 1675..1784`) | `137..233` med `137` (`n=12`) | `14..244` med `142` (`n=391`) | `14..244` med `142` (`n=763`) |
| `idItemPowerup` | `powerup_quad_damage`, `powerup_haste` | `137..233` med `137` (`n=3`) | `14..208` med `142` (`n=29`) | `14..244` med `142` (`n=63`) |
| `idProjectile` | `projectile_{hyperblaster,nail,rocket,grenade}` | `161` exact (`n=11`) | `53..410` med `148` (`n=1,746`) | `53..410` med `159` (`n=969`) |
| `rvEffect` | `func_fx` (`def 300`) | `255` exact (`n=18`) | - | - |
| `idPlayer` (all / local POV) | `player_marine_mp` (`def 485`) | `1,237..1,404` med `1,340` (`n=9`) | `81..661` med `225` (`n=6,326`) | `90..662` med `276` (`n=1,690` local) |
| `idPlayer` (remote player, no player state) | `player_marine_mp` (`def 485`) | - (server demo writes all player states) | - | `42..538` med `176` (`n=6,202` remote) |

### Vanilla `1.4.2` game reliable (`0..38`) and unreliable (`0..3`) baseline

Retail `1.4.2` defines `GAME_RELIABLE_MESSAGE_SPAWN_PLAYER` (`0`) through `GAME_RELIABLE_MESSAGE_EVENT_ACK` (`38`) and `GAME_UNRELIABLE_MESSAGE_EVENT` (`0`) through `GAME_UNRELIABLE_MESSAGE_VOICEDATA_SERVER` (`3`). Any ID `>= 39` (reliable) or `>= 4` (unreliable) observed on a Q4Max server is a Q4Max addition.

| Channel | ID | Name | `id_perftest` count / payload bytes | `id_serverdemo` count / payload bytes |
|---|---:|---|---|---|
| S->C game reliable | `18` | `EVENT` | `355` (`11..33` B, med `15`) | `2,814` (`13..33` B, med `15`) |
| S->C game reliable | `19` | `ITEMACQUIRESOUND` | `5` (`2` B fixed) | `20` (`2` B fixed) |
| S->C game reliable | `20` | `DEATH` | `50` (`5..6` B, med `6`) | `180` (`6` B fixed) |
| S->C game reliable | `24` | `INGAMEAWARD` | `5` (`2` B fixed) | `0` |
| S->C game reliable | `38` | `EVENT_ACK` | `15` (`4` B fixed) | `36` (`4` B fixed) |
| S->C game unreliable | `0` | `EVENT` | `364` (`5..6` B, med `5`) | `218` (`5..6` B, med `5`) |
| S->C game unreliable | `1` | `EFFECT` | `439` (`42` B fixed) | `463` (`42` B fixed) |
| S->C game unreliable | `2` | `HITSCAN` | `277` (`32..62` B, med `32`) | `192` (`32..62` B, med `32`) |

## 3. Observed Q4Max `0.82` pak checksums, decls, and server metadata

### Pak checksums (`q4max082.zip` vs live `BaseQ.fr` `pureServer`)

Verified read-only on `q4max082.zip` (`25,090,520` bytes) and cross-checked against live `BaseQ.fr` (`185.157.244.204:28005`, `si_mode DUEL240`, `si_fps 240`, `si_pure 1`, stopped before `pureClient`):

| Pak | Size (bytes) | Non-empty files | MD4 zip-CRC checksum (signed / hex) | Role and live match |
|---|---:|---:|---|---|
| `q4max/zz-q4max-game-082.pk4` | `9,455,505` | `7` | `1110242411` / `0x422cf46b` | Unified multi-OS game pak (`gamex86.dll`, `gamex86.so`, `game.so.bundle/Contents/MacOS/game.so`). Matches `BaseQ.fr` OS-0 `pureServer.game_paks[0]` (`0x422cf46b`) bit-for-bit. |
| `q4max/zz-q4max-media-082.pk4` | `15,302,494` | `513` | `-2071635141` / `0x84855b3b` | Q4Max media and decl pak. Matches `BaseQ.fr` `pureServer.paks[0]` (`0x84855b3b`) bit-for-bit. |

Additional `BaseQ.fr` `pureServer` observations (2026-12-10 CET):
- `BaseQ.fr` returned `challengeResponse` (`fs_game_base = ""`, `fs_game = "q4max"`, `tail = 0`), sent `authrequired` + `print(0, "#str_107204")` for ~10 s with no CD key, then fell through to `pureServer` (33 asset paks + 1 OS-0 game pak `0x422cf46b`), matching vanilla `q4mp` Gate G1 behavior.
- `BaseQ.fr` listed Steam `1.4.3` paks `q4base/pak023.pk4` (`0x7c1fd3a5`), `pak024.pk4` (`0x5546d551`), and `pak025.pk4` (`0xcaeec1fd`) alongside `pak001..022` (excluding `pak018`), plus custom map/AAS paks (`q4max/q4max-aas01-duel01.pk4`, `q4base/q4map_pak001.pk4`, `q4base/00playq4netduel_pak101.pk4`, `01playq4netctf_pak100.pk4`, `02playq4nettdm_pak101.pk4`, `03playq4netrun_pak100.pk4`, `map_bloodlust.pk4`, `map_phrantic_ev.pk4`).

### Live `getInfo` survey of public Q4Max `0.82` servers (2026-12-10 CET)

| Server | Address | Engine build | `si_mode` | `si_fps` | `si_pure` | `os_mask` | `g_allowSpecTimers` | `si_flags` |
|---|---|---|---|---:|---:|---:|---:|---:|
| `BaseQ.fr` | `185.157.244.204:28005` | `1.4.2 linux-x86` | `DUEL240` | `240` | `1` | `7` | `1` | `1593316` |
| `PlayQ4.net NJ` | `207.148.16.147:28004` | `1.4.2 linux-x86` | `DUEL240` | `240` | `1` | `7` | `1` | `1593316` |
| `Quake4.net EU` | `64.31.29.251:28004` | `1.4.2 win-x86` | `DUEL240` | `240` | `1` | `7` | `0` | `1593316` |
| `Quake for Newbies` | `188.40.66.105:28004` | `1.4.2 linux-x86` | `DUEL240` | `240` | `1` | `7` | `1` | `1593316` |
| `zagrajme` | `193.86.149.121:28004` | `1.4.2 linux-x86` | `vpv` | `90` | `1` | `7` | `0` | `1593312` |

All five servers report `gamename = "Q4MAX 0.82"`, `fs_game = "q4max"`, `fs_game_base = ""`, `sv_punkbuster = "0"`, `os_mask = 7`, and the same 5-byte Q4 `infoResponse` trailer (`"dm\0"`, `0x00`, `0x01`).

Q4Max-added `serverInfo` keys observed across live servers and `q4max/docs/`:
- Mode and ruleset: `gamename`, `si_mode`, `si_modes`, `si_gameplay`, `si_flags`, `si_inhibit`, `si_brand`, `si_autoAction`, `si_fps`, `si_countDown`, `si_numPrivatePlayers`.
- Spectator and tournament hooks: `g_allowSpecTimers`, `.matchid`, `.serverid`, `.Players_Strogg`, `.Players_Marine`, `.Players_Active`, `.Score_Strogg`, `.Score_Marine`, `.Score`, `.Score_Time`.
- Notice `si_flags`: `1593316` (`0x184FE4`) on all four `DUEL240` servers vs `1593312` (`0x184FE0`) on `zagrajme` (`DM`/`vpv`), differing by bit 2 (`0x4`).

### Decl additions and overrides in `zz-q4max-media-082.pk4`

Read-only inventory against vanilla Steam `q4base` (`1,804` entityDefs):

- **`.def` files (`27` files, `405` entityDefs defined):**
  - `368` overridden vanilla `entityDef`s (weapons, ammo, items, powerups, `player.def`, `mp.def`, `func.def`, `info.def`, `char_marineheads.def`).
  - `37` new `entityDef`s:
    - Bots (`24`): `player_marine_mp_bot` (`BotPlayer`), `player_marine_mp_tutorbot` (`TutorBot`), plus `22` `bot_*` profiles inheriting from `player_marine_mp_bot`.
    - Gameplay items and entities (`3`): `domination_point` (`DominationPoint`), `item_armor_jacket` (inherits `item_armor` / `idItem`), `powerup_battlesuit` (inherits `powerup` / `idItemPowerup`).
    - Tournament branding (`7`): `brand_cal`, `brand_cpl`, `brand_eswc`, `brand_ggl`, `brand_jolt`, `brand_speakeasy`, `brand_wsvg`.
    - Client/AAS helpers (`3`): `maxaas01`, `char_marinehead_helmet_pm_mp`, `char_marinehead_helmet_pm_client` (`rvClientAFAttachment`).
  - **New C++ `spawnclass` count: `3`** (`BotPlayer`, `TutorBot`, `DominationPoint`). In `RetailQ4MaxFormat()`, `idGameLocal::SpawnEntityDef` maps `BotPlayer` / `TutorBot` to `idPlayer` and `DominationPoint` to `idItem`.
  - **`entityDefBits` impact:** `1,804 + 37 = 1,841 < 2,048`, so `idMath::BitsForInteger(numEntityDefs) + 1` remains **`12` bits** on stock maps + Q4Max `0.82`. Custom server map packs that add more than `206` new `entityDef`s would cross `2,048` and step `entityDefBits` to `13`; `q4max_diff.py` derives `entityDefBits` automatically from `--pak-source` or accepts `--entity-def-bits`.
- **Other text assets in `zz-q4max-media-082.pk4`:**
  - `.skin` (`2` files, `15` skins): `skins/domination_point`, `11` `skins/pmskins/*` pro-model skins, `3` `skins/multiplayer/*_bright_nopicmip` brightskins.
  - `.mtr` (`17` files): includes `battlesuit.mtr`, `domination.mtr`, `freeze.mtr`, `pmskins.mtr`, `max_gui.mtr`, `hud.mtr`, `multiplayer.mtr`, `weapons.mtr`, `characters.mtr`.
  - `.gui` (`46` files): `hud.gui`, `mphud.gui`, `hudcore.gui`, `cpmhud1.gui`, `cpmhud5.gui`, `osphud1.gui`, `ingamestats.gui`, `summary.gui`, `scoreboard/{duel,ffa,flags,frame,tdm,tourney}.gui`, `ingame/{admin,players,vote}.gui`, settings/menu GUIs.
  - `.cfg` (`24` files): `default.cfg`, `6` SuperHUD presets (`hud/*.cfg`), `15` `domination/*.cfg` map configs, `2` visual presets.
  - `.fx` (`83` files), `.sndshd` (`5` files), `.script` (`2` files: `events.script`, `main.script`).

### Q4Max `0.82` gametype and mode catalog (for P7 and P8)

From `q4max/docs/Modes.html`, `q4max/modes/*.cfg`, and live `si_modes` strings:

| `gametype` ID | Mode name(s) | Scope | Stock vs Q4Max | Expected P7/P8 wire focus |
|---:|---|---|---|---|
| `0` | `FFA`, `DM240`, `IFFA`, `IFFA240` | P8 | Stock (`DM`) + Instagib | Minimal state beyond `Duel240` |
| `1` | `TOURNEY`, `TOURNEY240` | P8 | Stock (`Tourney`) | Bracket / arena state in `rvGameState` |
| `2` | `TDM`, `TDM240`, `ATDM`, `ATDM240`, `ITDM`, `ITDM240` | P8 | Stock (`TDM`) + Advanced/Instagib | Team lock / timeout / ready state |
| `3` | `CTF`, `CTF240`, `ICTF`, `ICTF240` | P8 | Stock (`CTF`) + Instagib | Flag status / team overlay |
| `4` | `ARENA`, `ARENA240` | P8 | Stock (`Arena CTF`) | Q3:TA powerup tech bits |
| `5` | `CA`, `CA240` | P8 | Q4Max custom (Clan Arena) | Round timer, alive/dead round state, start-freeze |
| `6` | `CS`, `CTFSBM`, `CTFSBM240` | P8 | Q4Max custom (Capture Strike) | Round state + buy-mode credits + start-freeze |
| `7` | `DUEL`, `DM`, `DUEL240`, `IDUEL240` | **P7 (first target)** | Q4Max custom (Q3-style 1v1 Duel) | Smallest delta surface: ready/warmup, `240` (`4 ms` / `250 Hz`) tick, spec item timers (`g_allowSpecTimers`), overtime |
| `8` | `FTEU`, `FTEU240`, `FTUS`, `FTUS240`, `IFT`, `IFT240` | P8 | Q4Max custom (Freeze Tag) | Frozen player state/thaw progress (`freeze.mtr`), round state |
| `9` | `DEADZONE`, `DEADZONE240` | P8 | Stock `1.3+` | Zone control timer (`si_deadZonePowerupTime`) |
| `10` | `DOM` | P8 | Q4Max custom (Domination) | `DominationPoint` entity snapshots + control progress |

## 4. Verified Q4Max `0.82` `Duel240` wire-delta specification

Populated strictly from observation-only wire captures (zero binary disassembly):
- Live empty `Quake4.net EU DUEL240` (`64.31.29.251:28004`, `Quake4 V1.4.2 win-x86`, `si_mode = DUEL240`, `si_gameType = Duel`, `si_fps = 240`, `si_pure = 1`, `map = mp/l4dm2_1`, `53` pure paks + OS-0 `zz-q4max-game-082.pk4` `0x422cf46b`, `127` live snapshots, `28 ms` snapshot interval = `7 * 4 ms` ticks).
- Live empty `zagrajme` (`193.86.149.121:28004`, `Quake4 V1.4.2 linux-x86`, `si_mode = vpv`, `si_fps = 90`, `si_pure = 1`, `22` pure paks + OS-0 `0x422cf46b`, `579` live snapshots).
- Real 240 Hz Q4Max `0.82` POV `.ndmo85` combat demo (`FFA240`, `mp/q4dm1`, `si_fps = 240`, `63,644` packets, `59,823` consecutive snapshots, `61,092` reliables, `1,908.3 s` match) replayed end-to-end through `openQ4-client_arm64`'s C++ retail demo player (`playNetTimeDemo`: `475,987` simulation tics at `250 Hz`, `complete=1`, `0` malformed/truncated/overflow/mismatch/desync errors across remote players, rockets/grenades/nails/hyperblaster, 20 B hitscans, active-only powerups, compact `id=6` effects, bots, kills, gibs, and respawns, plus `56,524` Metal 3 rendered off-screen combat frames with `pso_after_frame1=0`).

### Snapshot framing and handshake deltas

1. **Tagless snapshot framing (`ASYNC_WRITE_TAGS = 0`):** Confirmed identically on `win-x86` (`Duel240`), `linux-x86` (`zagrajme`), and `FFA240` POV demo. No 4-byte `tagSeed`, no 4-byte `unrelTag`, and no 32-bit per-entity `entityTag`; byte `20` starts immediately with `uint16 unreliableQueueSize`.
2. **Live `authrequired` (`CDK_WAIT`) backoff:** Resending OOB `connect` every `1–3 s` resets the ~10 s `CDK_WAIT` timer on retail `1.4.2` / `Q4Max 0.82` servers (`Quake4.net EU`, `PlayQ4 NJ`, `Quake for Newbies`, `zagrajme`, `High Table`). Backing off OOB `connect` retries to `11.5 s` while `retailAuthPending` with no CD key lets all tested servers fall through cleanly to `pureServer`.
3. **Pure handshake and `clientDataChecksum`:** `fs_game = "q4max"` pure reload + disk-scanned OS-0 `zz-q4max-game-082.pk4` (`0x422cf46b`) + retail `clientDataChecksum` (excluding `baseoq4` and unreferenced paks) is accepted verbatim by live `Quake4.net EU DUEL240` and `zagrajme`.

### Per-class snapshot bit-delta table

`state_bits` excludes the `12`-bit `entityNum` and header (`spawnId` + `entityDefNumber`) and omits the `32`-bit check tag (absent in Q4Max `0.82`).

| Spawnclass / Section | Vanilla `1.4.2` full `state_bits` (verified) | Q4Max `0.82` full / base layout (verified) | Delta (Q4Max - Vanilla) | Exact field-level delta |
|---|---:|---:|---|---|
| Snapshot framing | `tagSeed(32) + unrelTag(32) + N * entTag(32)` | `0` tag bits (`ASYNC_WRITE_TAGS = 0`) | `-64 - 32N` bits | Skip `tagSeed`, `unrelTag`, and per-entity `entityTag` |
| `idPlayer` (local / `hasPlayerState = 1`) | `1,237..1,404` (med `1,340`; `207` B base) | `1,120` base bits (`144` B base with `invPowerups = 0`; `+32` per active powerup) | `-494` bits when `invPowerups = 0`; `+32` per active powerup | **`+32` b** `lastDamageTime` (`int32`) after `armor`; **`-32` b** `connectTime` removed after `isChatting`; **`5` b** (`4` fixed delta fields: `1+2+1+1`, bit 0 = alive/hasWeapon) replacing conditional `hasWeaponState`/`ammoClip`/`inBuyZone` before `cash`; **`10`-bit** `ammo[0..15]` (`+16` b, sentinel `1023 = -1`); **`+2` b** extra delta field after `ammo[15]`; **active-only** `powerupEndTime[i]` (`if (invPowerups & (1 << i)) ReadLong()`, `-512` b when `0` active) |
| `idPlayer` (remote / `hasPlayerState = 0`) | `110` B base (`874..880` bits) | `112` B base (`892` bits; `860` state bits) | `+16` bits (`+16` delta fields) | Same `idPlayer` body deltas as local (`+32` `lastDamageTime`, `-32` `connectTime`, `5`-bit fixed fields before `cash`), plus **`16` x `1`-bit** per-slot weapon/ammo availability delta fields immediately after `hasPlayerState == 0` (`61` distinct patterns verified) |
| `idItem` (static map pickup) | `1` (`5` B base) | `1` (`5` B base) | `0` (unchanged) | Identical (`srvReady` 1 bit) |
| `idItem` (dropped weapon) | `137..233` (`45` B base) | `137..233` (`45` B base) | `0` (unchanged) | Identical (`rvPhysics_Particle` + `srvReady` 1 bit) |
| `idItemPowerup` | `137..233` (`45` B base) | `137..233` (`45` B base) | `0` (unchanged) | Identical (`rvPhysics_Particle` + `srvReady` 1 bit) |
| `idProjectile` | `161` exact (non-sync) / `rvPhysics_Particle + 161` (sync) | `155` exact (non-sync) / `rvPhysics_Particle + 155` (sync) | `-6` bits | **`ownerNum` (`6` bits) removed** after `launchDir` (`ReadDir(24)`) |
| `rvEffect` (`func_fx`) | `255` exact (`60` B base) | `255` exact (`60` B base) | `0` (unchanged) | Identical (`idPhysics_Static` + bind + decl + loop) |
| `rvViewWeapon` / `idAnimatedEntity` | `0` exact (`4` B base) | `0` exact (`4` B base) | `0` (unchanged) | Identical (`0` state bits) |
| `GameState` (`ent 4095`, `idMultiplayerGame::WriteToSnapshot`) | `600 + 71 * N_ingame` bits (`600` for `0` players, `742` for `2`, `813` for `3`) | `601 + 71 * N_ingame` bits (`+1` bit in full and delta) | **`+1` bit** (`+1` delta field) | One `1`-bit delta field immediately **before** the `ping[i]` loop (between per-player `frag`/`teamFrag`/`deadZoneScore`/`wins` and `ping[i]`), followed immediately after `ping[i]` by the standard retail `ReadRelayedUsercmd` stream ending in `otherClient = 32` (`0..7` pad bits; at `> 60 Hz`, relayed usercmd counts per client exceed the `60 Hz` ceiling of `10` and are bounded by `MAX_USERCMD_BACKUP = 256`) |

### Game reliable (`0..47+`) and unreliable (`0..6+`) delta table

| Direction / Channel | ID | Vanilla `1.4.2` | Q4Max `0.82` observed layout (`Duel240` / `zagrajme` / `FFA240`) |
|---|---:|---|---|
| S->C game reliable | `0` (`SPAWN_PLAYER`) | `5` B (`byte client`, `int32 spawnId`) | **`5` B (`37` bits packed)**: `5`-bit `clientNum` (`0..31`) + `int32 spawnId` (no byte alignment between fields; e.g. `client=0, spawnId=1/2/3` starts with `0x20`/`0x40`/`0x60`) |
| S->C game reliable | `1, 2, 4, 7, 8, 13, 16, 18, 19, 20, 23, 24, 25` | Stock retail `1.4.2` | Identical layout and byte lengths (`STARTSTATE` `id=16`, `SERVERINFO` `id=8`, `PORTALSTATES` `id=13`, `EVENT` `id=18`, `DEATH` `id=20`, `ALL_STATS` `id=23`) |
| S->C game reliable | `21` (`GAMESTATE`) | `7` B base (`gameType`, `currentState`, `nextState`, `nextStateTime`) + Tourney arenas | **Compact `2` B or `6` B** (both `DM` and `Duel240`): byte 0 = `currentState` (`bits[0..2]`) \| (`nextState` `bits[3..5]` `<< 3`); if `nextState != 0`, `int32 nextStateFrame` (`nextStateTime = nextStateFrame * gameLocal.GetMSec()`); trailing byte (`0x04` in `DM`, `0x28` in `Duel240`). Verified across `WARMUP` (`01 28` / `01 04`), `COUNTDOWN->GAMEON` (`1a fc c5 02 00 04`), `GAMEON` (`1b ...` / `03 04`), `GAMEREVIEW` (`05 04`), `GAMEREVIEW->NEXTGAME` (`35 64 14 0a 00 04`) |
| S->C game reliable | `42` | Absent | `1` B (`00`), sent once at map init on `Duel240`, `zagrajme`, and `FFA240`; safely consumed |
| S->C game reliable | `47` | Absent | `4` B (`int32` server `gameFrame`, `365` occurrences in `FFA240`); periodic frame sync, safely consumed |
| S->C game reliable | `>= 39` (other) | Absent | Consumed and logged at `DPrintf` without disconnecting or desyncing |
| C->S game reliable | `>= 39` | Absent | Suppressed in retail `2.85` mode (`NETDEMO_MAX_GAME_RELIABLE_ID = 38`) |
| S->C game unreliable | `0` (`EVENT`) | `5..6` B | Identical (`5..6` B, `564` occurrences in `FFA240`) |
| S->C game unreliable | `1` (`EFFECT`) | `42` B | Identical if sent (`0` occurrences in `FFA240`; replaced by `id=6`) |
| S->C game unreliable | `2` (`HITSCAN`) | `32..62` B (`muzzleOrigin` + `fxOrigin`) | **`20` B (1 ray) / `50` B (11 shotgun rays)** (`-12` B): `int32 hitscanDefIndex` + `6`-bit `ownerNumber` + `idVec3 muzzleOrigin` + `num_hitscans * ReadDir(24)` (`fxOrigin` omitted; `fxOrigin = muzzleOrigin`) |
| S->C game unreliable | `5` | Absent (**collides with openQ4 `TEAMINFO`!**) | **`12` B exact** (`idVec3` world position, `20` occurrences in `FFA240`); must NOT dispatch to openQ4 `TEAMINFO` |
| S->C game unreliable | `6` | Absent (**collides with openQ4 `ITEMTIMERS`!**) | **`28` B exact** compact `EFFECT` (`int32 declIndex` + `idVec3 origin` + `idCQuat quat`, `478` occurrences in `FFA240`); spawns `rvClientEffect`, must NOT dispatch to openQ4 `ITEMTIMERS` |
| S->C game unreliable | `>= 4` (other) | Absent | Ignored cleanly at `DPrintf` (never `Error()` or openQ4 `HITINFO`/`SCOREPLUM`) |

## 5. Exact CLI workflow (`tools/q4proto/q4max_diff.py`)

All runtime captures and generated JSON reports go under `work/q4proto/` (gitignored). Never commit `.pk4`, `.zip`, `.ndmo85`, `.q4pcap`, CD keys, or `com_guid`.

### Inspect Q4Max `0.82` paks read-only (checksums and decl diff)

```zsh
python3 tools/q4proto/q4max_diff.py inspect-paks \
  /path/to/q4max082.zip \
  --base-pak-dir "/path/to/Quake 4/q4base"
```

### Generate the vanilla `1.4.2` baseline report from retail demos

```zsh
python3 tools/q4proto/q4max_diff.py analyze-demo \
  "/path/to/Quake 4/q4mp/demos/id_serverdemo.ndmo85" \
  --pak-source "/path/to/Quake 4/q4base" \
  --out work/q4proto/vanilla-serverdemo.json

python3 tools/q4proto/q4max_diff.py analyze-demo \
  "/path/to/Quake 4/q4mp/demos/id_perftest.ndmo85" \
  --pak-source "/path/to/Quake 4/q4base" \
  --out work/q4proto/vanilla-perftest.json
```

### Option A: Analyze a recorded Q4Max `0.82` `.ndmo85` demo directly

```zsh
python3 tools/q4proto/q4max_diff.py analyze-demo \
  work/q4proto/q4max-duel240.ndmo85 \
  --pak-source "/path/to/Quake 4/q4base" \
  --pak-source /path/to/q4max082.zip \
  --out work/q4proto/q4max-duel240.json

python3 tools/q4proto/q4max_diff.py diff \
  work/q4proto/vanilla-serverdemo.json \
  work/q4proto/q4max-duel240.json \
  --markdown
```

### Option B: Capture a live Q4Max `0.82` `Duel240` session (sanitized OOB, `s2c`-only raw channel frames)

OOB packets (`connect`, `gameAuth`, `rcon`, `infoResponse`) and all `c2s` packets (`CLIENTINFO` userinfo, chat, client game commands) are written strictly as sanitized decoded JSON with zero `raw_hex` (zero CD keys, zero `com_guid`, zero passwords, zero raw userinfo). Only post-handshake `s2c` channel packets include `raw_hex` so tag-synced snapshot resynchronization works on live server snapshots while `c2s` game reliable IDs and lengths are still cataloged from the decoded records.

```zsh
# 1. Start the sanitizing raw-channel capture proxy toward a live Q4Max Duel240 server (e.g. BaseQ.fr)
python3 tools/q4proto/q4max_diff.py capture \
  --listen-host 127.0.0.1 --listen-port 28014 \
  --target-host 185.157.244.204 --target-port 28005 \
  --capture work/q4proto/captures/q4max-duel240.q4pcap

# 2. Connect the retail 1.4.2 Q4Max client (or openQ4 once #171 lands) to 127.0.0.1:28014,
#    join/ready/spawn for 10-20 seconds, fire weapons and pick up an item, then disconnect and Ctrl-C the proxy.

# 3. Run snapshot analysis and diff against the vanilla baseline
#    Note: tagged vanilla 1.4.2 streams produce per-class state_bits histograms via TagSyncedSnapshotDecoder.
#    Tagless Q4Max 0.82 streams (ASYNC_WRITE_TAGS = 0) set metadata.tagless_mode = true and catalog
#    pure paks, snapshot counts, game reliables, and game unreliables; bit-level Q4Max entity/gamestate
#    parity is verified directly by openQ4-client's C++ decoder (live Q4Max connects, real 240 Hz
#    .ndmo85 playNetTimeDemo, and Scenario 10 loopback E2E).
python3 tools/q4proto/q4max_diff.py analyze-capture \
  work/q4proto/captures/q4max-duel240.q4pcap \
  --pak-source "/path/to/Quake 4/q4base" \
  --pak-source /path/to/q4max082.zip \
  --out work/q4proto/q4max-duel240.json

python3 tools/q4proto/q4max_diff.py diff \
  work/q4proto/vanilla-serverdemo.json \
  work/q4proto/q4max-duel240.json \
  --markdown
```

For delta-only comparisons of tagged vanilla streams (`player_marine_mp [remote]`), you can also diff against `work/q4proto/vanilla-perftest.json` (which contains delta-state distributions for remote players in `delta-mode median delta`). Standard summary-only `.q4pcap` files produced by `tools/q4proto/q4proto_proxy.py` are also accepted by `analyze-capture` for reliable ID/size cataloging (`metadata.has_raw_snapshots = false`); tagged per-entity bit-boundary measurement requires a tagged `.ndmo85` demo or raw-channel `.q4pcap` from `q4max_diff.py capture`, while tagless Q4Max `0.82` bit-level layout verification uses the C++ retail demo player (`playNetTimeDemo`) and Scenario 10.
