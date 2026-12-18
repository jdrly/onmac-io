# Unified Launcher 61-Screen Coverage Report (Order F)

Cross-game integration QA report for the unified macOS SwiftUI launcher kit (`games/shared/kit/`) and the four shipping game adapters:

- **Q1** (`games/quake/`, `quake-metal`, `quake1-v*`): ezQuake 3.6.9
- **Q2** (`games/quake2/`, `quake2-native`, `quake2-v*`): Q2PRO
- **Q3** (`games/quake3/`, `quake3`, `quake3-v*`): Quake3e
- **QL** (`games/quake-live/`, `quakelive`, `quakelive-v*`): ioquakezero
- **Q4** (`games/quake4/`): reserved profile (`LauncherProfile.q4`) only; no engine/app target exists yet.

This report accounts for every one of the 61 reference frames in `SCREENS.md` (reference commit `198f5e7` handoff) using the four Section 8 statuses:

- `implemented`: Wired to real backend/model state in shipping game adapters (and rendered in `--render` suites where applicable).
- `fixture-only`: Rendered or modeled in the shared kit preview harness (`tools/LauncherFixtures.swift`, compiled only with `-D LAUNCHER_PREVIEW`), not exposed in shipping game builds.
- `blocked`: Requires backend or lifecycle adoption that is intentionally withheld from shipping game adapters (documented in `games/shared/applauncher/LIFECYCLE.md`).
- `inapplicable`: Handled natively by an external system component (such as Sparkle UI) or intentionally omitted in favor of an equivalent shipping flow.

## Summary

| Status | Count | Notes |
| --- | ---: | --- |
| `implemented` | 40 | Full live wiring across Q1 and applicable Q2/Q3/QL adapters |
| `fixture-only` | 4 | Preview-only Prototype Director (`gISn6`) plus kit modal/session fixtures not wired in shipping adapters (`B3Ucc`, `iTMV5`, `XSh4K`) |
| `blocked` | 13 | Opt-in Order E lifecycle / session / pause-resume / recovery / rollback / migration / removal / post-exec log flows (`LIFECYCLE.md`) |
| `inapplicable` | 4 | Sparkle-owned update install/result/error UI (`f2Pfk0`, `hrjIO`, `frogv`) and non-shipping `pFWKO` handoff state superseded by `exec` handover |
| **Total** | **61** | Every row from `SCREENS.md` accounted for |

## Complete 61-Screen Matrix

### Start and choose a source (11 screens)

