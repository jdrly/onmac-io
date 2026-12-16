# Quake II Native artwork

The [GPL](LICENSE) and [LGPL](glmt/LICENSE) cover code. They grant no rights to the artwork
or trademarks below. Quake II is a trademark of id Software LLC. Bethesda Softworks publishes
the game. This project is unofficial.

## Setup window

The [setup window build](app/games/q2native/build.zsh) stages two unchanged Steam library
assets for Quake II (app 2320) in `Contents/Resources/Art`. They belong to id Software LLC
and were retrieved from Steam on 2026-11-24.

| File | What it is | Where it came from |
|---|---|---|
| `docs/design-assets/q2-steam-library-hero.jpg` | Steam's library picture for Quake II (app 2320), 1920 by 620. The window's header shows a crop of it. | `https://shared.steamstatic.com/store_item_assets/steam/apps/2320/library_hero.jpg`, fetched 2026-11-24, unchanged |
| `docs/design-assets/q2-steam-logo.png` | Steam's library logo for Quake II, 1280 by 720. The wordmark in the window's header. | `https://shared.steamstatic.com/store_item_assets/steam/apps/2320/logo_2x.png`, fetched 2026-11-24, unchanged |

The README also uses the library picture.

## App icon

The [Liquid Glass icon](release/quake2-native/AppIcon.icon) combines two redrawn vector layers,
[the crescent](release/quake2-native/AppIcon.icon/Assets/crescent.svg) and
[the numeral](release/quake2-native/AppIcon.icon/Assets/numeral.svg), as specified in
[icon.json](release/quake2-native/AppIcon.icon/icon.json). Both follow id Software's
Quake II emblem. The icon contains no bitmap from the game.

The app and repository contain no game data. The optional 1998 demo downloads separately
and remains under id Software's demo licence.

## HUD and console

The [generator](scripts/gen-q2-hud.py) draws the [HUD numbers and text](assets/q2-hud/pics)
from fonts under the SIL Open Font License 1.1. In Modern, Barlow Condensed Bold
(© 2017 The Barlow Project Authors, [licence](app/kit/Resources/Fonts/BarlowCondensed-OFL.txt))
provides the digits. Noto Sans Mono Bold (© 2015 Google LLC,
[licence](assets/q2-hud/fonts/OFL.txt)) provides the console and menu text.
The generator draws the cursor, arrows, brackets and sliders from geometric shapes.

Each of the other [generated themes](assets/q2-hud/themes) uses one face for
both the digits and the character sheet. The original files come from Google Fonts.

* Q4 uses [Chakra Petch Bold](https://github.com/google/fonts/tree/main/ofl/chakrapetch)
  (© 2018 The Chakra Petch Project Authors, [licence](assets/q2-hud/fonts/ChakraPetch-OFL.txt)).
* CPMA uses [Russo One Regular](https://github.com/google/fonts/tree/main/ofl/russoone)
  (© 2011-2012 Jovanny Lemonad, reserved name Russo, [licence](assets/q2-hud/fonts/RussoOne-OFL.txt)).
* Tech uses [Rajdhani Bold](https://github.com/google/fonts/tree/main/ofl/rajdhani)
  (© 2014 Indian Type Foundry, [licence](assets/q2-hud/fonts/Rajdhani-OFL.txt)).

The app includes all five notices in `Contents/Resources/Licenses`.
Classic loads the player's own game data. No game fonts are distributed.

The same generator draws all eighteen crosshairs (`ch1.png` through `ch18.png`) and
the hit marker (`marker.png`) from original geometric shapes. Each 128×128 image
has a tintable white core and a dark outline. No pixels come from game assets or
third-party images. The six Q4-inspired shapes use only procedural geometry.
The halo around the last dot uses 30% white opacity.

The 27 health, armor, ammo, weapon and powerup icons are original vector
drawings. The generator draws polygons, lines and rounded rectangles at
four times the output resolution and downsamples them to 128×128 RGBA.
Barlow Condensed Bold supplies the weapon tags and the quad numeral.
The 512×384 translucent inventory frame uses a rounded rectangle and two
teal strokes. No retail artwork or game files are inputs to the generator.

The generator synthesizes [the hit sound](assets/q2-hud/sound/weapons/marker.wav)
from a 1,480 Hz tone and its second harmonic with a smooth attack and exponential
decay. The 55 ms clip uses 44.1 kHz, 16-bit mono PCM and contains no samples
from recordings or other games.
