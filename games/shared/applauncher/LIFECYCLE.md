# Launcher lifecycle audit and release gaps

## Current ownership

All four native onboarding models can set `playing` during import or while
`becomeTheGame()` drains preference writes. In `execHandover()` they stop
watching, apply game-specific launch variables and call
`applauncher_play(CommandLine.unsafeArgv)`. Only a failed exec returns to
that window. The header sets APPLAUNCHER_PLAY and execs APPLAUNCHER_EXECUTABLE.

In `applauncher.c`, the gate, Option, window override and one-shot update
marker can select the window on first entry. The play round trip skips that
selection and daily helper, processes launcher.conf (including need, home,
arguments, logging and before hooks), then execs the game in the same PID.
Fast launch can bypass the window entirely. Neither path leaves a parent
window to own the game, activate it, wait for exit or hold a Sparkle offer.
Keep these paths intact for existing bundles and Game Mode.

## Backend inventory before adoption

| Script | Game and data | Transfer and recovery limits |
| --- | --- | --- |
| q1-metal.zsh | ezquake, Steam/depot 2310/2311, folder or nQuake Free | nQuake retries missing or invalid files. This is file reuse, without a paused byte offset. Player prefs and imported configs are distinct. |
| q2-metal.zsh | q2pro, Steam/depot 2320/2321, folder, extras or 1998 demo | Staged curl demo and byte reporting. remove-depot-download has its own copied-data checks and Trash flow. It cannot remove a whole install. |
| q3-native.zsh | quake3e, Steam/depot 2200/2201, folder, Team Arena | Catalog mod downloads use staged curl. Keep mod and config synchronization separate. |
| ql-native.zsh | ioquakelive, Steam/depot 282440/282441 or local data | Preserve Steam/offline and Workshop flows. Legacy glmt config migration with backups is specific to QL. |

Existing source checks, import/use, preference writes, config import/presets,
debug logging, log collection and Sparkle checks stay with the adapters.
Backend.stop cancels an import process group. Stopping a watcher cannot
pause a Steam transfer. The older PlatformGame backend is a different contract.

## Release matrix

| Action | Shared operation | Shipping window |
| --- | --- | --- |
| Launch, import cancellation, diagnostics, manual update checks | Existing per-game operations | Existing controls |
| Playing, Focus Game, End session, held update | Supervised child, verified PID and deferred presentation | QA only |
| Pause and resume | Range transfer with pinned SHA-256 | QA only, omit for Steam and imports |
| Repair, Start fresh | Pinned loose-engine repair and launcher preference reset with backup | QA only |
| Rollback, general migration, removal | No common signed version history, migration plan or ownership manifest | Omit, retain existing previews and specialized backend flows |

Do not enable preview actions merely because a shared operation exists.
Each adapter must opt in, serialize against imports and preference writes,
confirm destructive actions, surface failures, and prove its real game,
update and data ownership on macOS before exposing controls.

## Opt-in session contract

Compile kit/Lifecycle/LauncherSession.swift with applauncher_session.h in the
bridging header. Retain one main-actor owner for the window's lifetime.
After import and prefs succeed, pass the trusted absolute game executable to
launch(game:) from the launcher window with its launch environment prepared.
Keep the window alive and poll on the main actor until poll() returns a
status (exit code, 128 + signal or -1 for lost ownership). This owner must
be the only reaper. Block launch, mutation and window termination while busy,
including startup and shutdown. Only playing verifies the child's executable.
Focus can fail before AppKit registers the process. End requests SIGTERM
only for the verified child. Neither action discovers processes by name.
Route update presentation through offerUpdate with a weak capture. The
latest offer replaces earlier ones until exit. Adapters still own Sparkle
installation policy. Verify activation, Game Mode and bundle signing before
switching any shipping game from exec. Run `zsh test-session.zsh` here.

## Pinned downloads

Use a private launcher-owned scratch directory as cwd, with one writer per
digest. Run `zsh -f transfer.zsh fetch SHA256 URL` for trusted HTTPS assets
with a known lowercase SHA-256 and Range support (loopback HTTP only with APPLAUNCHER_ALLOW_LOOPBACK_HTTP=1 for tests).
The process becomes curl. Pause by terminating that task and waiting for it.
Resume with the same command. A server ignoring Range fails the resume.
On successful transfer run `verify SHA256` through the same script. Only the
verified file named by digest can be consumed. A pause at EOF can also be
verified directly. On cancellation, changed content or unsupported resume,
wait for the task to stop then run `discard SHA256` to drop the partial.
No existing game script adopts this automatically. Run `python3 tests/transfer.py`.

