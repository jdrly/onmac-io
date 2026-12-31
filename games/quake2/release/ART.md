# Quake II Native artwork

The code in this repository is under its open source licences (Q2PRO under [GPL-2.0](../LICENSE),
`applauncher` under [LGPL-2.1](../../shared/applauncher/LICENSE), and the shared SwiftUI launcher
kit under [MIT](../../shared/kit/LICENSE)). Those licences grant no
rights to the artwork or trademarks below. Quake II is a trademark of id Software LLC.
Bethesda Softworks publishes the game. This project is unofficial and is not made, endorsed,
or supported by id Software or Bethesda.

## Launcher artwork (bundled in `Quake II Native.app`)

The [launcher build](../app/build.zsh) copies only `q2-background.jpg` and `q2-logo.png` into
`app/.build/Resources/Art/`, and [`scripts/q2-metal.zsh`](../scripts/q2-metal.zsh) stages only
that pair into `Contents/Resources/Art/`. Neither file is under this repository's open source
licences.

| File | What it is | Origin & SHA-256 |
|---|---|---|
| `app/Resources/Art/q2-background.jpg` | Full-bleed Quake II launcher painting (`01-impact-on-stroggos.jpg`). | `docs/designs/quake-ii-art-studies/01-impact-on-stroggos.jpg`, SHA-256 `0814a575578bebc11a13244503a9ce23aba073f5d2fcf2111033c9e4a7075d7f` |
| `app/Resources/Art/q2-logo.png` | Transparent Quake II title wordmark (`q2-title.png`). | `docs/designs/preview/public/art/q2-title.png`, SHA-256 `d816172ad52c601240b7d9d6146932009bebabbfb92f68502012f22c39fb62bb` |

## Retained reference Steam assets (not bundled by the launcher)

Two unchanged Steam library assets for Quake II (app 2320) belong to id Software LLC and are
kept in the repository for reference (the README uses the library picture).

| File | What it is | Origin & SHA-256 |
|---|---|---|
| `docs/design-assets/q2-steam-library-hero.jpg` | Steam's library picture for Quake II (app 2320), 1920 by 620. Used in `README.md`. | `https://shared.steamstatic.com/store_item_assets/steam/apps/2320/library_hero.jpg`, fetched 2026-11-24, unchanged, SHA-256 `fcd199ad3926801f0b0ca61d4a17e856692b39d9b8ee77b177c64bb52118887e` |
| `docs/design-assets/q2-steam-logo.png` | Steam's library logo for Quake II, 1280 by 720. | `https://shared.steamstatic.com/store_item_assets/steam/apps/2320/logo_2x.png`, fetched 2026-11-24, unchanged, SHA-256 `22d3c5fb79d0f6f46bf67d9957d766d3c348aebf4233e6c4d48656559c4a4ff1` |

## App icon

The [Liquid Glass icon](AppIcon.icon) combines two redrawn vector layers,
[the crescent](AppIcon.icon/Assets/crescent.svg) and
[the numeral](AppIcon.icon/Assets/numeral.svg), as specified in
[icon.json](AppIcon.icon/icon.json). Both follow id Software's
Quake II emblem. The icon contains no bitmap from the game.

The app and repository contain no game data. The optional 1998 demo downloads separately
and remains under id Software's demo licence.

## HUD and console

The [generator](../scripts/gen-q2-hud.py) draws the [HUD numbers and text](../assets/q2-hud/pics)
from fonts under the SIL Open Font License 1.1. In Modern, Barlow Condensed Bold
(© 2017 The Barlow Project Authors, [licence](../../shared/kit/Resources/Fonts/BarlowCondensed-OFL.txt))
provides the digits. Noto Sans Mono Bold (© 2015 Google LLC,
[licence](../assets/q2-hud/fonts/OFL.txt)) provides the console and menu text.
The generator draws the cursor, arrows, brackets and sliders from geometric shapes.

Each of the other [generated themes](../assets/q2-hud/themes) uses one face for
both the digits and the character sheet. The original files come from Google Fonts.

* Q4 uses [Chakra Petch Bold](https://github.com/google/fonts/tree/main/ofl/chakrapetch)
  (© 2018 The Chakra Petch Project Authors, [licence](../assets/q2-hud/fonts/ChakraPetch-OFL.txt)).
* CPMA uses [Russo One Regular](https://github.com/google/fonts/tree/main/ofl/russoone)
  (© 2011-2012 Jovanny Lemonad, reserved name Russo, [licence](../assets/q2-hud/fonts/RussoOne-OFL.txt)).
* Tech uses [Rajdhani Bold](https://github.com/google/fonts/tree/main/ofl/rajdhani)
  (© 2014 Indian Type Foundry, [licence](../assets/q2-hud/fonts/Rajdhani-OFL.txt)).

The app includes all five notices in `Contents/Resources/Licenses`.
Classic loads the player's own game data. No game fonts are distributed.

The same generator draws the first eighteen crosshairs (`ch1.png` through `ch18.png`) and
the hit marker (`marker.png`) from original geometric shapes. Each 128×128 image
has a tintable white core and a dark outline. No pixels come from game assets or
third-party images. The six Q4-inspired shapes use only procedural geometry.
The halo around the last dot uses 30% white opacity.

Nine more crosshairs (`ch19.svg` through `ch27.svg`) are original geometric SVGs
dedicated to the public domain under
[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). Each has a 256×256
view box, white (`#ffffff`) shapes that take the crosshair color and black (`#000000`)
outlines. They contain only circles, rectangles, lines and paths, and no pixels or
paths from other games.

| File | Shape |
|---|---|
| `ch19.svg` | Ring dot |
| `ch20.svg` | Disc dot, with a 45% white disc |
| `ch21.svg` | Short cross |
| `ch22.svg` | Long cross |
| `ch23.svg` | Solid plus |
| `ch24.svg` | Square dot |
| `ch25.svg` | Diagonal X |
| `ch26.svg` | Arc dot |
| `ch27.svg` | Arc plus |

The 27 health, armor, ammo, weapon and powerup icons are original vector
drawings. The generator draws polygons, lines and rounded rectangles at
four times the output resolution and downsamples them to 128×128 RGBA.
Barlow Condensed Bold supplies the quad numeral.
The 512×384 translucent inventory frame uses a rounded rectangle and two
teal strokes. No retail artwork or game files are inputs to the generator.

The generator synthesizes [the hit sound](../assets/q2-hud/sound/weapons/marker.wav)
from a 1,480 Hz tone and its second harmonic with a smooth attack and exponential
decay. The 55 ms clip uses 44.1 kHz, 16-bit mono PCM and contains no samples
from recordings or other games.
