# Sites

Static Astro + React websites in this `pnpm` workspace, sharing components, styles, structured data, and GitHub Releases loaders from `@onmac/shared` (`../packages/shared/`).

## Sites

| Directory | Package | Purpose |
|---|---|---|
| `sites/hub/` | `@onmac/hub` | `onmac.io` main index of native macOS ports |
| `sites/quake/` | `@onmac/quake` | Quake series landing page |
| `sites/quake1/` | `@onmac/quake1` | Quake native Metal port site |
| `sites/quake2/` | `@onmac/quake2` | Quake II native Metal port site |
| `sites/quake3/` | `@onmac/quake3` | Quake III Arena native Metal port site |
| `sites/quake4/` | `@onmac/quake4` | Quake 4 native Metal 3 port site |
| `sites/quakelive/` | `@onmac/quakelive` | Quake Live native Metal port site |
| `sites/swtor/` | `@onmac/swtor` | Star Wars: The Old Republic on Mac site |
| `sites/gw2/` | `@onmac/gw2` | Guild Wars 2 on Mac site |

## Commands

Run from the repository root (Node.js >= 22.22.0, `pnpm`):

```bash
pnpm install
pnpm dev:hub
pnpm dev:quake
pnpm dev:quake1
pnpm dev:quake2
pnpm dev:quake3
pnpm dev:quake4
pnpm dev:quakelive
pnpm dev:swtor
pnpm dev:gw2
pnpm -r build
pnpm check
pnpm test
```

Build a single site:

```bash
pnpm --filter @onmac/<site> build
```

## Licensing

- Website source code (`sites/*/src/`): MIT License ([`LICENSE`](LICENSE)).
- Brand identity, artwork, OG cards, favicons, and icons (`sites/*/public/art/`, `og.png`, `favicon*`, `icon-*`): All Rights Reserved, excluded from MIT. See [`../LICENSING.md`](../LICENSING.md).
