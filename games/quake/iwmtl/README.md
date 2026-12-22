# Ironwail client boot

I run [Ironwail v0.8.2](https://github.com/andrei-drexler/ironwail/tree/1eabd0df21130e55d94496c7af177e2dcbed75df) on a Metal 3 device layer on macOS and on a recording renderer on Linux, without game data. I keep ezQuake as the only engine in QuakeNative.app.

From `games/quake` I run the following with Git, curl, shasum, OpenSSL, Python 3, zsh, C and C++ compilers, CMake 3.28, Ninja and nm, plus ldd, readelf and the libcurl headers on Linux or the Xcode command line tools on an Apple Silicon Mac. I use ccache for the engine and SDL objects when it is installed.

```zsh
zsh scripts/iw-metal.zsh fetch
zsh scripts/iw-metal.zsh source
zsh scripts/iw-metal.zsh build
zsh scripts/iw-metal.zsh audit
zsh scripts/iw-metal.zsh licenses
zsh scripts/iw-metal.zsh shaders
zsh scripts/iw-metal.zsh test
zsh scripts/iw-metal.zsh boot
zsh scripts/iw-metal.zsh video
zsh scripts/iw-metal.zsh resources
zsh scripts/iw-metal.zsh world
zsh scripts/iw-metal.zsh cull
zsh scripts/iw-metal.zsh lights
zsh scripts/iw-metal.zsh sky
zsh scripts/iw-metal.zsh models
zsh scripts/iw-metal.zsh skeletons
zsh scripts/iw-metal.zsh profile
zsh scripts/iw-metal.zsh audio
zsh scripts/iw-metal.zsh addons
```

On macOS I build for arm64 with a 15.0 deployment target, link SDL statically and draw the [world](#world) with its [sky, fog and liquids](#sky-fog-and-liquids) and [MDL, MD3 and MD5 models](#models) under the engine's 2D quads. I do not apply the 2D clip rectangle or the screen blend yet. I cache the tagged mirror and the pinned SDL and codec archives under `~/.cache/q1-metal` (`IW_CACHE`). I extract only source inputs into `work/iw-metal` (`IW_WORK`), apply the [upstream allocator fix](https://github.com/andrei-drexler/ironwail/commit/3fa96fe3a2119b17c7be4f7b747ea3e7c3c455aa) before the renderer, profile, audio, add-on, video, texture, world, visibility, lighting, sky, model, skeleton and MD5 skin patches, and reject local drift. I use a fresh `IW_WORK` directory to reproduce a clean checkout without overwriting edits.

I retain the host, filesystem, model loaders, video modes, screen and UI batching code. The recorder counts frames and batches and checks resource lifetimes and bindings. It produces no pixels. I audit both executables and their objects, require a plain `main` entry and system-only libraries on macOS, check the pinned SDL build has OpenGL and Vulkan disabled, reject codec headers or libraries from the host, and test the symbol check with forbidden references.

I generate a temporary PAK with a sprite and a triangle. Only the test clients compile a separate copy of the filesystem code that accepts this modified shareware fixture. I first require the production `ironwail` executable to reject the same PAK. I then run the test client with SDL dummy video and audio through initialization, one host frame and shutdown.

## Frames and video modes

[`frame.c`](frame.c) owns every frame and resource on both platforms. [`mtl_device.m`](mtl_device.m) runs it on Metal and [`mtl_null.c`](mtl_null.c) on Linux, where a submission finishes only when the engine waits for it.

- Up to three frames are in flight. I wait only for the submission that last used the slot I am about to reuse.
- I free a released resource once the last frame that used it has finished. A resize or `vid_restart` replaces the color and depth targets this way and never waits for the GPU to go idle. The window, Metal view, device and pipelines survive a restart.
- I draw into one `RGB10A2Unorm` target and one `Depth32Float_Stencil8` target with reversed depth, at the window's size in pixels, and scale the result to the drawable. If no drawable is available, I still submit the frame and count it as missed.
- Printing to the console while a frame is open makes the engine ask for another one. I refuse that nested frame. If an error leaves a frame early, I submit it without presenting.

I compile [`shaders/`](shaders) into `iwmtl.metallib` during the build and never at run time. The engine loads it from its resource directory, which is the executable's own directory outside an app bundle. [`shaders.h`](shaders.h) lists every entry point and the layouts C shares with Metal.

I test this with `video`: missing drawables, skipped presentation, a drawable scale change, nested and abandoned frames, a resize, 20 `vid_restart` cycles and fullscreen toggles through the host loop, with a stable resource count. On macOS I run it without a window and in a real one, with Metal API validation on, and read back color and depth. I leave shader validation off because the GPU on the CI runners renders blank with it. `shaders` compares the entry points with the sources and the pipelines, and on macOS also checks the built library's reflection.

## Textures and buffers

The patched `gl_texmgr.c` converts and names the engine's images as before and hands the texels to [`frame.c`](frame.c). [`layout.h`](layout.h) holds the vertex layout that C and the shaders share.

- I store every image as `RGBA8Unorm` in shared memory, readable by shaders only, and write it straight into the texture without a staging copy. I never write to a texture after a frame has used it. A reload fills a new one and frees the old one after its last frame.
- I build mipmaps on the CPU, for cube maps and arrays too, and average odd sizes row by row. Upstream skews images with an odd width.
- An empty upload becomes one opaque black texel. If the source file of a reload is gone or cut short, I keep the texture I have.
- I create a sampler when a texture first asks for its combination of filter, wrap mode and anisotropy, and share it from then on. I apply `gl_lodbias` in the shader because a Metal sampler cannot hold it before macOS 26.
- I build all pipelines and depth states at launch and none while drawing.
- Each frame in flight streams its vertices into its own buffer, which starts at 1 MiB and is replaced by a larger one when a frame needs more.
- I do not support compressed textures. `gl_compress_textures 1` prints a message and returns to `0`, the default.

I test this with `resources`: palettes, transparency, fullbright and recolored skins, odd sizes, cube maps, arrays, every sampler setting, reloads with changed sizes and formats, colliding names, and map unloads while frames are in flight. On Linux I compare the stored texels and refuse a write to anything a pending frame uses. On macOS I run it with Metal API validation, read the texels back from the GPU, compare drawn pixels, and require that no pipeline or sampler is created once the scene is warm.

## World

The patched `r_brush.c` packs the lightmaps and builds one vertex and one index buffer for every brush model on the map, plus the surface, mark and draw command buffers. [`scene.c`](scene.c) sets up the camera and frustum and lists the opaque textures, the `{` cutouts, the sky and the liquids of the world, moving submodels, static entities and external models such as ammo boxes. The GPU decides [what is visible](#visibility).

- I load BSP29 and both BSP2 layouts (`2PSB` and `BSP2`) with 32-bit indices, so a map can have more than 65,536 vertices or faces.
- I check every lump against the file and every face, edge, leaf, node and submodel range against its lump. A broken map prints an error and returns to the console. Upstream reads out of bounds or quits. I only repair what upstream repairs, plus a bad light, visibility or texture offset. I do not check clip node children, and neither does upstream.
- Lightmaps come from the map in gray or from a `.lit` file in color. I pack them in blocks of 512 by 512 texels instead of 256, because a legal face of 2000 units with three light styles does not fit the smaller block.
- Loading a map clears the static entities' leaf lists and replaces all buffers. The old ones live until the last frame that used them has finished.
- The loader writes the index, surface, mark and command buffers in place instead of filling a copy first.
- I add a texture's glowing texels on top of the lit image, for cutouts too.
- I do not draw the solid parts of translucent entities yet, and I ignore `r_scale`.

I test this with `world`. [`bsp.py`](tests/bsp.py) generates a room, a map with more than 65,536 vertices and 26 broken variants in each format, and the host loop loads and unloads them. I trace rays through the generated geometry to predict the color and depth of sampled pixels: winding, culling, draw order, atlas seams, light styles, fullbright texels, cutouts and turned submodels. On macOS I compare the pixels of the off-screen frame with Metal API validation on. On Linux I compare every uploaded vertex, index, luxel, mark and command, and rasterize the recorded draws in Python to compare the same pixels.

## Visibility

Every frame I send the leaf visibility bits, the frustum and one record per draw call to the GPU. Three kernels in [`cull.metal`](shaders/cull.metal) then prepare the draws before the render pass starts:

1. `clear_indirect` sets the index count of every world texture to zero.
2. `cull_mark` tests each face of each visible leaf against its plane and the frustum, and appends its triangles to its texture's index range. A face listed by several leaves is added once.
3. `gather_indirect` writes one indirect draw per call. A call whose texture has no visible face draws nothing.

The CPU never reads a count back. The kernels and the vertex stage of all frames in flight share one fence, because they reuse the same index and command buffers.

- I cull entities against the frustum on the CPU. Entities that share a model and an animation frame become one instanced call per texture.
- `r_novis` and `r_oldskyleaf` work as upstream. Near water I also use the leaves on the other side of the surface.
- The world's mark list can name faces of other submodels in a crafted map. I drop those marks while loading, because their triangles would overflow another texture's index range.
- `gather_batch` replaces the last step in a second path. It encodes the calls into a Metal indirect command buffer, so the CPU submits at most one command each for the opaque calls, the cutouts, the sky, the opaque liquids and the translucent liquids. Textures and samplers come from an argument buffer, which needs argument buffers tier 2.
- I keep the batched path off and without a setting until measurements on a real GPU show that it is faster. The tests draw every view with both.

I test this with `cull`. [`cull.py`](tests/cull.py) works out in Python which faces each view must draw: leaf visibility, water boundaries, sky leaves, `r_novis`, maps without visibility data, views that see nothing, and standing and moving submodels. I compare the counts, triangles, materials and instances of both paths with that, and on macOS also the color and depth of every pixel between the paths. I then draw a scene with 368 calls and print how many commands each path encodes and, on macOS, the CPU and GPU time per frame. `test` runs the same kernels on Linux with stale frame counters, zero calls, buffer growth and invalid input.

## Lighting

The patched `gl_rlight.c` works out the brightness of all 64 light styles and the list of dynamic lights in view every frame. I send both to the GPU and never touch the lightmaps after the map has loaded.

- The vertex stage looks up a face's light styles and the fragment stage blends up to four baked layers with them. `r_lerplightstyles`, `r_flatlightstyles` and `r_dynamic` work as upstream.
- The `cluster_lights` kernel splits the view into 32 by 16 by 32 cells and stores a mask of the lights that reach each cell in an `RG32Uint` texture. A pixel reads the mask of its cell and adds only those lights. As upstream, a dynamic light brightens a surface up to the level the lightmap could reach.
- The kernel shares the encoder of the visibility kernels. Without a light in view I do not run it, and the fragment stage neither waits for it nor looks anything up.
- Every frame in flight has its own cell texture, so a frame never waits for the pixels of the one before.
- I derive surface normals from positions relative to the eye, which keeps them precise far from the map's origin, and only for pixels in a cell with a light.
- Glowing texels ignore all lights. With `gl_fullbrights 0` they are lit like the rest of the texture.
- `R_LightPoint` samples the lightmap below an entity as upstream, and [models](#models) take their light from it.

I test this with `lights`: style values at fixed times, and scenes with no light, overlapping, culled, moving, fading and expired lights, 64 lights at once, faces with one to four styles, turned submodels, a smaller tilted view, map switches and a `vid_restart`. Python works out the light list, the mask of every cell and the color of sampled pixels. I read three frames back that were in flight together, and require that no texture is written while the lights change. On macOS I compare the GPU's cells and pixels on both draw paths and print the frame time with 0, 8 and 64 lights. `test` compares hand-computed cells on Linux.

## Sky, fog and liquids

The patched `gl_sky.c` loads the sky textures, skyboxes and wind settings, and `gl_fog.c` runs unchanged. Every frame I add the fog, the sky fog, the wind and the time to the buffer that holds the lights. Upstream's `sky`, `fog` and `skywind` commands and worldspawn keys all work.

- I draw the sky on the sky brushes only, after the solid surfaces, and it writes depth. A wall behind a sky brush stays hidden, and a moving sky brush shows the sky too.
- A layered sky scrolls its two layers. Six square skybox images of one size become a cube map, which the wind can animate. For any other mix I mark the sky brushes in the stencil buffer and draw six faces where the mark is set. Missing images are black.
- Fog depends on the distance from the eye and fades over the time the `fog` command gives, also from the middle of another fade. It covers walls and liquids, and `r_skyfog` or the `skyfog` key sets how much it covers the sky.
- Liquids warp in the fragment stage. A map with lit liquids lights them like walls unless `r_litwater` is `0`.
- Water, lava, slime and teleporters each take their alpha from the entity, the worldspawn key or `r_wateralpha`, `r_lavaalpha`, `r_slimealpha` and `r_telealpha`. I draw opaque liquids with depth writes, and then translucent ones blended without them.
- Overlapping translucent liquids blend in draw order, because I do not sort them yet.
- I leave out the screen distortion under water.

I test this with `sky`: all three kinds of sky in six directions, wind at fixed times, missing images, switches between skies and maps, sky brushes that move, fog fades, opaque and translucent liquids from above and below, turned and sunken liquid entities, a resize and both draw paths. Python predicts color, depth and stencil of sampled pixels, and I compare 77 more with fixed values. On Linux I check the recorded draws as in [`world`](#world), on macOS the pixels, and I print the frame time for each kind of sky and for lit liquids.

## Models

The patched `gl_mesh.c` packs every pose of an MDL or MD3 model into one vertex buffer, and `r_alias.c` keeps upstream's animation, movement and lighting rules. [`models.c`](models.c) turns the visible entities into instanced draws, one per surface for all entities that share a model and a skin.

- The vertex stage reads two packed poses and blends position and shading between them. The CPU writes 96 bytes per entity and never touches a vertex. [MD5 replacements](#skeletons) blend joints instead of packed positions.
- I draw solid models before the sky. Skins with translucent texels follow the sky and the opaque liquids, translucent entities follow the translucent liquids, and the weapon in the player's hands comes last in its own depth range.
- An MD3 file replaces an MDL file of the same name unless the MDL comes from a later game directory. `r_enhancedmodels` and `r_enhancedmodels_priority` switch replacements while a map runs. A replacement keeps the flags of the original. If it is broken, I print a warning and draw the original. Upstream quits.
- I check every offset, count and index of both formats. A broken MDL prints an error and returns to the console, except for the header limits where upstream quits.
- Players keep their shirt and pants colors when a model is reloaded, and I never merge recolored players into one draw.
- Upstream misplaces the later surfaces of an MD3 file when an earlier one has unused vertices. I fixed that.
- Overlapping translucent models blend in draw order, because I do not sort them yet.

I test this with `models`. [`models.py`](tests/models.py) generates MDL and MD3 pairs and predicts the color and depth of sampled pixels: keyframes, blended poses and movement, frame and skin groups, alpha-tested edges, translucent skins and entities, fog, dynamic light, recolored players, and the weapon at several fields of view. I also compare the bounds, poses, skins, flags and source directory of loaded models, repeat replacement switches, cache flushes and a `vid_restart` with a stable resource count, switch to a second game directory, and load 23 broken files. MD5 models go through the same checks in their bind pose, at two keys and halfway between them, and again after a `vid_restart` and a mod switch. On Linux I check the recorded draws as in [`world`](#world), on macOS the pixels, and I print the frame time with no models, with 120 MDL and MD3 models and with 120 MD5 models. A color may differ by 3 of 255 and a depth by 0.1%. `test` draws with stale handles and invalid ranges on Linux.

## Skeletons

The patched `gl_model.c` loads `.md5mesh` and `.md5anim` replacements the way [vkQuake](https://github.com/Novum/vkQuake/commit/0edfa7141ad3f16044ddc935b8bdd41b77c17655) does, which the rocket ogres of *Dawn of the Machine* need. I pack the result into the model's vertex and index buffers.

- I match the joints of an animation to the mesh by name, so it can list them in another order, leave some out or add its own. A joint that only the mesh has keeps its bind pose relative to its parent. An animated joint hangs from the nearest ancestor that the animation also has, and I reject the model if the animation disagrees.
- An animation channel without data takes its value from the base frame.
- Every vertex stores its weights with their positions relative to each joint. A surface uses 80 bytes per vertex when no vertex has more than 4 influences and 148 bytes otherwise.
- I keep the 8 heaviest influences of a vertex that has more and scale them to a sum of 1. `developer 1` prints a warning about such a model.
- The vertices of all surfaces come first, then the absolute joint matrices of every pose, and last the inverse bind matrices. Every surface has its own offset, and its indices start at 0.
- [`skin.h`](skin.h) moves the vertices in the vertex stage, with one variant for 4 influences and one for 8. It skips unused influences, and the second pose when a model stands still.
- Normals belong to the bind pose. The shader takes them into each joint's space with the inverse bind matrix before the animated joint turns them, as [vkQuake](https://github.com/Novum/vkQuake/commit/2e2413e8) does, and scales the result to length 1.
- I load `_glow` or `_luma` images beside 32-bit skins. Upstream asks for them but uploads an empty texture.
- `r_showskel 1` draws the bones over the scene in single-player games. Only then does the CPU work out joint positions.
- A model can have 256 joints, 256 surfaces and 1024 poses. If a count, index, parent or number in either file is wrong, I print a warning and draw the original model.

I test this with `skeletons`. [`skeletons.py`](tests/skeletons.py) generates an ogre with joints missing from its animation, reordered names, sparse channels, a turned bind pose and vertices with 1 to 12 influences. It works out every joint matrix, weight, animated normal and position in Python and compares them with the uploaded buffers on Linux and with the output of `skin.h` on the GPU on macOS. Positions may differ by 0.001 units and normals by 0.02. It also checks that a bind pose leaves the normals alone, and checks a small hinge against coordinates I worked out by hand. It also switches, flushes and reloads replacements with a stable resource count, prefers MD3 or MD5 files as set, switches to a second game directory, and loads broken files that must fall back to the MDL.

## Managed profiles

```text
ironwail -basedir <game data> [-basedir <mods>] -profile <writable directory> [-game <name>]
```

`-profile` turns on managed mode before the engine looks up any user directory. I resolve every root to an absolute path and mount game data, then mods, then the profile. Configs, saves, screenshots, demos, history and logs go to the profile, under the active game's directory where the engine has one, and stay there after each `game` switch. I do not consult `HOME` or `getpwuid`, search for store installs, load the Steam API, move Nightdive files or fall back to a store's localization.

I refuse to start when a root is missing, the profile is not writable, the profile and a content root contain each other, or a game exists only in the profile. I refuse any write that leaves the profile, except [add-on installs](#add-ons). I give classic, remaster and QuakeWorld their own profile directories. Ironwail cannot tell flavors apart, so whoever launches it must pass the right one.

I test this with `profile`: two game switches per flavor against conflicting user, store and working directory settings, a move to another path with spaces, and the refused starts. `profile-test` links the shipping entry point to the same fixture filesystem code as `ironwail-test`.

## Music

I build every codec as a static library from an archive pinned by SHA-256 in [`iw-metal.zsh`](../scripts/iw-metal.zsh), with pkg-config turned off for them. The build copies each license to `build/licenses` under the name in the last column. [`LICENSING.md`](../../../LICENSING.md#quake-ironwail) lists every notice, including those for SDL and the code embedded in Ironwail, and explains how to relink a modified `libmpg123`. I check that list with `licenses`.

| Format | Library | Version | License | Notice |
|---|---|---|---|---|
| WAV | Ironwail | v0.8.2 | GPL-2.0-or-later | |
| Ogg Vorbis, Opus | libogg | 1.3.6 | BSD-3-Clause | `libogg-BSD.txt` |
| Ogg Vorbis | libvorbis, libvorbisfile | 1.3.7 | BSD-3-Clause | `libvorbis-BSD.txt` |
| MP3 | libmpg123 | 1.34.1 | LGPL-2.1 | `libmpg123-LGPL-2.1.txt` |
| FLAC | libFLAC | 1.5.0 | BSD-3-Clause | `libFLAC-BSD.txt` |
| Opus | libopus | 1.6.1 | BSD-3-Clause | `libopus-BSD.txt` |
| Opus | libopusfile | 0.12 | BSD-3-Clause | `libopusfile-BSD.txt` |
| IT, S3M, XM, MOD, UMX | libxmp | 4.7.4 | MIT | `libxmp-MIT.txt` |

A track in the active game wins over the same track in the base game, whatever its format. I refuse sample rates outside 1 to 192 kHz and FLAC frames that contradict their stream header, because a crafted file could otherwise crash the engine or write past a buffer.

I test this with `audio`: I generate a tone in every format, play it through SDL's dummy driver and check the mixed samples for the expected frequency. I cover looping, ending, game switches, sound effects over music and malformed files.

## Add-ons

The Mods menu lists and downloads add-ons through the system libcurl. In managed mode I install them as `<mods>/<name>/pak0.pak`, where `<mods>` is the last `-basedir`. Without a second `-basedir`, or with `-noaddons`, I turn the server off. I keep the cached add-on list in the profile.

I verify TLS certificates and never follow a redirect from HTTPS to HTTP. I ignore add-ons whose directory name is not plain letters, digits and `_-+.`, and I refuse a mod directory that is a symbolic link. I download to a temporary file and rename it only after the transfer finished and the pack's directory and entries fit the file. Otherwise I remove it. A transfer that stalls for 30 seconds fails.

I test this with `addons` against a server on 127.0.0.1 and install one add-on by typing its name in the Mods menu. No test contacts the real one.

## CI

In CI I require every probe listed for the platform in [`q1-ci-probes.txt`](../scripts/q1-ci-probes.txt). Each row holds the milestone, the platform, `always` or `full` (skipped on launcher-only diffs) and the probe name. When a milestone lands a new check, I add its row and end its workflow step with `bash scripts/q1-ci.sh pass <probe> "$SECONDS"`. The job fails when a listed probe has not reported.