| # | Screen | Pen ID | Owner | Status | Games | Evidence & Reason |
| ---: | --- | --- | --- | --- | --- | --- |
| 1 | Welcome | `UMZ5i` | Q1 | `implemented` | Q1, Q2, Q3, QL | `setupStep == .welcome` in all four adapters (`q1n-10-welcome`, `q2n-14-welcome`, `q3n-11-welcome`, `qln-20-welcome`, `shell-*-welcome`). Never flashes over an already-ready install. |
| 2 | Steam setup | `Gfnxm` | Q1 | `implemented` | Q1, Q2, Q3, QL | Source selection with Steam card active (`chooseSourceStageAndActions`, `q1n-1-first-launch-depot`, `q2n-1-first-launch-depot`, `q3n-1-first-launch-depot`, `qln-1-first-launch-depot`). |
| 3 | Checking this Mac | `T5H1wa` | Q1 | `implemented` | Q1, Q2, Q3, QL | `!model.loaded` startup stage renders spinner status (`Checking files`), logo, and disabled `.busy("Checking...")` action across all four adapters. |
| 4 | Ready to install | `hbIF5` | Q1 | `implemented` | Q1, Q2, Q3, QL | Shown when Steam depot is already detected (`model.depotFound`, verified path pill + `Import & Play`) or when Steam is running (`Steam is running` -> `Download via Steam`). |
| 5 | Steam not installed | `LZp5y` | Q1 | `implemented` | Q1, Q2, Q3, QL | `model.steamApp == .absent` renders `Get Steam` with `openGetSteam()` and inline download-guide fallback (`q1n-8-first-launch-steam-absent`, `q2n-9-steam-absent`, `q3n-10-first-launch-steam-absent`, `qln-8-first-launch-steam-absent`, `qln-9-steam-absent-prompt`). |
| 6 | Steam stopped | `esWg9` | Q1 | `implemented` | Q1, Q2, Q3, QL | `model.steamApp == .stopped` renders `Open Steam` / `Starting Steam...` (`triggerOpenSteam()`) across all four adapters (plus QL launch-time prompt `qln-5-steam-not-running-prompt` with `Continue Offline`). |
| 7 | Steam install detected | `EX3DZ` | Q1 | `implemented` | Q1, Q2, Q3, QL | `model.steamInstallFound` renders `<Game> found` with verified source path pill and `Import & Play` (`q1n-6-steam-library-and-config`, `q2n-7-existing-install-found`, `q3n-8-steam-library-found`, `qln-6-crossover-bottle-found`). |
| 8 | Choose folder | `Y4RCb` | Q1 | `implemented` | Q1, Q2, Q3, QL | `model.choice == .folder` with `folderState == "none"` renders folder picker pill (`chooseFolder()`) and disabled `Continue` across all four adapters (`shell-*-folder-choose`). |
| 9 | Folder verified | `rvn8p` | Q1 | `implemented` | Q1, Q2, Q3, QL | `folderState == "ok"` renders verified path pill and `Import & Play` / `Play` (`q1n-20-folder-verified`, `q3n-24-folder-verified`, `qln-21-folder-verified`, `shell-*-folder-verified`). |
| 10 | Missing game file | `cLMH6` | Q1 | `implemented` | Q1, Q2, Q3, QL | `folderState == "missing"` renders danger body copy, `Choose again...` pill, and disabled `Continue` (`q1n-7-folder-missing-pak`, `q2n-8-folder-missing-pak`, `q3n-9-folder-missing-pak`, `qln-7-folder-missing-pak`). |
| 11 | Shareware setup | `I6Uo4Z` | Q1 | `implemented` | Q1, Q2 (N/A Q3, QL) | Q1 `model.choice == .free` (nQuake shareware) and Q2 `model.choice == .free` (1998 Demo) render `Download & Play` / `Play`. Inapplicable for Q3 and QL (`supportsShareware = false`, no free shareware depot). |

### Install and validate (9 screens)

