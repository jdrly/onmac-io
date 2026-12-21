# Ironwail client boot

I use a recording renderer to exercise [Ironwail v0.8.2](https://github.com/andrei-drexler/ironwail/tree/1eabd0df21130e55d94496c7af177e2dcbed75df) without a GPU or game data. I keep ezQuake as the only engine in QuakeNative.app.

From `games/quake` I run the following with Git, curl, shasum, Python 3, zsh, a C compiler, CMake, Ninja and nm, plus ldd on Linux or the Xcode command line tools on an Apple Silicon Mac. I use ccache for the engine and SDL objects when it is installed.

```zsh
zsh scripts/iw-metal.zsh fetch
zsh scripts/iw-metal.zsh source
zsh scripts/iw-metal.zsh build
zsh scripts/iw-metal.zsh audit
zsh scripts/iw-metal.zsh test
zsh scripts/iw-metal.zsh boot
zsh scripts/iw-metal.zsh profile
```

On macOS I build for arm64 with a 15.0 deployment target, link SDL statically and still use the recorder, so nothing renders yet. I cache the tagged mirror and SDL 2.32.10 archive under `~/.cache/q1-metal` (`IW_CACHE`). I extract only source inputs into `work/iw-metal` (`IW_WORK`), apply the [upstream allocator fix](https://github.com/andrei-drexler/ironwail/commit/3fa96fe3a2119b17c7be4f7b747ea3e7c3c455aa) before the renderer and profile patches, and reject local drift. I use a fresh `IW_WORK` directory to reproduce a clean checkout without overwriting edits.

I retain the host, filesystem, model loaders, screen and UI batching code. The recorder counts frames and batches and checks resource lifetimes and bindings. It produces no pixels. I audit both executables and their objects, require a plain `main` entry and system-only libraries on macOS, check the pinned SDL build has OpenGL and Vulkan disabled, and test the symbol check with forbidden references.

I generate a temporary PAK with a sprite and a triangle. Only the test clients compile a separate copy of the filesystem code that accepts this modified shareware fixture. I first require the production `ironwail` executable to reject the same PAK. I then run the test client with SDL dummy video and audio through initialization, one host frame and shutdown.

## Managed profiles

```text
ironwail -basedir <game data> [-basedir <mods>] -profile <writable directory> [-game <name>]
```

`-profile` turns on managed mode before the engine looks up any user directory. I resolve every root to an absolute path and mount game data, then mods, then the profile. Configs, saves, screenshots, demos, history and logs go to the profile, under the active game's directory where the engine has one, and stay there after each `game` switch. I do not consult `HOME` or `getpwuid`, search for store installs, load the Steam API, move Nightdive files or fall back to a store's localization.

I refuse to start when a root is missing, the profile is not writable, the profile and a content root contain each other, or a game exists only in the profile. I refuse any write that leaves the profile. I give classic, remaster and QuakeWorld their own profile directories. Ironwail cannot tell flavors apart, so whoever launches it must pass the right one.

I test this with `profile`: two game switches per flavor against conflicting user, store and working directory settings, a move to another path with spaces, and the refused starts. `profile-test` links the shipping entry point to the same fixture filesystem code as `ironwail-test`.

## CI

In CI I require every probe listed for the platform in [`q1-ci-probes.txt`](../scripts/q1-ci-probes.txt). Each row holds the milestone, the platform, `always` or `full` (skipped on launcher-only diffs) and the probe name. When a milestone lands a new check, I add its row and end its workflow step with `bash scripts/q1-ci.sh pass <probe> "$SECONDS"`. The job fails when a listed probe has not reported.
