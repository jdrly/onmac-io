# The launcher kit

The Swift every launcher window here is built from: Quake Live's, and after it Quake 4's, the
first start of Quake and Quake II, and the pack. One folder that the apps compile in; nothing
is copied between them.

The design is a file of its own that is not published. The kit takes its values
from that file, not from pictures of it.

Status (2026-11-24): compiled on macOS 27 with Xcode 27.2 and drawn in the five themes. On it
so far ([`../games`](../games/README.md)): the Quake Live launcher, Quake 4's window (no app
yet; on the shared backend), and the first-start window of Quake and Quake II (a program, not yet
in a bundle), and the pack's window (`../games/pack`; drawn and driven in a sandbox, no app yet).

## What is where

| Path | What |
|---|---|
| `tokens.json` | The pen file's variables, as its CLI prints them: 19 colours in five themes (`ql`, `q4`, `q1`, `q2`, `pack`), three radii, two font names. |
| `Sources/Tokens.swift` | Generated from `tokens.json`. Not edited by hand. |
| `Sources/Theme.swift` | `Theme` and its place in the environment, the bundled typeface, text at the design's line heights, the icons. |
| `Sources/Controls.swift` | The pen's 17 components: primary button, busy status, secondary, menu and popup buttons, switch, segmented control, progress, the four step markers, the radio mark, the window's three dots. |
| `Sources/Rows.swift` | A panel of rows with hairlines, and the rows: a setting, a step, a choice, a disclosure, the updates row, the lines under a main action. |
| `Sources/SteamGame.swift` | What a game that Steam installs and starts tells a window, and the pieces of such a window written once: the install's steps and button, the wait for Steam's download, Play with the stages of a start, the Retina and Steam rows, the More menu. |
| `Sources/Window.swift` | `LauncherWindow` (a game's picture and wordmark, the body, the footer), `GameStage` (the same game inside the pack's window), and drawing a view into a PNG without a window. |
| `Sources/Gallery.swift` | Every component on one sheet, in one theme. |
| `Sources/AppPlace.swift` | Where an app runs from: a place macOS made up for one launch, a disk image and a temporary folder are told by the path, and the app then only says so. |
| `Sources/OldInstall.swift` | The question about a QL on Mac 0.1.0 install that has its own Steam, for every window: the gate (what was asked, what waits behind it) and its views (the two rows, the buttons, and the whole of it for a launcher's window). |
| `Sources/Backend.swift` | Running a backend script, reading its output line by line, and stopping a command that runs (`Backend.stop`, every model's Cancel). |
| `Sources/LauncherProfile.swift` | Per-game unified launcher profiles (`q1`, `q2`, `q3`, `ql`, `q4`), sRGB palettes, artwork crop rects, social links, capabilities, and 1100×700 shell metrics. |
| `Sources/LauncherShell.swift` | Shared 1100×700 dark-only SwiftUI launcher shell, full-bleed artwork + scrim overlays, separate navigation state, Escape focus restoration, modal dialogs, notices, and preview-only Prototype Director. |
| `Sources/LauncherStage.swift` | Game-agnostic left-stage views (status, logo/heading, source cards, Steam command box, file checks, determinate/indeterminate progress, session readout, fixed y=520 action bar, footer). |
| `Sources/LauncherDrawer.swift` | Shared right-side drawer chrome (512×676, radius 28, blur/Reduce Transparency support), cards, section headers, switch style, and uniform per-tab button width measurement. |
| `Sources/LauncherSettings.swift` | Data-driven Settings drawer with equal-width tabs, uniform action button widths across idle/busy/applied/disabled labels, toggles, menus, value rows, and custom row slots. |
| `Sources/LauncherCommunity.swift` | Social drawer rendering each profile's Discord and website links with uniform Join/Open pills. |
| `Sources/LauncherLegal.swift` | Legal info drawer, nested License reader with scroll preservation, and bundle `Licenses/` loader. |
| `Sources/LauncherReleases.swift` | Patch notes drawer and Markdown-to-native-block parser. |
| `Sources/LauncherReleaseClient.swift` | Read-only public GitHub release history with per-game disk cache. |
| `launcher-sources.list` | Ordered list of shipping flat `Launcher*.swift` source files for per-game `app/build.zsh` integration (excludes preview fixtures and Prototype Director). |
| `LICENSE` | MIT License for the launcher kit source code and tooling. |
| `tools/LauncherFixtures.swift` | Deterministic fixture provider and preview-only Prototype Director catalog, compiled only with `-D LAUNCHER_PREVIEW` in `render.zsh` and `test-releases.zsh`. |
| `tools/ShellRenderMain.swift` | Sparkle-free standalone `--render` harness for `LauncherShellView` fixtures. |
| `Resources/Fonts/` | Barlow Condensed Bold, the display face, under the SIL Open Font License (its text is beside it). |
| `scripts/tokens.py` | `pen` reads the variables out of the pen file, `swift` writes `Tokens.swift`, `check` fails if either is stale. |
| `render.zsh` | Compiles the kit alone and draws the gallery in every theme (on a Mac, nothing shown). |
| `test-cancel.zsh` | Measures how a command is stopped (on a Mac; it starts only zsh and sleep). |

## How an app uses it

- For Patch notes, pass `.github(profile: profile, offeredVersion: Q1NativeUpdates.availableVersion)`
  or the equivalent Sparkle display version. The drawer matches `CFBundleShortVersionString`.
  Keep `checkNow()` on Update now and avoid the automatic `windowOpened()` prompt during a custom offer.
- Run `zsh games/shared/kit/test-releases.zsh [output-folder]` on a Mac. The optional folder
  receives the Q1 offer and drawer PNGs saved in CI as `patch-notes`.
- It compiles `kit/Sources/*.swift` with its own sources, and copies `kit/Resources/Fonts` and
  its game's pictures into `Resources/Fonts` and `Resources/Art` (`../build.zsh` does both).
- It calls `Kit.registerFonts()` before its first window.
- A game is a folder beside the kit (`../games/ql`): its model, its art, its views. It offers
  two views of the same model: its whole window, and its stage for the pack.
- A theme is set once on a game's view (`.theme(.ql)`). Everything inside reads it from the
  environment, so a game's stage keeps its colours inside the pack's window.
- Nothing in the kit or in a game's folder knows the app around it. The app hands in its name
  and what its updater shows (`AppUpdates`).
- A window without a title bar takes `.underTitleBar()`: SwiftUI makes such a window higher
  than its content by the hidden title bar (32 pt, measured), and this takes that off.

## After a change to the pen file

```sh
app/kit/scripts/tokens.py pen      # where the pen.dev CLI is installed
app/kit/scripts/tokens.py swift
app/kit/scripts/tokens.py check
app/kit/render.zsh                 # on a Mac: work/kit-renders/kit-<theme>.png
```

A component's own numbers (a button's 52 pt, a switch's 38 by 22) are in `Controls.swift`
beside the view. They were read from the pen's components with their variables unresolved, so
that a colour is a theme's field and not one theme's value.

## Where the kit differs from the pen file

- **Body text is the system font.** The pen sets it in Inter and says that Inter stands in for
  it. Sizes and line heights are the pen's. Weights are drawn one step lighter than the pen
  names them (its 500 as regular, its 600 as medium): at the same weight the system font is
  visibly heavier than the pen's Inter, and one step down is what looks like the design.
- **Icons are the system's symbols**, where the pen draws Lucide's (play, download, retry,
  window, chevrons, check, warning, ellipsis). One icon per meaning, in `KitIcon`.
- **Menus are the system's.** A menu or popup button wears the kit's look and opens an
  `NSMenu`. The pen's drawn menu is close to what macOS shows.
- **The window's three buttons are macOS's**, at its positions (centres 16 pt from the top,
  16, 39 and 62 pt from the left on macOS 27; the pen has them at 22 pt, and 22, 42 and 62).
  The pen's dots are drawn only into pictures rendered without a window.
- **The window's corner and edge are macOS's**, not the pen's 16 pt radius and hairline.
- A disabled primary button and the hover and pressed looks are not in the pen: 45% opacity,
  as the pen's other disabled controls have it, and a slight change of brightness or edge.

## Cancel

A model's Cancel stops the backend's command with `Backend.stop`: SIGTERM to the command's
process group, so that the step's own program (a download, a Wine step) ends with the script.
A signal to the script's one process would not do: a shell holds its trap back until the
program it waits for has ended.

Measured on macOS 27 by `test-cancel.zsh` (2026-11-24), against a stand-in script with the
backends' trap and a step that runs eight seconds:

| How it is stopped | The step's program gone after | The script ended after |
|---|---|---|
| `Backend.stop` | 21 ms | 42 ms, with 130 and "@error Cancelled" |
| Foundation's `terminate()`, which QL on Mac 0.1.0's Cancel calls | 21 ms | 43 ms, the same |
| a signal to the script's one process | 7.9 s (it ran to its end) | 8.0 s |

Foundation starts a command as the leader of a process group of its own and `terminate()`
signals that group, so 0.1.0 does the right thing as shipped. `Backend.stop` says it outright
and never signals a group the command does not lead. A Wine process the cancelled command
itself started is in that group too, as it always was.

## A QL on Mac 0.1.0 install

QL on Mac 0.1.0 keeps Steam, with its login, and Quake Live in a bottle of its own. **Anything in
any app that would make a Steam in the shared folder asks first**, through one gate
(`OldInstallGate`): update QL on Mac (its update moves both to the shared folder), or start with
a new Steam and sign in again. A window's model asks `mayMakeSteam(then:)` before such a step;
if the question opens, the step waits behind it and goes on by itself after "Start with a New
Steam". "Not Now" puts it off until the next such step. Nothing is stored: the question ends by
itself once QL on Mac has moved its bottle or a shared Steam exists (the backend's `old_ql` and
`bottle` lines).

| Window | What makes a Steam there | Where the question shows |
|---|---|---|
| The pack | an install with Quake 4 or Quake Live in it (box, stage, Try Again, Install All Four), Download on Steam of Quake or Quake II | on the stage, at the start and at each such step |
| Quake 4's window | Download on Steam | in Install's place |
| The first-start window of Quake and Quake II | Download on Steam | in the choices' place, once the button is pressed (the backend is asked then) |

"Open QL on Mac" opens the app by its bundle id and does nothing else. No app but QL on Mac
itself moves or uses that bottle.

## Licensing

The SwiftUI launcher kit source code and tooling in `games/shared/kit/` are licensed under the MIT
License ([`LICENSE`](LICENSE)), Copyright (c) 2026 Jan Drlý. This keeps the kit GPL-2.0-compatible
when compiled into the Quake app launchers while allowing reuse across future non-GPL macOS ports.

The bundled font file `Resources/Fonts/BarlowCondensed-Bold.ttf` is third-party font software
licensed separately under the SIL Open Font License, Version 1.1
([`Resources/Fonts/BarlowCondensed-OFL.txt`](Resources/Fonts/BarlowCondensed-OFL.txt)).

See [`../../../LICENSING.md`](../../../LICENSING.md) for full monorepo licensing details.
