# iwmtl - Ironwail 0.8.2 on Metal 3

I run [Ironwail v0.8.2](https://github.com/andrei-drexler/ironwail/tree/1eabd0df21130e55d94496c7af177e2dcbed75df) on a Metal 3 device layer on macOS and on a recording renderer on Linux, without game data. [`q1-metal.zsh install`](../scripts/q1-metal.zsh) stages it beside ezQuake in QuakeNative.app.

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
zsh scripts/iw-metal.zsh input
zsh scripts/iw-metal.zsh video
zsh scripts/iw-metal.zsh resources
zsh scripts/iw-metal.zsh world
zsh scripts/iw-metal.zsh cull
zsh scripts/iw-metal.zsh lights
zsh scripts/iw-metal.zsh sky
zsh scripts/iw-metal.zsh models
zsh scripts/iw-metal.zsh skeletons
zsh scripts/iw-metal.zsh blend
zsh scripts/iw-metal.zsh gui
zsh scripts/iw-metal.zsh post
zsh scripts/iw-metal.zsh profile
zsh scripts/iw-metal.zsh audio
zsh scripts/iw-metal.zsh addons
zsh scripts/iw-metal.zsh session
zsh scripts/iw-metal.zsh verify
zsh scripts/iw-metal.zsh owner
```

On macOS I build for arm64 with a 15.0 deployment target, link SDL statically and draw the [world](#world) with its [sky, fog and liquids](#sky-fog-and-liquids), [MDL, MD3 and MD5 models](#models) and [sprites, particles and debug lines](#sprites-particles-and-lines) under the [menus, console and HUD](#menus-console-and-hud), and finish the picture with the [screen effects](#screen-effects-and-captures). I cache the tagged mirror and the pinned SDL and codec archives under `~/.cache/q1-metal` (`IW_CACHE`). I extract only source inputs into `work/iw-metal` (`IW_WORK`), apply the [upstream allocator fix](https://github.com/andrei-drexler/ironwail/commit/3fa96fe3a2119b17c7be4f7b747ea3e7c3c455aa) before the renderer, profile, audio, add-on, video, texture, world, visibility, lighting, sky, model, skeleton, MD5 skin, antialiasing, interface, postprocessing, campaign and mouse input patches, and reject local drift. I use a fresh `IW_WORK` directory to reproduce a clean checkout without overwriting edits.

I retain the host, filesystem, model loaders, video modes, screen and UI batching code. The recorder counts frames and batches and checks resource lifetimes and bindings. It produces no pixels. I audit both executables and their objects, require a plain `main` entry and system-only libraries on macOS, check the pinned SDL build has OpenGL and Vulkan disabled, reject codec headers or libraries from the host, and test the symbol check with forbidden references.

I generate a temporary PAK with a sprite and a triangle. Only the test clients compile a separate copy of the filesystem code that accepts this modified shareware fixture. I first require the production `ironwail` executable to reject the same PAK. I then run the test client with SDL dummy video and audio through initialization, one host frame and shutdown.

## Frames and video modes

[`frame.c`](frame.c) owns every frame and resource on both platforms. [`mtl_device.m`](mtl_device.m) runs it on Metal and [`mtl_null.c`](mtl_null.c) on Linux, where a submission finishes only when the engine waits for it.

- Up to three frames are in flight. I wait only for the submission that last used the slot I am about to reuse.
- I free a released resource once the last frame that used it has finished. A resize or `vid_restart` replaces the color target this way and never waits for the GPU to go idle. The window, Metal view, device and pipelines survive a restart.
- I draw into one `RGB10A2Unorm` target, with a `Depth32Float_Stencil8` target of reversed depth in tile memory, at the window's size in pixels, and scale the result to the drawable. [Transparency](#transparency) and antialiasing add more targets that live only in tile memory. The tests keep the depth to read it back. If no drawable is available, I still submit the frame and count it as missed.
- On macOS fullscreen is a Space of its own, whatever `vid_desktopfullscreen` says, so Command-Tab and Mission Control work and the display mode never changes. `SDL_VIDEO_MAC_FULLSCREEN_SPACES=0` returns to the setting.
- Printing to the console while a frame is open makes the engine ask for another one. I refuse that nested frame. If an error leaves a frame early, I submit it without presenting.

I compile [`shaders/`](shaders) into `iwmtl.metallib` during the build and never at run time. The engine loads it from its resource directory, which is the executable's own directory outside an app bundle. [`shaders.h`](shaders.h) lists every entry point and the layouts C shares with Metal.

I test this with `video`: missing drawables, skipped presentation, a drawable scale change, nested and abandoned frames, a resize, 20 `vid_restart` cycles and fullscreen toggles through the host loop, with a stable resource count. On macOS I run it without a window, in a real one, and once more starting in a fullscreen Space from a profile that has desktop fullscreen off. All runs have Metal API validation on, and read back color and depth. I leave shader validation off because the GPU on the CI runners renders blank with it. `shaders` compares the entry points with the sources and the pipelines, and on macOS also checks the built library's reflection.

## Mouse

On macOS [`mouse_macos.m`](mouse_macos.m) reads the unaccelerated movement of every connected mouse from `GCMouse`, as ezQuake does with `in_raw 1`. SDL still captures the cursor and delivers buttons, the wheel and the movement in menus. I never change the system's mouse acceleration. An old profile may still set `in_disablemacosxmouseaccel`, which does nothing.

- SDL reports the movement of a mouse a second time, and of a trackpad only once. I use one source at a time: `GCMouse` as soon as it moves, and SDL after eight polls in which only SDL moved. This keeps late events of a mouse from counting twice and a trackpad usable beside an idle mouse.
- I keep fractions of a count and turn the view by all of them in the same frame.
- Movement from before a menu closes, the window regains focus, the video restarts or a mouse is plugged in or out never reaches the view.

I test this with `input` through the host loop: fractions, direction, both sources at once, zoom, the trackpad, menus, focus, `vid_restart` and hot-plugging. On macOS the movement arrives through the `GCMouse` notifications and handlers of a stand-in mouse. `audit` rejects any call that sets the system's acceleration.

## Textures and buffers

The patched `gl_texmgr.c` converts and names the engine's images as before and hands the texels to [`frame.c`](frame.c). [`layout.h`](layout.h) holds the vertex layout that C and the shaders share.

- I store every image as `RGBA8Unorm` in shared memory, readable by shaders only, and write it straight into the texture without a staging copy. I never write to a texture after a frame has used it. A reload fills a new one and frees the old one after its last frame.
- I build mipmaps on the CPU, for cube maps and arrays too, and average odd sizes row by row. Upstream skews images with an odd width.
- An empty upload becomes one opaque black texel. If the source file of a reload is gone or cut short, I keep the texture I have.
- I create a sampler when a texture first asks for its combination of filter, wrap mode and anisotropy, and share it from then on. I apply `gl_lodbias` in the shader because a Metal sampler cannot hold it before macOS 26.
- I build all pipelines and depth states at launch and none while drawing. Changing `vid_fsaa`, or a software emulation setting that the shaders depend on, builds the pipelines again on all cores.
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
- `gather_batch` replaces the last step in a second path. It encodes the calls into a Metal indirect command buffer, so the CPU submits one command per pass instead of one per call. Textures and samplers come from an argument buffer, which needs argument buffers tier 2.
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
- [`lights.c`](lights.c) reads the `dynamiclight` entities of *Dimension of the Machine* and *Dawn of the Machine* from the map, as [vkQuake](https://github.com/Novum/vkQuake/commit/4ae6153) does: color, radius, intensity, style, fade distances, cooperative flag, and a cone for spotlights. I skip an entity with a negative color or a number that is not finite or absurdly large. They cast no shadows, so they shine through walls like every dynamic light in Quake. Muzzle flashes and explosions keep their slots, and entity lights fill what is left of the 64. `r_dynamic 0` turns them off.
- Candlelight projectiles give off the small warm light [vkQuake](https://github.com/Novum/vkQuake/commit/3ff431e) gives them. The server sends their effect bit, and answers yes to `checkextension("EX_EXTENDED_EF")`, only when the game code itself defines `EF_CANDLELIGHT` as that bit. Older mods may use it for something else.

I test this with `lights`: style values at fixed times, and scenes with no light, overlapping, culled, moving, fading and expired lights, 64 lights at once, entity lights of every kind alone, mixed with others and over the limit, candlelight through the entity stream across game switches with classic game code as the control, faces with one to four styles, turned submodels, a smaller tilted view, map switches and a `vid_restart`. Python works out the light list, the mask of every cell and the color of sampled pixels. I read three frames back that were in flight together, and require that no texture is written while the lights change. On macOS I compare the GPU's cells and pixels on both draw paths and print the frame time with 0, 8 and 64 lights. `test` compares hand-computed cells on Linux.

## Sky, fog and liquids

The patched `gl_sky.c` loads the sky textures, skyboxes and wind settings, and `gl_fog.c` runs unchanged. Every frame I add the fog, the sky fog, the wind and the time to the buffer that holds the lights. Upstream's `sky`, `fog` and `skywind` commands and worldspawn keys all work.

- I draw the sky on the sky brushes only, after the solid surfaces, and it writes depth. A wall behind a sky brush stays hidden, and a moving sky brush shows the sky too.
- A layered sky scrolls its two layers. Six square skybox images of one size become a cube map, which the wind can animate. For any other mix I mark the sky brushes in the stencil buffer and draw six faces where the mark is set. Missing images are black.
- Fog depends on the distance from the eye and fades over the time the `fog` command gives, also from the middle of another fade. It covers walls and liquids, and `r_skyfog` or the `skyfog` key sets how much it covers the sky.
- Liquids warp in the fragment stage. A map with lit liquids lights them like walls unless `r_litwater` is `0`.
- Water, lava, slime and teleporters each take their alpha from the entity, the worldspawn key or `r_wateralpha`, `r_lavaalpha`, `r_slimealpha` and `r_telealpha`. I draw opaque liquids with depth writes, and then translucent ones blended without them.
- [Transparency](#transparency) covers liquids that overlap.

I test this with `sky`: all three kinds of sky in six directions, wind at fixed times, missing images, switches between skies and maps, sky brushes that move, fog fades, opaque and translucent liquids from above and below, turned and sunken liquid entities, a resize and both draw paths. Python predicts color, depth and stencil of sampled pixels, and I compare 77 more with fixed values. On Linux I check the recorded draws as in [`world`](#world), on macOS the pixels, and I print the frame time for each kind of sky and for lit liquids.

## Models

The patched `gl_mesh.c` packs every pose of an MDL or MD3 model into one vertex buffer, and `r_alias.c` keeps upstream's animation, movement and lighting rules. [`models.c`](models.c) turns the visible entities into instanced draws, one per surface for all entities that share a model and a skin.

- The vertex stage reads two packed poses and blends position and shading between them. The CPU writes 96 bytes per entity and never touches a vertex. [MD5 replacements](#skeletons) blend joints instead of packed positions.
- I draw solid models before the sky. Skins with translucent texels follow the sky and the opaque liquids, translucent entities follow the translucent liquids, and the weapon in the player's hands comes last in its own depth range.
- An MD3 file replaces an MDL file of the same name unless the MDL comes from a later game directory. `r_enhancedmodels` and `r_enhancedmodels_priority` switch replacements while a map runs. A replacement keeps the flags of the original. If it is broken, I print a warning and draw the original. Upstream quits.
- I check every offset, count and index of both formats. A broken MDL prints an error and returns to the console, except for the header limits where upstream quits.
- Players keep their shirt and pants colors when a model is reloaded, and I never merge recolored players into one draw.
- Upstream misplaces the later surfaces of an MD3 file when an earlier one has unused vertices. I fixed that.
- [Transparency](#transparency) covers models that overlap.

I test this with `models`. [`models.py`](tests/models.py) generates MDL and MD3 pairs and predicts the color and depth of sampled pixels: keyframes, blended poses and movement, frame and skin groups, alpha-tested edges, translucent skins and entities, fog, dynamic light, a spotlight, recolored players, and the weapon at several fields of view. I also compare the bounds, poses, skins, flags and source directory of loaded models, repeat replacement switches, cache flushes and a `vid_restart` with a stable resource count, switch to a second game directory, and load 23 broken files. MD5 models go through the same checks in their bind pose, at two keys and halfway between them, and again after a `vid_restart` and a mod switch. On Linux I check the recorded draws as in [`world`](#world), on macOS the pixels, and I print the frame time with no models, with 120 MDL and MD3 models and with 120 MD5 models. A color may differ by 3 of 255 and a depth by 0.1%. `test` draws with stale handles and invalid ranges on Linux.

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

## Sprites, particles and lines

[`effects.c`](effects.c) builds the sprites and particles of a frame and [`debug.c`](debug.c) the lines, and each kind streams into the frame's buffer.

- I draw sprites after the solid models. All five orientations, timed and angled frame groups and entity scale work as upstream. Sprites that share a frame become one draw. An oriented sprite gets a depth bias toward the eye, so it can lie on a wall. As upstream, a sprite ignores its entity's alpha.
- A particle is one instance of 16 bytes, and the vertex stage turns it into a square that faces the eye. `r_particles 2` draws opaque squares that write depth, and `r_particles 1` draws round ones with a soft edge as the last translucent pass.
- `r_showbboxes` with its filters and links, `r_showskel` and `pointfile` draw blended lines after the weapon. Only the point file's lines respect depth.
- I leave out `r_showtris`.

## Transparency

I draw in this order: solid walls, solid models, sprites, square particles, sky, opaque liquids, models with translucent skins, everything translucent, the weapon, lines. Translucent things test the depth of the scene but never write it. They are liquids, then entities that use brush models, then models, then round particles.

- `r_oit 1`, the default, blends them in any order. I add each fragment's color to an `RGBA16Float` target with a weight that falls with its distance, and multiply what it lets through into a separate `R8Unorm` target. The fragments mark their pixels with stencil bit 2, and one triangle then resolves the marked pixels onto the scene and clears the mark. Bit 1 belongs to the sky faces and stays as it is.
- Both targets, and all targets of an antialiased frame before its resolve, are memoryless. The resolve reads them inside the same render pass, so they never reach memory. A frame with nothing translucent in view uses none of this.
- `r_oit 0` blends in draw order. `r_alphasort 1`, the default, first sorts brush entities and models each from far to near by the distance to their bounds. `r_alphasort 0` keeps the entity order. As upstream, I sort neither the liquids of the world nor particles.
- `vid_fsaa` takes up to 4 samples, or fewer if the GPU cannot do that many. The resolve runs per sample, so the edges of overlapping translucent things are smooth too. I leave out upstream's full mode, `vid_fsaamode 1`, which shades every sample.

I test this with `blend`. [`blend.py`](tests/blend.py) overlaps liquids, brush entities, cutouts, models, sprites and particles in all three modes and predicts color, depth and stencil of sampled pixels, also with fog, a solid or translucent weapon, square or no particles, and entities behind the eye. I draw the scene again with the input order reversed: with `r_oit 1` no pixel may differ by more than 2 of 255, sorted entities must look the same, and unsorted ones must not. A frame that follows a translucent one and has nothing translucent itself must show the plain scene. With 2 and 4 samples I predict each sample of the pixels where edges overlap and compare their average, also after a resize. On Linux I compare the exact pass order, blend factors and depth and stencil rules, and on macOS the pixels of both draw paths. I check every orientation and frame group of sprites, the lines of every filter and link setting, and print the frame time sorted, weighted and with 4 samples. `test` covers calls in the wrong order and empty work.

## Menus, console and HUD

The patched `gl_draw.c` turns every glyph and picture into quads and starts a new batch when the texture, blend mode or clip rectangle changes. Upstream's canvases, scales, wrapped center prints, menus and status bars run on top of it.

- I clamp a clip rectangle to the render target in [`frame.c`](frame.c), because Metal stops on a scissor outside of it. I skip a draw with an empty one, and every frame starts without one.
- Without `ironwail.pak` the main menu shows `MODS`, the single-player menu `LEVELS` and the skill menu its four choices as text in the game's own font. I do this only when `mainmenu.lmp` and `sp_menu.lmp` have the size of the original pictures, because a mod's own menu may use the space.
- If a picture is missing or its size does not fit its file, I print a message and draw a small checkerboard. Upstream quits over a missing menu picture. I still refuse to start without `gfx.wad` or its font.
- I check every entry of `gfx.wad` against the file before I read it.
- Upstream moves all quads by a fraction of a pixel and draws them without antialiasing. I draw them in the antialiased pass, so the vertex stage snaps each quad to the pixels whose centers it covers and moves its texture coordinates along. Text and pictures stay as sharp as without `vid_fsaa`.
- A `game` switch keeps center prints wrapped when the new game has localized text, clears the one on screen, and reloads the text. The files of the active games come first, then the `localization` folder beside the game directories, then `QuakeEX.kpf`. If a mod has only English text, I show that instead of another language from the base game, which does not know the mod's lines.
- A game without saved settings starts with the key bindings saved for `id1`, never with those of the game before. The Keys menu lists the Laser Cannon and Mjolnir only where they exist, and rereads the mod's `bindlist.lst`.
- On macOS the engine moves the pointer to the middle of the window when a game starts. Upstream's menu still follows that move and can start another skill than the one chosen. I stop the menu from listening first.

I test this with `gui`. [`gui.py`](tests/gui.py) generates a font, a palette and all pictures, and predicts the color of sampled pixels for the console, the main, single-player and skill menus, a menu background that multiplies, the classic HUD of Quake and both mission packs, the modern HUD, a scrolling level name inside its clip rectangle, text and fills cut by a small one, and a localized center print on two lines with both backgrounds. I draw all of them in a window of 640 by 480 points with one and with two pixels per point, in one of 1000 by 700 at a scale of 1.5, and once more after a `vid_restart`, which must not change a single byte. I walk the menus with the keyboard and the mouse from the main menu into a map on Hard, and hit every main menu row near its top and bottom edge. I also go from *Dawn of the Machine* to `id1`, both mission packs and back in a managed profile, in French, German and Italian, with text in PAKs, loose files and a KPF. After each switch I check the wrapped text, HUD, bindings and Keys menu, and that nothing looked for a store. I then leave out pictures and damage others. On Linux I also cut `gfx.wad` short, check the draw order and clip rectangles and rasterize the recorded quads, on macOS I read the pixels back from the GPU, and I print the batches and the frame time of a menu, the console and the HUD. `test` covers clip rectangles that lie partly, entirely or absurdly far outside the target.

## Screen effects and captures

[`scene.c`](scene.c) picks the effects of a frame from the engine's settings, and [`frame.c`](frame.c) decides which passes they need.

- The damage, item and water tint is one triangle over the view, drawn after the scene and before the HUD. It needs no pass of its own.
- `r_scale` above 1 and `r_waterwarp 1` draw the scene into a second target, at the reduced size for `r_scale`. A pass without depth or antialiasing then draws the scaled or warped view with its tint into the full-size target, and the HUD follows in the same pass at full resolution. The second target exists only once a frame has needed it. `r_waterwarp 2` changes the field of view instead and needs neither.
- `gamma` and `contrast` apply while I copy the frame to the drawable, to the HUD too. I never change the gamma of the display. Without them, that step stays a plain copy.
- `r_softemu 1` reduces the finished frame to the game's palette in the same step. `palette_init` finds the nearest palette color for each of 128³ colors, by the distance `r_softemu_metric` selects, and runs again only when the palette or the metric changes. `palette_postprocess` applies tint, gamma and contrast to the 256 colors themselves, and runs only when one of them changes.
- `r_softemu 2` and `3` dither or band the scene in its own shaders, chosen by function constants, so other modes pay nothing for them. `r_softemu_lightmap_banding`, `r_softemu_mdl_warp` and the two dither settings work as upstream.
- `r_dither` counts its pattern from the top row, because that is where Metal starts, and upstream counts from the bottom. The noise on textures comes from a small integer hash of my own instead of upstream's. Both have the same strength, but single pixels differ from upstream.

A screenshot runs the last step again into an 8-bit image, so it always has the size, gamma and palette of the window. The engine writes PNG, JPEG and TGA from it.

I test this with `post`. [`post.py`](tests/post.py) draws 33 views of three rooms with every effect alone and in combination, at `r_scale` 1 to 4 and with 1 and 4 samples. It takes 9 screenshots in the three formats and runs 20 `vid_restart` cycles, each with a new window size and the effects on. The resource count and the palette table must stay the same, and warm frames must neither create a pipeline nor recompute the palette. On both platforms I compare the palette table and the regraded colors with ones worked out in Python. On Linux I also check the passes and settings of each frame, and decode screenshots of a known pattern. On macOS I predict the color of sampled pixels from an undistorted frame, decode screenshots of the real one, and require that a restart does not change a byte of the image. `test` covers effects set at the wrong time and frames without a view.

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

## Integrated session

The checks above test one part each. `session` plays them together in the unmodified `ironwail` executable, or in the one inside an app when I pass its path. I generate the maps, game code, models and music, so it needs no game data.

- It starts in the Scourge of Armagon folder and switches to Dissolution of Eternity, a local mod, a downloaded add-on and back to Quake. Each game must load its own HUD pictures and text.
- It plays a BSP29, a `2PSB` and a `BSP2` map in a circle, with MDL, MD3 and MD5 models, a sprite, sky, water and both transparency modes. It saves, loads, changes the window size four times with `vid_restart` and plays every music format. A second process then finds the settings and the save.
- `iwstats` prints the draw and resource counters. I require the exact draws of every scene and its HUD, no renderer errors, and the same number of live resources from the first scene to the last. On macOS I also turn on Metal API validation and check the colors of each model, the water and the wall in a screenshot of every scene.

Only the keyboard can start a download in the Mods menu, so the `addons` test client installs the add-on from a loopback server before `ironwail` plays it.

## Verification and owner checks

`verify` runs every check of [`q1-ci-probes.txt`](../scripts/q1-ci-probes.txt) that starts with `iw-` for this machine, then the QuakeWorld suite with `q1-metal.zsh verify`. It keeps the logs in `work/iw-metal/verify` and reports null renderer, GPU and owner results separately. It fails when an automated check fails.

Generated content cannot show that a real campaign looks right or can be finished. [`owner.txt`](owner.txt) lists what I play by hand with my own copies: the six campaigns, add-on downloads from the real server, Arcane Dimensions, Copper and the return to QuakeWorld. I record a result with the versions I played:

```zsh
zsh scripts/iw-metal.zsh owner copper pass "Copper <version>, app <version>"
```

The results stay in `work/owner.txt`, outside Git. `owner` prints the table and fails until every check has passed. A pass covers the recorded version only, and I do not claim that other mods work.

## CI

In CI I require every probe listed in [`q1-ci-probes.txt`](../scripts/q1-ci-probes.txt). Each row holds the milestone, the lane (the CI job that runs it), the parts of the [`ci-scope.py`](../../../.github/scripts/ci-scope.py) scope that need it (`ironwail`, `ezquake`, `release`, `launcher`, `handover`, `kit`), the probe name, its group and what it checks. The lanes are `linux`, `mac-ezquake`, `mac-ironwail`, `mac-launcher` and `mac-release`. The first four run in parallel. `mac-release` then checks the release packages with the engines and launcher that the other lanes built.

`q1-ci.sh run <scope> <group>` runs the `setup` rows of its lane in file order and the rows of `iw`, `qw` or `offscreen` at the same time, one per core, each with its own log. It waits for every probe before it fails, so one failure does not hide another. A new check of `iw-metal.zsh` needs only its row. `source`, `audio` and `licenses` do not depend on the system, so they run on Linux only. A probe with the group `-` has its own workflow step, which ends with `bash scripts/q1-ci.sh pass <probe> "$SECONDS"`.

Each lane uploads one record per passed probe with its commit and platform. The `q1 gate` job requires exactly one record for every probe the scope needs. `mac-release` runs `session` on the relocated app. CI has no owner results, so its summary lists every owner check as pending.
