# GameSpice FX

Visual effects as documents: pooled, budgeted, tiered, and safe to drop. A game supplies the scenes; gs-fx decides whether, where and how many, and never changes the simulation.

Read the family [CLAUDE.md](../../CLAUDE.md) first.

**The distributable is `addons/gs_fx/`.** It requires [GameSpice Core](../gs-core) and nothing else (`ln -s ../../gs-core/addons/gs_core addons/gs_core`, gitignored).

## Read before

| Read | Before |
| --- | --- |
| [docs/weather.md](docs/weather.md) | touching `GSFxWeather`: why a shader and not particles, how volumes and roofs clip, the knobs |
| [docs/design.md](docs/design.md) | changing anything: the invariant, the accessibility settings, how shake is computed, paths not scenes, explicit `advance()`, the pool, refusal reasons, the beacon, what is deliberately not here |

## Layout

| Path | What |
| --- | --- |
| `core/gs_fx_def.gd` | `GSFxDef`: one effect as a document naming a scene by path; `Kind` is SPAWNED, DECAL, SCREEN, SHAKE, BEAM |
| `core/gs_fx_catalogue.gd` | `GSFxCatalogue`: all of them; `validate()` needs no renderer and no files, `missing_scenes()` |
| `core/gs_fx_shake.gd` | `GSFxShake`: trauma in, displacement out; touches no camera |
| `core/gs_fx_config.gd` | `GSFxConfig`: quality, budgets, `shake_scale`, `allow_flashes`, `flash_cap`, `flashes_per_second` (a `GSConfig`) |
| `runtime/gs_fx_manager.gd` | `GSFxManager`: ids in, effects out, or a refusal with a reason; `advance`, `spawn`, `spawn_decal`, `spawn_ricochet_decals`, `spawn_penetration_decals` (a hole on both faces of each wall in `shot.penetrations`; `GSFxConfig.penetration_decals`), `shake_at`, `flash` |
| `runtime/gs_fx_decal_pool.gd` | `GSFxDecalPool`: idle decals per scene for the manager's ring (a `pooled` DECAL); `reset()` puts every Decal/Node3D under the root back as the scene has them (a caller may have resized it), `fill()` for `GSFxManager.prefill(id)`, `max_idle` 0 = unlimited |
| `runtime/gs_fx_beacon.gd` | `GSFxBeacon`: ring, ripple, through-wall column and ping marking where somebody is |
| `core/gs_fx_weather_def.gd` | `GSFxWeatherDef`: the weather document (`parse()` returns a `GSResult`) |
| `runtime/gs_fx_weather.gd` | `GSFxWeather`: snow or rain in volumes around the camera, one shader-placed MultiMesh |
| `runtime/gs_fx_roof_mask.gd` | `GSFxRoofMask`: roof heights around the camera, so precipitation stops at them |
| `runtime/gs_fx_decals.gd` | `GSFxDecals`: pooled blood splatters (`splatter(pos, normal)`) and static decals from data (`place`, `place_all`); Decal nodes, or quads under Compatibility/web. Config: `core/gs_fx_decal_config.gd` (`GS_FX_DECAL_*`, `--decal-*`); art sliced by `runtime/gs_fx_decal_sheet.gd` from `art/` |
| `runtime/gs_fx_beam.gd` | `GSFxBeam`: a glowing beam between two points; `zap(parent, from, to)` fades and frees itself, `hold(parent)` stays until `set_ends` stops being called. Used by game-zombie-zone's mutant |
| `runtime/gs_fx_fire.gd`, `gs_fx_surface.gd`, `gs_fx_arcs.gd`, `gs_fx_sparks.gd`, `gs_fx_screen_stun.gd`, `gs_fx_screen_tunnel.gd`, `gs_fx_noise.gd` | `GSFxFire` (`area`, `line`, `engulf`, `trail`; `put_out`, `burn_for`; `density`), `GSFxSurface` (`acid`, `lava`; `drain`), `GSFxArcs` (`ball`, `shock`, `strike`), `GSFxSparks` (`burst`, `emitter`), `GSFxScreenStun.stun(strength, seconds)`, `GSFxScreenTunnel.set_rush(amount)`. All shader-animated, no per-frame script |
| `runtime/gs_fx_thruster.gd` | `GSFxThruster`: a jetpack exhaust of CPU particles (flame, smoke, sparks); `throttle` 0 to 1, `broken` smokes and never burns, `spark()` is a burst |
| `runtime/gs_fx_blood.gd` | `GSFxBlood`: a `GSFxDecals` plus the rays a game repeats: `splat_behind(from, to)`, `splat_below(feet)`, `splat_ray`, `splat_burst(origin, dir, count, spread)` (a fan of rays: a cut limb paints the walls it was thrown at), rate-limited `splat_at(point, normal)`, `follow(settings)` for `gore` and `fx_quality`. Used by game-murder-mystery; zombie-zone and playlot still carry copies |
| `core/gs_fx_render_config.gd`, `runtime/gs_fx_render_quality.gd` | `GSFxRenderConfig` (`GS_FX_RENDER_*`, `--render-*`: `anisotropy` -1 = 16x desktop / 4x elsewhere, `aa` auto = MSAA 4x desktop / FXAA elsewhere, `mip_bias`, `sharpness`, `render_scale`) and `GSFxRenderQuality`, the node that puts it on a viewport (`load_layers()`, `follow(settings)` for the keys `aniso`, `aa`, `mip_bias`, `render_scale`, `sharpness`). FSR only under Forward+. Godot's own default is 2x anisotropy, which blurs floors at grazing angles. `follow()` also makes `runtime/gs_fx_graphics.gd` (`GSFxGraphics`), the scene-wide half: `shadow_quality`, `shadow_distance`, `view_distance` (camera far), `prop_distance` (visibility range on small meshes, not characters or big geometry), `lod_bias`, `particle_quality`, `detail_density` (multimesh visible count), `ambient_occlusion`, `glow`, `reflection_quality`, `brightness` (a CanvasLayer shader), `texture_quality` (mip bias, not Compatibility; `texture_bias(quality)`, scaled by the config's `texture_blur`, API 22; the bias is per view so it softens guns too, keep it small), `dynamic_resolution` + `target_fps`. Compatibility ignores mip bias and viewport anisotropy. `examples/render_selftest.tscn`; `examples/video_probe.tscn` flips every key and, on a GPU (`tools/video_probe_shot.sh` via gpu.sh shot on staging02, GPU_XORG=1), requires a pixel change per visible key |
| `runtime/gs_fx_screen_goo.gd` | `GSFxScreenGoo`: a full-screen goo/ink overlay (one procedural canvas shader, no textures, safe on mobile and web). `apply(amount, seconds, fade_in, fade_out)` stacks up to `max_amount`; `set_status(stacks, seconds_left)` is the client mirror of GameSpice Effects' `screen_impair` status. `tools/screenshot.sh <png> goo [amount]` draws it |
| `runtime/gs_fx_break.gd`, `core/gs_fx_break_config.gd` | `GSFxBreak`: splinters, shards, sparks or chunks plus a crack sound per material (glass, wood, metal, stone, plastic; Source names alias onto them). `burst(material, at, normal, size)` returns the effect or null with `last_refusal` set; parks itself hidden for reuse (`pool`, default on; off = the old build-and-free path), so never keep the returned node; `follow(settings)` tracks `fx_quality`. `GSFxBreakConfig` (`GS_FX_BREAK_*`, `--break-*`): `enabled`, `scale`, `max_particles`, `max_live`, `light_scale` (mobile/web), `sounds`, `volume_db`, `pool`, `pool_max_idle` (0 = unlimited). `built`, `idle_count()`, `park_all()`, `clear_pool()`. Sounds in `art/break_sounds/` (Kenney CC0, `CREDITS.md`). `examples/break_selftest.tscn`; `tools/screenshot.sh <png> break` |
| `runtime/gs_muzzle_flash.gd`, `core/gs_muzzle_flash_config.gd` | `GSMuzzleFlash`: pooled muzzle flash from the CC0 Binbun pack in `art/binbun_muzzle/` (see its `LICENSE.txt`); `size_for(category, extra, suppressed)`, `fire()`, `first_person` fades near the camera; off on a headless server. `GSMuzzleFlashConfig` (`GS_MUZZLE_*`): `light_color`/`light_range` (API 16), `flash_color`/`flash_edge_color` (written onto the flash's own materials, the art's root never reached them), `emission_scale`, `world_scale`, `first_person_scale` (API 17). `set_aimed(aimed)` draws a first-person flash at `aimed_opacity` while aiming down sights so it never floods an optic; `first_person_fade`/`first_person_fade_near` fade it by distance from the camera through the shaders' `camera_fade_near`/`camera_fade_distance`/`opacity` uniforms (the art's `proximity_fade` is a soft-particle fade against the depth behind, which never did) (API 18). `tools/screenshot.sh <png> muzzle [fp]` (png path inside the project). Wired by gs-weapon `GSWeaponMuzzle` and zee-gs-weapons `ZeeShotFx`; `tools/screenshot.sh <png> muzzle [--fp] [--near] [--variant N] [--frames N]` (default 2 frames after firing: frame 1 is the startup, where big looks smallest). The flash noise textures are baked PNGs (`art/binbun_muzzle/BinbunVFX/shared/texture/noise/muzzle_noise_*.png`, lossless, mipmaps), never NoiseTexture2D (a first build is a main-thread stall: 12 of them cost a >1.3 s frame); settings in `tools/muzzle_noise.gd`, rebake with `tools/bake_muzzle_noise.gd` (`-- --check` against an original NoiseTexture2D), fx selftest checks the bytes. `tools/muzzle_warm_probe.gd` times the prewarm frame on a real renderer. `warm_items(variants)` (API 20) hands the flash scenes' meshes and particle/spatial materials to a game's own loading-cover warm-up (`GSRenderWarmup.add_items`), so the first shot compiles nothing |
| `core/gs_fx_pool_config.gd`, `runtime/gs_fx_light_budget.gd`, `runtime/gs_fx_light_pool.gd`, `runtime/gs_fx_mesh_pool.gd` | `GSFxPoolConfig` (`GS_FX_POOL_*`: `max_lights` -1 = 8 desktop / 3 mobile / 2 web, `prewarm_lights`, `prewarm_meshes`); `GSFxLightBudget` (one shared cap on lit lights; `GSMuzzleFlash` draws unlit over it); `GSFxLightPool.flash()` and `GSFxMeshPool.acquire()/release()` reuse nodes, `prewarm()` under a loading cover. Impact effects in GameSpice Weapon should use them instead of `new()` + `queue_free()` |
| `runtime/gs_fx_texture_tiers.gd` | Model textures by `texture_quality` (Low to Ultra), live: `watch(settings, cloud)`, `register`/`register_tree`, files at `<addon>/tiers/<tier>/<rel>` beside `assets/`, higher tiers as content packs in `packs` (only the selected one is fetched, cached, retried). No `class_name`. `examples/texture_tiers_selftest.tscn` |
| `gs_fx_api.gd` | the API level (`GSAddonApi` rule) |
| `examples/decals_selftest.tscn` | the decal suite; `decals_demo.tscn` + `tools/screenshot.sh <png> [mesh\|decal]` draw it |
| `examples/fx_selftest.tscn` | the suite; `fixtures/` holds the stand-in scenes it spawns |