| # | Screen | Pen ID | Owner | Status | Games | Evidence & Reason |
| ---: | --- | --- | --- | --- | --- | --- |
| 12 | Steam console | `X1GoB` | Q1 | `implemented` | Q1, Q2, Q3, QL | `phase == .depotGuide` initial state (`Run the command`) with copyable `download_depot` command box, `Open Steam Console`, floating window level (`*WindowLevel`), and pending file checks. |
| 13 | Steam download | `nztjw` | Q1 | `implemented` | Q1, Q2, Q3, QL | `phase == .depotGuide` with active watcher (`Waiting for Steam`), per-file status rows (`Verified` / `Downloading` / `Waiting`), and stability polling (`q1n-2-depot-guide-watching`, `q2n-2-depot-guide-watching`, `q3n-2-depot-guide-watching`, `qln-2-depot-guide-watching`). |
| 14 | Files verified | `kFJR7` | Q1 | `implemented` | Q1, Q2, Q3, QL | `snap.allReady` in `depotGuideStageAndActions()` renders `Files verified` with all pack rows marked `.done` before auto-import triggers (and `Retry import` if import fails). |
| 15 | Copying game files | `qTYcg` | Q1 | `implemented` | Q1, Q2, Q3, QL | `busyStageAndActions()` renders `Importing` with determinate byte progress (or indeterminate fallback when total bytes are unknown) and step checklist (`q1n-3-depot-guide-copying`, `q2n-3-depot-guide-copying`, `q3n-3-depot-guide-cloning`, `qln-3-depot-guide-cloning`). |
| 16 | Import failed | `qt0Bj` | Q1 | `implemented` | Q1, Q2, Q3, QL | Failed depot/folder import populates `model.problem` in danger tone and exposes `Retry import` in `depotGuideStageAndActions()` or retryable source actions (`q2n-12-importing-and-problems`). |
| 17 | Installation log | `B3Ucc` | Q1 | `fixture-only` | Kit only | `LauncherModal.Body.log([String])` and `LauncherFixtureScreen.installLogModal` render in `render.zsh`, but shipping adapters pass `modal: nil` and do not stream a live installation log dialog (users inspect logs via Recovery -> `Collect logs...`). |
| 18 | Downloading nQuake | `u2Ald4` | Q1 | `implemented` | Q1, Q2 (N/A Q3, QL) | Q1 `busyState == "use-free"` renders `Downloading nQuake` with byte progress (`shell-q1-downloading-wrapped` covers the two-line heading, `q2n-10-free-demo-downloading` covers Q2's 1998 Demo download). Inapplicable for Q3 and QL (`supportsShareware = false`). |
| 19 | Download paused | `UyQme` | Lifecycle | `blocked` | None (primitives in `applauncher/transfer.zsh`) | Order E implemented resumable Range transfer primitives (`transfer.zsh` + `tests/transfer.py`), but no shipping game script adopts resumable byte-offset pause/resume yet (`LauncherProfile.swift` keeps `supportsPauseResume = false`; rationale in `LIFECYCLE.md`, and Steam transfers cannot be paused by the launcher). |
| 20 | Shareware error | `q8Cvh` | Q1 | `implemented` | Q1, Q2 (N/A Q3, QL) | Q1 `freeState == "failed"` / `model.problem` renders `freeMessage` in danger tone with retryable `Download & Play`; Q2 surfaces demo download failures identically. Inapplicable for Q3 and QL. |

### Play and manage a session (6 screens)

| # | Screen | Pen ID | Owner | Status | Games | Evidence & Reason |
| ---: | --- | --- | --- | --- | --- | --- |
| 21 | Ready | `KUrZD` | Q1 | `implemented` | Q1, Q2, Q3, QL | `readyStageAndActions()` renders status dot (`Ready to play`), source badge, wordmark, headline, FPS/config summary chips, `Play`, and conditional `Show Steam` (`q1n-4-ready-depot`, `q2n-4-ready-depot`, `q3n-4-ready-baseq3`, `qln-4-ready-steam-running`). |
| 22 | Shareware ready | `zwBTN` | Q1 | `implemented` | Q1, Q2 (N/A Q3, QL) | Q1 `readyOn == .free` renders `nQuake` badge, `Episode one and online QuakeWorld`, and `Use full game files` pill (`q1n-5-ready-free`); Q2 handles 1998 Demo ready state similarly. Inapplicable for Q3 and QL. |
| 23 | Personalized setup | `ycJgj` | Q1 | `implemented` | Q1, Q2, Q3, QL | Ready screen reflects actual saved FPS cap and config preset (`Imported config` / `Pro Defaults` / `Starter` / `Default config`) backed by `source` status (`q1n-9-launch-options-debug-and-config`, `q2n-11-launch-options-debug-and-imported-config`, `q3n-5-ready-with-mods`). |
| 24 | Starting | `pFWKO` | Q1 | `inapplicable` | All (exec handover) | Shipping adapters drain pending preference writes then immediately `exec` into `applauncher_play` in the same PID (`LIFECYCLE.md`) to preserve macOS Game Mode. If a pref save is still in flight, `becomeTheGame()` sets `playing = choice` and briefly shows the generic busy `Importing` view until `execHandover()` runs; there is no distinct `Starting` screen. |
| 25 | Playing | `iTMV5` | Lifecycle | `fixture-only` | Kit fixture + opt-in `LauncherSession` | `LauncherStageState.session` and `LauncherFixtureScreen.playing` render the session timer, `Focus game`, and `End session` in kit previews, and Order E provides opt-in `applauncher_session.h` + `LauncherSession.swift`. All four shipping profiles keep `supportsSessionSupervision = false` (`LauncherProfile.swift`) pending per-game macOS Game Mode and activation validation (`LIFECYCLE.md`). |
| 26 | Update held | `mY67O` | Updates | `blocked` | Opt-in `LauncherSession.offerUpdate` | `LauncherSession.offerUpdate(_:)` defers update presentation while a supervised child is running, but shipping adapters do not run supervised sessions yet (`LauncherProfile.swift`: `supportsSessionSupervision = false`). |

### Settings and config (14 screens)

| # | Screen | Pen ID | Owner | Status | Games | Evidence & Reason |
| ---: | --- | --- | --- | --- | --- | --- |
| 27 | Graphics | `CGmjW` | Q1 | `implemented` | Q1, Q2, Q3, QL | Graphics settings tab (`fps-cap`, `perf-hud` labeled `Performance HUD`, `skip-launcher` with Option-key hint) wired in all four adapters (`q1n-9-launch-options-debug-and-config`, `q2n-11-launch-options-debug-and-imported-config`, `q3n-12-settings-graphics`, `qln-10-settings-graphics`). |
| 28 | FPS cap choices | `k52ZNU` | Q1 | `implemented` | Q1, Q2, Q3, QL | Custom FPS cap overlay with keyboard navigation (`shell-q1-fps-menu`). Options include Q1 (`154`, `231`, `308`, `Uncapped`), Q2 (`125`, `240`, `Uncapped`), Q3 (`125 (classic)`, `Uncapped`), QL (`Config`, `125`, `250`). |
| 29 | HUD and skip launcher | `KXzhD` | Q1 | `implemented` | Q1, Q2, Q3, QL | `Performance HUD` (`setMetalHUD`) and `Skip launcher on startup` (`setSkipLauncher`) toggles persist via `prefs.conf` and are verified in `app/test-handover.zsh` across all four games. |
| 30 | Saved launch settings | `V39OU` | Q1 | `implemented` | Q1, Q2, Q3, QL | `showSavedNotice("Settings saved")` displays transient `LauncherNoticePill` clear of the drawer header after Graphics/Recovery preference changes (`shell-*-settings-saved-notice`). |
| 31 | Config | `v5zJIC` | Q1 | `implemented` | Q1, Q2, Q3, QL | Config settings tab (`Open Folder`, `Import...`, detected config import, and game-specific presets: Q1/Q3 `Pro Defaults`, Q2 `Starter`/`Default`, QL config backups) (`q1n-11-settings-config`, `q2n-15-settings-config`, `q3n-13-settings-config`, `qln-11-settings-config`). |
| 32 | Importing config | `U4qVTz` | Q1 | `implemented` | Q1, Q2, Q3, QL | While `model.importingConfig` is true, import rows transition to `.busy` (`Importing...`) with uniform per-tab button width and other config actions disabled. |
| 33 | Imported config | `WndTy` | Q1 | `implemented` | Q1, Q2, Q3, QL | Successful import sets `importedConfigFrom`, updates the active config row title and Ready chip to `Imported config`, and hides the duplicate detected-config row (`q2n-11-launch-options-debug-and-imported-config`). |
| 34 | Pro Defaults applied | `W4eHp` | Q1 | `implemented` | Q1, Q2, Q3 (N/A QL) | Q1 and Q3 transition the `Pro Defaults` row action to `.applied` (`Applied`) and show `Pro Defaults` on the Ready chip; Q2 renders its equivalent preset confirmation (`q2n-13-config-applied`). QL uses config import/backups rather than Pro Defaults. |
| 35 | Config error | `CSQJs` | Q1 | `implemented` | Q1, Q2, Q3, QL | Config import/preset errors surface inline via `error: model.configProblem` on the Config tab in all four adapters (`q2n-12-importing-and-problems`); the modal variant (`configErrorModal`) is also present in `LauncherFixtures.swift`. |
| 36 | Game files | `SQSXd` | Q1 | `implemented` | Q1, Q2, Q3, QL | Game settings tab shows active source title, `<Game> data` (`Open Folder`), `Game source` (`Change...`), packaged engine version, plus Q2 extras/depot cleanup and Q3 Game/Mod & mod catalog controls (`q1n-12-settings-game`, `q2n-16-settings-game`, `q3n-14-settings-game`, `qln-12-settings-game`). |
| 37 | Updates | `B9mfR` | Updates | `implemented` | Q1, Q2, Q3, QL | Updates settings tab shows installed bundle version (`CFBundleShortVersionString`), `Check now` / `Checking...` / `Unavailable` wired to Sparkle (`checkNow()`), and `Patch notes` row when an update is pending (`q1n-13-settings-updates`, `q2n-17-settings-updates`, `q3n-17-settings-updates`, `qln-13-settings-updates`). `Automatic checks` is omitted because bundles disable Sparkle's own automatic schedule in `Info.plist` (using `applauncher` daily checks instead), and `Previous version` rollback is omitted (`LauncherProfile.swift`: `supportsRollback = false`, rationale in `LIFECYCLE.md`). |
| 38 | Recovery | `B4WTX5` | Q1 | `implemented` | Q1, Q2, Q3, QL | Recovery settings tab exposes `Diagnostics` (`Debug logging` toggle + `Diagnostic logs` -> `Collect logs...`) across all four adapters (`q1n-14-settings-recovery`, `q2n-18-settings-recovery`, `q3n-18-settings-recovery`, `qln-14-settings-recovery`). Destructive `Maintenance` actions remain omitted until opted in (`LIFECYCLE.md`). |
| 39 | Updates during play | `aaVMY` | Updates | `blocked` | None | Requires supervised session state (`LauncherProfile.swift`: `supportsSessionSupervision = false`); currently `exec` replaces the launcher process while playing (`LIFECYCLE.md`). |
| 40 | Recovery during play | `m9qCa1` | Lifecycle | `blocked` | None | Requires supervised session state (`LauncherProfile.swift`: `supportsSessionSupervision = false`); launcher is not resident while the game runs (`LIFECYCLE.md`). |

### Social and notices (3 screens)

| # | Screen | Pen ID | Owner | Status | Games | Evidence & Reason |
| ---: | --- | --- | --- | --- | --- | --- |
| 41 | Social | `y9PTKA` | Kit + Q1 | `implemented` | Q1, Q2, Q3, QL | `LauncherCommunityDrawer` renders each `LauncherProfile`'s Discord links (game community + `quake.onmac.io support`) and 3 websites with uniform `Join`/`Open` pills (`q1n-15-social`, `q2n-19-social`, `q3n-19-social`, `qln-15-social`). Verified against `games.json` with 0 URL/title mismatches. |
| 42 | Legal info | `bP5ZQ` | Kit + Q1 | `implemented` | Q1, Q2, Q3, QL | `LauncherLegalDrawer` renders each game's independent-project trademark disclaimer (`LauncherProfile.legalDisclaimerBody`) and bundled `Licenses/` entries loaded by `LauncherLicenseLoader` (`q1n-16-legal`, `q2n-20-legal`, `q3n-20-legal`, `qln-16-legal`). |
| 43 | License reader | `u900GE` | Kit + Q1 | `implemented` | Q1, Q2, Q3, QL | Nested scrollable license reader with `Back` and `Close`, Escape-to-back focus return (`closeLicense()`), and `legalReturnScrollID` scroll preservation (`q1n-17-license-reader`, `q2n-21-license-reader`, `q3n-21-license-reader`, `qln-17-license-reader`). |

### Update and read release notes (7 screens)

| # | Screen | Pen ID | Owner | Status | Games | Evidence & Reason |
| ---: | --- | --- | --- | --- | --- | --- |
| 44 | Update available | `f2lw1P` | Updates | `implemented` | Q1, Q2, Q3, QL | `updateOfferStageAndActions()` renders version badge, restart copy, compact `Patch notes` pill at y=336, `Update now` (Sparkle `checkNow()`), and `Later` (`dismissOffer()`), honoring `QOM_UPDATE_AVAILABLE` and `APPLAUNCHER_WINDOW_IF` (`q1n-18-update-available`, `q2n-22-update-available`, `q3n-22-update-available`, `qln-18-update-available`). |
| 45 | Patch notes | `lwZin` | Updates | `implemented` | Q1, Q2, Q3, QL | `LauncherReleasesDrawer` + `LauncherReleaseClient` fetch public GitHub Releases filtered by each game's case-sensitive `releasePrefix`, render Markdown headings/bullets, link `View on GitHub`, handle loading/empty/missing/offline/rate-limit/cache-fallback states, and are unit-tested by `test-releases.zsh` (`q1n-19-patch-notes`, `q2n-23-patch-notes`, `q3n-23-patch-notes`, `qln-19-patch-notes`). Fixture notes ship in previews only. |
| 46 | Updating | `f2Pfk0` | Updates | `inapplicable` | All (Sparkle UI) | Per `README.md` Section 7 and `SCREENS.md`, Sparkle (`SPUStandardUpdaterController`) owns download, signature verification, and install progress UI when `Update now` invokes `checkNow()`. |
| 47 | Up to date | `hrjIO` | Updates | `inapplicable` | All (Sparkle UI) | Sparkle owns the manual-check "You're up to date!" result dialog; background `windowOpened()` silent probes clear stale offers automatically on `updaterDidNotFindUpdate`. |
| 48 | Update error | `frogv` | Updates | `inapplicable` | All (Sparkle UI) | Sparkle owns update check/install error presentation during `checkNow()`; Patch notes fetch errors are independently handled in-drawer with retry and cached fallback while keeping `Update now` and `Later` usable. |
| 49 | Roll back to 0.9.9? | `ixQwL` | Updates | `blocked` | None | No verified signed prior-version archive or rollback feed exists (`LauncherProfile.swift`: `supportsRollback = false`; rationale in `LIFECYCLE.md`). |
| 50 | Rolled back | `nD8YC` | Updates | `blocked` | None | Blocked on signed rollback support (`LauncherProfile.swift`: `supportsRollback = false`; rationale in `LIFECYCLE.md`). |

### Recovery and diagnostics (10 screens)

| # | Screen | Pen ID | Owner | Status | Games | Evidence & Reason |
| ---: | --- | --- | --- | --- | --- | --- |
| 51 | Launch interrupted | `zapSU` | Q1 | `blocked` | Partial (`model.problem` on exec failure only) | Exec-time launch failures return to the Ready stage with `model.problem` in danger tone, but post-exec non-zero game exits cannot be observed without opt-in supervised sessions (`LauncherProfile.swift`: `supportsSessionSupervision = false`; `LIFECYCLE.md`). |
| 52 | Launch log | `uqcuO` | Q1 | `blocked` | None | No in-window launch log viewer is wired (`modal: nil`); requires supervised post-exit capture or log-reader wiring. Redacted logs remain accessible via Recovery -> `Collect logs...`. |
| 53 | Repair installation? | `XSh4K` | Lifecycle | `fixture-only` | Kit fixture + `applauncher/recover.zsh` | `LauncherFixtureScreen.repairConfirmModal` renders the confirmation modal and `recover.zsh repair` is tested against loose engines, but shipping adapters omit Repair (`LauncherProfile.swift`: `supportsRepair = false`) because shipping engines live inside signed `.app` bundles (`LIFECYCLE.md`). |
| 54 | Repairing | `R3yFH` | Lifecycle | `blocked` | None | Blocked on signed whole-app replacement and adapter opt-in (`LauncherProfile.swift`: `supportsRepair = false`; `LIFECYCLE.md`). |
| 55 | Migrating | `zdT1B` | Lifecycle | `blocked` | None (QL has headless `migrate_glmt_cfg`) | No generic cross-game migration UI or plan exists (`LIFECYCLE.md`). Quake Live performs automatic headless legacy `glmt` config migration on import/launch. |
| 56 | Start fresh? | `QHy25` | Lifecycle | `blocked` | Primitive in `applauncher/recover.zsh` | `recover.zsh reset` resets `prefs.conf` with backup in disposable tests (`test-recovery.zsh`), but shipping adapters omit the destructive UI flow (`LauncherProfile.swift`: `supportsReset = false`) until per-game confirmation and serialization opt-in (`LIFECYCLE.md`). |
| 57 | Remove installation? | `TwmcZ` | Lifecycle | `blocked` | None (Q2 has depot-only cleanup) | No whole-install ownership manifest exists (`LauncherProfile.swift`: `supportsRemove = false`; `LIFECYCLE.md`). Q2 provides a narrow `remove-depot-download` action for Steam depot cleanup only. |
| 58 | Removing | `FWsWc` | Lifecycle | `blocked` | None (Q2 has `Removing download` for depot) | Blocked on whole-install removal ownership manifest (`LauncherProfile.swift`: `supportsRemove = false`; `LIFECYCLE.md`). Q2 renders `Removing download` solely for its optional Steam depot cleanup. |
| 59 | Collecting logs | `AZKFv` | Q1 | `implemented` | Q1, Q2, Q3, QL | Clicking `Collect logs...` in Recovery transitions the row button to `.busy` (`Collecting...`) across all four adapters while the backend builds the redacted diagnostic archive. |
| 60 | Logs collected | `KrLzz` | Q1 | `implemented` | Q1, Q2, Q3, QL | `showCollectLogsAlert(zip:problem:)` presents the native `"Logs collected"` confirmation dialog with `"Close"` and `"Show in Finder"` (or warning alert on error) across all four adapters, verified by `collect-logs` redaction tests in all four bundle suites. |

### Development only (1 screen)

| # | Screen | Pen ID | Owner | Status | Games | Evidence & Reason |
| ---: | --- | --- | --- | --- | --- | --- |
| 61 | Prototype Director | `gISn6` | Kit | `fixture-only` | Kit preview only (`-D LAUNCHER_PREVIEW`) | Gated strictly behind `#if LAUNCHER_PREVIEW` in `LauncherShell.swift` and `tools/LauncherFixtures.swift`; excluded from `launcher-sources.list` and all four shipping `app/build.zsh` builds (`shell-*-director`). |

## Remaining Backend & Lifecycle Gaps

Tracked in detail in `games/shared/applauncher/LIFECYCLE.md` and intentionally omitted from shipping game controls until each adapter opts in and proves macOS Game Mode, window activation, and signing behavior:

1. **Supervised game sessions** (`iTMV5`, `mY67O`, `aaVMY`, `m9qCa1`, `zapSU`, `uqcuO`): Opt-in C/Swift contract (`applauncher_session.h`, `LauncherSession.swift`) exists and passes unit tests, but all four shipping games still use `exec` handover (`applauncher_play`) to preserve macOS Game Mode and existing bundle behavior.
2. **Resumable byte-range downloads** (`UyQme`): Opt-in `applauncher/transfer.zsh` exists and passes `tests/transfer.py`, but nQuake (Q1) and 1998 Demo (Q2) scripts do not yet adopt pause/resume byte offsets, and Steam depot transfers are owned by Steam.
3. **Maintenance operations** (`XSh4K`, `R3yFH`, `zdT1B`, `QHy25`, `TwmcZ`, `FWsWc`): `applauncher/recover.zsh` covers loose-engine repair and `prefs.conf` reset with backup in disposable tests, but shipping engines reside inside signed `.app` bundles (requiring signed whole-app replacement before advertising Repair) and there is no cross-game removal manifest or generic migration flow.
4. **Signed rollback** (`ixQwL`, `nD8YC`): No signed prior-version history or rollback mechanism exists in Sparkle feeds.
5. **In-window log viewer modal** (`B3Ucc`, `uqcuO`): `LauncherModal.Body.log` is implemented in `LauncherShell.swift`, but shipping adapters currently rely on `Diagnostic logs` -> `Collect logs...` rather than streaming live logs into an in-window modal.

## Cross-Game Integration Audit Checklist (Section 8)

### Verified locally on Linux

- **Artwork exact pairs & SHA-256 parity**: All four shipping games (`games/{quake,quake2,quake3,quake-live}/app/Resources/Art/`) contain only their exact `<key>-background.jpg` and `<key>-logo.png` pair with 8/8 SHA-256 digests matching `games.json` / `SHA256SUMS`, and single-asset rebuild invalidation is exercised in all four `test-*-bundle.zsh` suites.
- **Profile & social link parity**: All five `LauncherProfile` definitions (`q1`, `q2`, `q3`, `ql`, `q4`) match `games.json` palettes, artwork rects, logo boxes, tag prefixes, game IDs, Discord invites, and website URLs (0 mismatches), with per-game trademark disclaimers (`Quake`, `Quake II`, `Quake III Arena`, `Quake Live`, `Quake 4`).
- **Zero `docs/designs/` runtime/build dependency**: Enforced across all four `app/build.zsh` and packaging scripts by `test-*-source.zsh`.
- **Zero redundant user-facing `"Metal"` wording**: Verified across `games/shared/kit/Sources/*.swift` and all four `games/*/app/**/*.swift` files (only internal IDs, env vars, and log filenames retain `metal`).
- **Prototype exclusion**: `LauncherFixtures.swift` and `#if LAUNCHER_PREVIEW` Prototype Director are excluded from `launcher-sources.list` and all shipping game builds.
- **Website deploy gate**: `LIVE_SITES = ['hub']` in `.github/workflows/deploy.yml` remains untouched.
- **Linux source, bundle, token, and lifecycle suites**: `tokens.py check`, `applauncher/{test-session.zsh,test-recovery.zsh,tests/transfer.py}`, and all four games' `test-*-source.zsh` + `test-*-bundle.zsh` pass locally (1,426 checks, 0 failures).

### Verified on GitHub `macos-26` CI

- **Swift compilation & renders**: `Launcher Kit` (`render.zsh`, `test-cancel.zsh`, `test-releases.zsh` under Swift 6 `-warnings-as-errors`), Q1 (`Q1N_SWIFT6=1`), Q2 (`Q2N_SWIFT6=1` default), Q3 (`Q3N_SWIFT6=1` enabled in `.github/workflows/q3-native.yml`), and QL (`games/quake-live/app/build.zsh`, default Swift mode with zero-warning gate) compile and render cleanly alongside all handover, update, signing, and bundle audits on `macos-26` CI (PR gate for Order F).
