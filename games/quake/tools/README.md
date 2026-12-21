# Single player data probe

`q1-sp-probe.c` finds classic and rerelease Quake data for Ironwail. It reads file headers and PAK directories, writes nothing, and never touches QuakeWorld's `source` state. The app carries it as `Contents/Helpers/q1-sp-probe`; a checkout compiles it into `work/q1-metal/bin` on first use.

```zsh
zsh scripts/q1-metal.zsh sp status       # both Steam depots, installed Steam copies and the folder chosen earlier
zsh scripts/q1-metal.zsh sp probe <dir>  # one Quake, rerelease or id1 folder
zsh tools/test-q1-sp-probe.zsh           # also run by scripts/test-q1-metal-bundle.zsh
```

Each flavor reports its best source: ready first, then most games, then most bytes.

| Key | Value |
|---|---|
| `sp_schema` | `1` |
| `sp_<flavor>_ready` | `1` when the base game is usable. `classic` needs a `pak0.pak` and `pak1.pak` pair, `rerelease` a single registered `pak0.pak` and `QuakeEX.kpf` |
| `sp_<flavor>_source`, `_dir`, `_bytes` | `depot`, `steam` or `folder`, the folder that holds `id1`, and the size of the PAKs, KPF and tracks seen so far |
| `sp_<flavor>_<game>` | State of `id1`, `hipnotic` or `rogue`, plus `dopa`, `mg1` and `mg3` for `rerelease` |
| `sp_<flavor>_<game>_tracks` | Usable `music/trackNN.ogg` numbers |
| `sp_rerelease_kpf`, `sp_rerelease_localization` | KPF state and folders with loose `loc_*.txt` files |
| `sp_available` | Valid games as `<flavor>/<game>`. An expansion can be listed while its base is not ready |
| `sp_installed` | Games already imported into the app. Empty until the importer exists |
| `sp_problem` | `<path>:<state>` for everything that was refused |

States: `ok`, `missing`, `growing`, `truncated`, `too-many-entries`, `bad-header`, `bad-directory`, `bad-markers`, `case-collision`, `unreadable`.

A file is `growing` for 5 seconds after its last write, while a `.tmp`, `.download`, `.downloading` or `.part` file sits beside it, or while Steam is still installing the game. Every consecutive `pakN.pak` is checked because Ironwail loads all of them, with at most 2,048 entries each. Symbolic links are ignored.