Paths except `examples/` and `fixtures/` are in `addons/gs_fx/`.

## Running and testing

The family's two steps ([family CLAUDE.md](../../CLAUDE.md#validating-anything)), then `timeout 120 godot --headless --path . res://examples/fx_selftest.tscn`. The suite cannot see whether anything looks right: after changing anything that draws, render a frame and look at it.

## Rules that bite

- An effect never changes the simulation: no damage, no moving a body. Dropping one is never a desync or an error. [design](docs/design.md#the-invariant-which-is-the-whole-design)
- `shake_scale` must reach exactly zero and is read every frame. [design](docs/design.md#camera-shake-must-be-able-to-be-zero)
- Flash limits (`allow_flashes`, `flashes_per_second` = 3, `flash_cap`) are enforced in `GSFxManager.flash()`, never left to callers. [design](docs/design.md#flashes-are-rate-limited-and-can-be-refused)
- Shake is trauma squared, sampled from noise, with three different offsets into one field for the three axes. [design](docs/design.md#two-details-that-make-shake-read-as-shake)
- A definition names its scene by path, never a `PackedScene`. [design](docs/design.md#a-path-not-a-packedscene)
- Call `advance()` yourself; nothing runs in `_process`. [design](docs/design.md#advance-is-explicit-not-_process)
- Scene pooling: a `GSFxDef.pooled` effect is kept on retiring (out of the tree, at most `GSFxConfig.pool_per_scene`, `GS_FX_POOL_PER_SCENE` / `--fx-pool-per-scene`, default 16, 0 = free as before) and the next spawn of that scene reuses it with particles restarted and autoplay animations/sounds replayed. Opt in per def, only for fire-and-forget effects (a caller holding the node past its lifetime would see a reused one); never kept when the scene has a script or the node was reparented (a decal on a prop). `clear()` frees the pool. `warm()` therefore also fills the pool. A pooled DECAL instead uses the decal pool (`GSFxConfig.decal_pool`, `GS_FX_DECAL_POOL` / `--fx-decal-pool`, default on; off or `pool_per_scene` 0 frees each decal as before): with the ring full the oldest hole of that scene moves to the new spot in place, expired ones wait out of the tree (`decal_pool_max_idle`, 0 = unlimited), and every reuse is reset to the scene's own size, colour and child transforms. `prefill(id)` instances `decal_prefill` (32) ahead under a loading cover. API level 15. Section in `examples/selftest/decal_pool_tests.gd`.
- At the instance cap the oldest non-decal is recycled (else the oldest decal), the opposite of GameSpice Audio's pool; the budget is checked first, and a higher `priority` displaces only this frame's lower ones. [design](docs/design.md#the-instance-pool-recycles-the-oldest-and-the-audio-pool-does-not)
- `spawn_decal` ray-checks for a surface (`decal_surface_mask`, 0 skips): none gives `no_surface`, a character or ragdoll bone is refused, a RigidBody3D or AnimatableBody3D hit adopts the decal so it moves and dies with it. `surface_at(at)` is that query, public; `spawn_on_surface(id, at)` does the same for a spark or flash (adopted by a moving prop, refused in open air). API level 11; splat_burst is level 12.
- Every refusal emits `spawned(id, null, why)` with its reason; a new rule gets a new reason. [design](docs/design.md#refusals-carry-a-reason)
- `GSFxBeacon.local_view` for the marked player's own view, or the camera stands inside the column. [design](docs/design.md#the-beacon-is-the-one-thing-here-that-draws)

Deliberately not here: art, particle effects (weather is the one exception and is a shader), shaders, a post-processing stack, effect networking. [design](docs/design.md#things-deliberately-not-here)

## Open items

- `GSFxBeacon` is used by mg-prop-hunt, game-hide-n-seek and game-zombie-zone. game-fatal-contact, game-airdrift, game-playlot, mg-buses-from-hell, mg-deathrun, mg-smash-copter and mg-wipeout still carry their own `*_beacon.gd`: not yet converted; reason unknown.
