# Single player data

`q1-sp` finds classic and rerelease Quake data for Ironwail, imports it and starts the engine on it. It never touches QuakeWorld's `source` state, `game`, kept `pak1.pak`, preferences or profile. Free Episode One stays with ezQuake. The app carries the helper as `Contents/Helpers/q1-sp`, a checkout compiles it into `work/q1-metal/bin` on first use. It links only system libraries, including zlib.

```zsh
zsh scripts/q1-metal.zsh sp status                      # both Steam depots, installed Steam copies and the folder chosen earlier
zsh scripts/q1-metal.zsh sp probe <dir>                 # one Quake, rerelease or id1 folder
zsh scripts/q1-metal.zsh sp import depot [dir]          # also: import steam, import folder <dir>
zsh scripts/q1-metal.zsh sp mod <flavor> <dir> [name]   # one unpacked mod for classic or rerelease
zsh scripts/q1-metal.zsh sp run <flavor> <game> <engine> [argument]...
zsh tools/test-q1-sp-probe.zsh                          # both also run by scripts/test-q1-metal-bundle.zsh
python3 tools/test-q1-sp-import.py
```

## Status

Each flavor reports its best source: ready first, then most games, then most bytes.

| Key | Value |
|---|---|
| `sp_schema` | `1` |
| `sp_<flavor>_ready` | `1` when the base game is usable. `classic` needs a `pak0.pak` and `pak1.pak` pair, `rerelease` a single registered `pak0.pak` and `QuakeEX.kpf` |
| `sp_<flavor>_source`, `_dir`, `_bytes` | `depot`, `steam` or `folder`, the folder that holds `id1`, and the size of the PAKs, KPF and tracks seen so far |
| `sp_<flavor>_<game>` | State of `id1`, `hipnotic` or `rogue`, plus `dopa`, `mg1` and `mg3` for `rerelease` |
| `sp_<flavor>_<game>_tracks` | Numbers of usable `music/trackNN` files: `ogg`, `opus`, `mp3`, `flac`, `wav`, `it`, `s3m`, `xm`, `mod` or `umx` |
| `sp_rerelease_kpf`, `sp_rerelease_localization` | KPF state and folders with loose `loc_*.txt` files |
| `sp_available` | Valid games as `<flavor>/<game>`. An expansion can be listed while its base is not ready |
| `sp_installed` | Imported games as `<flavor>/<game>`, while every file still has its imported size and the flavor has its base game |
| `sp_<flavor>_mods` | Mods Ironwail can load, as `<name>:local` or `<name>:downloaded` |
| `sp_busy` | `import` or `play` while one runs |
| `sp_import_bytes`, `sp_import_total` | Progress of the running import, otherwise `0` |
| `sp_problem` | `<path>:<state>` for everything that was refused. Imported files start with `installed/`, mods with `mods/` |

States: `ok`, `missing`, `growing`, `truncated`, `too-many-entries`, `bad-header`, `bad-directory`, `bad-markers`, `case-collision`, `unreadable`, `damaged`, `unsafe`.

A file is `growing` for 5 seconds after its last write, while a `.tmp`, `.download`, `.downloading` or `.part` file sits beside it, or while Steam is still installing the game. Every consecutive `pakN.pak` is checked because Ironwail loads all of them, with at most 2,048 entries each. Symbolic links are ignored.

## Import

Everything lives in `sp` inside the player folder (`QOM_GAME_DIR`):

| Path | Content |
|---|---|
| `data/<number>/<flavor>` | The active generation and its `.manifest` of sizes and paths. The highest number is active |
| `mods/<flavor>/<name>` | Local mods, marked by their own `.manifest`, and add-ons the engine downloaded |
| `profiles/<flavor>/<game>` | Saves, configs and screenshots, written only by the engine |
| `home` | `HOME` of the engine when the app starts it |
| `lock` | Held by a running import or game |

An import copies the PAKs, `QuakeEX.kpf`, `localization/loc_*.txt` and numbered tracks of the six known games into `data/.new`, under lowercase names. APFS clones them when the source is on the same volume. It then checks the copies: PAK directories, the CRC of every KPF entry, Ogg and FLAC checksums, and the structure of the other music formats. It compares every source file with what it was at the start, flushes the copies to disk and activates them with one rename. A failed, canceled or killed import leaves the previous generation active, and the next import removes what it left.

Games the source does not have are kept from the previous generation as hard links. A broken expansion or track is left out and reported in `sp_problem`. A broken base game or KPF stops the import. A MOD without a known channel tag, and any track cut off in the middle of its data, counts as broken.

`sp mod` takes a folder of files as Ironwail loads them and skips names that start with a dot. It refuses symbolic links, programs and libraries (by name or by content), names that differ only in case, broken PAKs and folders Ironwail would not list. Importing the same name again replaces a local mod in one step, but never a downloaded add-on.

`sp run` starts the given engine with the generation, the mods folder, the flavor's profile and `-game`. The engine keeps the lock until it exits, so imports wait for the game and a game never starts during an import. Whatever launches Ironwail has to go through it.

In the app, `Contents/Resources/launcher-sp.conf` starts `q1-sp run` with the bundled Ironwail, fullscreen, and logs to `q1-metal-sp.log`. The launcher takes the game from the `game` preference and selects it with `APPLAUNCHER_PLAY=1`, `APPLAUNCHER_PROFILE=sp` and both of these, which have no default:

| Variable | Value |
|---|---|
| `Q1M_SP_FLAVOR` | `classic` or `rerelease` |
| `Q1M_SP_GAME` | `id1`, another imported game or a mod name |

Extra arguments of the launcher follow. `Q1M_LAUNCH_ARGS`, `Q1M_VIDEO` and the frame cap belong to ezQuake and never reach Ironwail. `python3 tools/test-q1-launch.py <app> [mkq1fixture]` starts both engines of a staged app on synthetic data. `python3 tools/test-q1-upgrade.py <1.0.0 app> <1.1.0 app> <mkq1fixture>` gives 1.0.0 free or registered QuakeWorld data, upgrades it, imports and plays single player, rolls back and upgrades again.