## Recovery boundary

Use `zsh -f recover.zsh ROOT reset` for prefs.conf or
`zsh -f recover.zsh ROOT repair ABSOLUTE_PAYLOAD SHA256` for a loose engine.
ROOT must be a canonical, private, adapter-owned directory provisioned with
a .launcher-managed marker. Never derive it from a selected source or mark
an existing user directory. The caller must guarantee exclusive access and
supply an independently trusted release hash. These operations cannot
patch signed app bundles or reset arbitrary game configs. Shipping engines
need signed whole-app replacement before advertising Repair.

Wait for @ready and confirmation before writing a line containing commit.
EOF or any other answer cancels with 130. Invalid requests, verification
and I/O failures exit nonzero. After commit, wait for exit without sending
signals. The rename is the commit point. Preserve any .recovery.* directory
left after interruption. Successful replacement reports the prior file as
@backup when present. Reset moves only prefs.conf to that backup. Surface
the backup path and require a successful exit before reporting completion.
Run `zsh test-recovery.zsh` for disposable-directory checks.

## Game profiles

A bundle with more than one game executable can list profiles in
launcher.conf. Each `profile NAME` line maps to the fixed file
`Contents/Resources/launcher-NAME.conf`. NAME is 1 to 32 lowercase letters,
digits or hyphens. It is never expanded, and a repeated name is an error.
The first listed profile is the default.

With profiles, launcher.conf may hold only `profile`, `window`, `gate`,
`window-if`, `daily`, `env` and `log`. Its `env` lines reach the window and
every profile, so keep game-specific values out of it. Its `log` applies to
the window only. The profile file holds the game: `run`, `env`, `home`,
`log`, `need`, `before` and all argument directives. It cannot hold
`profile`, `window`, `gate`, `window-if` or `daily`. Only the chosen file is
read, and only when the game is about to start.

The window selects a profile with
`applauncher_play_profile(CommandLine.unsafeArgv, "NAME")`. Plain
`applauncher_play` starts the default. The header passes the name in
APPLAUNCHER_PROFILE, which counts only together with APPLAUNCHER_PLAY and is
removed before anything else starts. The launcher exits with an error when
the name is not listed. A normal launch, or an app without profiles, ignores
the variable. The supervised session always starts the default profile.
Run `zsh test-profiles.zsh`.

## `launcher.conf` directives

`applauncher.c` reads `Contents/Resources/launcher.conf` (one directive per line, `${VAR}` expansion supported; `APPLAUNCHER_FOLDER` resolves to `Contents/MacOS`):

| Directive | Purpose |
|---|---|
| `profile <name>` | Allow the profile in `launcher-<name>.conf`, first one is the default |
| `run <bin>` | Game executable under `Contents/MacOS` to `exec` |
| `window <bin>` | First-run / settings SwiftUI launcher binary (`FirstStart`) |
| `window-if <path>` | Open `window` if `<path>` exists (used for pending Sparkle update marker) |
| `env <KEY>=<VAL>` | Set environment variable for launcher and game |
| `home <dir>` | Set working/home directory before launching |
| `log <path>` | Redirect stdout/stderr to `<path>` |
| `need <path>\|<msg>` | Require `<path>` before launching game; open `window` if absent |
| `before <cmd>\|<args...>` | Run helper script synchronously before `exec` |
| `daily <stamp>\|<cmd>` | Run once-per-day background task (e.g., `FirstStart --check-updates`) |
| `arg <val>` | Append unconditional argument to game command line |
| `arg-unless <ENV> <val>` | Append argument only when `<ENV>` is unset or empty |
| `arg-folder-with <rel>\|<dirs...>` | Pick the first directory containing `<rel>` as argument value |
| `args-env <ENV>` | Split `<ENV>` words and append as arguments |
| `arg-alone <val>` | Append argument only when no user CLI arguments were passed |
