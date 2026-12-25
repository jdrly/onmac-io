# Contributing

## Naming and Conventional Commits

Use [Conventional Commits](https://www.conventionalcommits.org/) for every commit message, pull request title, issue title, and branch name:

- **Commits, PR titles, and issue titles:** `<type>(<scope>): <summary>`
- **Branch names:** `<type>/<scope>-<n>` (for example `feat/quake3-42`, `fix/web-91`, `chore/repo-85`)

Allowed types: `feat`, `fix`, `docs`, `chore`, `refactor`, `perf`, `test`, `ci`, `build`.

Common scopes: `quake1`, `quake2`, `quake3`, `quake4`, `quake-live`, `launcher`, `shared`, `web`, `hub`, `repo`.

## Technical Rules

- **Native Apple Silicon Metal only:** all ports target `arm64` macOS 15.0+ with direct Metal renderers. Do not introduce OpenGL, `glmt`, Vulkan, MoltenVK, ANGLE, Wine, FEX, or Rosetta translation layers.
- **Zero copyrighted retail assets:** never commit retail game data (`.pak`, `.pk3`, `.pk4`, maps, textures, audio, or proprietary binaries).
- **Zero narrative code comments:** keep code self-explanatory. Keep only `#!` shebangs, mandatory license/provenance headers, load-bearing tool/type/lint pragmas, and untouched upstream patch context.

## Build and Test

### Websites (`sites/`, `packages/shared/`)

Requires Node.js >= 22.22.0 and `pnpm`.

```bash
pnpm install
pnpm dev:hub
pnpm -r build
pnpm check
pnpm test
```

### Shared Launcher Kit and App Launcher (`games/shared/`)

```bash
python3 games/shared/kit/scripts/tokens.py check
zsh games/shared/applauncher/test-session.zsh
zsh games/shared/applauncher/test-recovery.zsh
zsh games/shared/applauncher/test-profiles.zsh
python3 games/shared/applauncher/tests/transfer.py
```

On Apple Silicon macOS with Xcode:

```bash
zsh games/shared/kit/render.zsh
zsh games/shared/kit/test-cancel.zsh
zsh games/shared/kit/test-releases.zsh
```

### Per-Game Ports (`games/<game>/`)

Requires an Apple Silicon Mac (macOS 15.0+), Xcode with the Metal toolchain, Git, Python 3, CMake, Ninja, pkg-config, and Meson (for Quake II and Quake 4). Run commands from each game's directory:

| Port | Build | Tests |
|---|---|---|
| Quake (`games/quake/`) | `zsh scripts/q1-metal.zsh build` | `zsh scripts/test-q1-metal-{source,shaders,bundle,ab}.zsh` |
| Quake II (`games/quake2/`) | `zsh scripts/q2-metal.zsh fetch && Q2M_BUNDLE=app zsh scripts/q2-metal.zsh build` | `zsh scripts/test-q2-metal-{source,validator,bundle}.zsh` |
| Quake III Arena (`games/quake3/`) | `zsh scripts/q3-native.zsh fetch && zsh scripts/q3-native.zsh build && zsh scripts/q3-native.zsh bundle` | `zsh scripts/test-q3-native-{source,bundle}.zsh && zsh scripts/test-q3-vm.zsh` |
| Quake 4 (`games/quake4/`) | `zsh scripts/q4-metal.zsh fetch && zsh scripts/q4-metal.zsh deps && zsh scripts/q4-metal.zsh build` | `zsh scripts/check-q4m-{patches,shaders}.zsh && zsh scripts/test-q4-native-bundle.zsh && zsh scripts/test-q4-config.zsh` |
| Quake Live (`games/quake-live/`) | `zsh scripts/ql-native.zsh build` | `zsh scripts/test-ql-native-{source,bundle}.zsh` |

See each game's `README.md` for full prerequisites, depot import commands, and verification steps.

### CI

[`ci-scope.py`](.github/scripts/ci-scope.py) picks the jobs a change needs. The `gate` job of each game passes only when every picked job passed.

| Tier | What runs |
|---|---|
| Pull request | Linux checks and the engine or launcher jobs of the parts you touched. Kit-only changes build and render each launcher and leave the handover suites to `main`. |
| `main` | The full suite of every game with a changed engine, including the Quake release checks, except jobs that already passed on the same tree in the pull request. |
| Nightly | `nightly.yml` runs everything without caches, unless that commit already passed. |
| Release | Run `gh workflow run nightly.yml` and wait for it to pass on the commit you release. |

Changes to `games/quake/scripts/q1-metal.zsh`, `games/quake/release/` or `games/shared/applauncher/` run the Quake release checks before the merge. Add the `ci:full` label to run everything on any pull request, then push or re-run the workflows.

## Licensing

Directories in this monorepo use distinct licenses. Contributions must match the license of the modified path. See [`LICENSING.md`](LICENSING.md) for the full component table, third-party notices, and trademark disclaimers:

- `games/quake/`, `games/quake2/`, `games/quake3/`, `games/quake-live/`, `games/shared/scripts/`: GPL-2.0-or-later
- `games/quake4/`: GPL-3.0-or-later (with DOOM 3 Additional Terms; game module under Quake 4 SDK EULA)
- `games/shared/applauncher/`: LGPL-2.1-or-later
- `games/shared/kit/`, `sites/*/src/`, `packages/shared/`: MIT (excluding SIL OFL 1.1 fonts and brand/artwork assets)
- Brand, site artwork, OG cards, icons, and per-game artwork: excluded from open-source code licenses
