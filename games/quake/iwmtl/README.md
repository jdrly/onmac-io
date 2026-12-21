# Ironwail client boot

I use a Linux recording renderer to exercise [Ironwail v0.8.2](https://github.com/andrei-drexler/ironwail/tree/1eabd0df21130e55d94496c7af177e2dcbed75df) without a GPU or game data. I keep ezQuake as the only engine in QuakeNative.app.

From `games/quake` I run the following with Git, curl, shasum, Python 3, zsh, a C compiler, CMake, Ninja, ldd and nm. I use ccache for the engine and SDL objects when it is installed.

```zsh
zsh scripts/iw-metal.zsh fetch
zsh scripts/iw-metal.zsh source
zsh scripts/iw-metal.zsh build
zsh scripts/iw-metal.zsh audit
zsh scripts/iw-metal.zsh test
zsh scripts/iw-metal.zsh boot
```

I use `fetch` and `source` on macOS too. I cache the tagged mirror and SDL 2.32.10 archive under `~/.cache/q1-metal` (`IW_CACHE`). I extract only source inputs into `work/iw-metal` (`IW_WORK`), apply the [upstream allocator fix](https://github.com/andrei-drexler/ironwail/commit/3fa96fe3a2119b17c7be4f7b747ea3e7c3c455aa) before the renderer patch, and reject local drift. I use a fresh `IW_WORK` directory to reproduce a clean checkout without overwriting edits.

I retain the host, filesystem, model loaders, screen and UI batching code. The recorder counts frames and batches and checks resource lifetimes and bindings. It produces no pixels. I audit both executables and their objects, check the pinned SDL build has OpenGL and Vulkan disabled, and test the symbol check with forbidden references.

I generate a temporary PAK with a sprite and a triangle. Only `ironwail-test` compiles a separate copy of the filesystem code that accepts this modified shareware fixture. I first require the production `ironwail` executable to reject the same PAK. I then run the test client with SDL dummy video and audio through initialization, one host frame and shutdown.

In CI I require every probe listed for the platform in [`q1-ci-probes.txt`](../scripts/q1-ci-probes.txt). Each row holds the milestone, the platform, `always` or `full` (skipped on launcher-only diffs) and the probe name. When a milestone lands a new check, I add its row and end its workflow step with `bash scripts/q1-ci.sh pass <probe> "$SECONDS"`. The job fails when a listed probe has not reported.
