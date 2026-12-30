<p align="right"><a href="../README.md">← Back to README</a></p>

# Weather

`GSFxWeather` is the one thing in gs-fx that is a continuous effect rather than a spawned one. It takes a document ([`GSFxWeatherDef`](../addons/gs_fx/core/gs_fx_weather_def.gd)), the camera's position once a frame, and draws snow or rain around the camera inside the document's volumes.

## Why a shader and not particles

A browser build runs the Compatibility renderer, single threaded. GPU particles there work but cost a node and a process material each, and clipping them to a set of boxes needs either collision or a sub-emitter per box. A map converted from a source with eighteen precipitation volumes would be eighteen emitters.

Instead there is one `MultiMeshInstance3D` of quads that never changes. The vertex shader derives each flake's place from its instance id (a hash), a clock and the camera: `mod(seed * box + velocity * clock - camera + box / 2, box)` wraps the flake into a box that follows the camera without the flake ever being moved by the CPU. The only uniforms that change per frame are the clock and the camera.

## How volumes clip

The shader receives up to 32 volumes as two uniform arrays. A flake whose centre is outside all of them gets zero alpha and a collapsed vertex. Near a volume's boundary alpha ramps over the last metre, so snow thins out at a mapper's edge rather than stopping on a line. The volume is what the mapper drew; roofs inside it are found separately (below).

The CPU tests the camera's box against the document's volumes whenever the camera moves (in Rust, GameSpice Sim's `GSSimFxWeather`; without that library no weather is drawn) and sends only the overlapping ones, the nearest 32 if more. When none overlaps the instance is hidden and nothing is submitted. A document with no volumes is "everywhere around the camera".

A flake is only drawn inside the camera box (28 by 18 by 28 m for snow, 24 by 20 by 24 for rain), so a volume is seen filled out to that distance and thins at its edge; a very large volume does not cost more.

## Roofs

GameSpice Sim's `GSSimRoofMask` casts one ray down per cell over a 256 by 256 square around the camera (128 m at the default 0.5 m cell) and hands the heights to the shader as a texture. `GSFxWeather` calls it once a physics tick and it casts for `roof_budget_usec` (1000 by default; 0 bakes at once). The shader discards whatever is below the height of its flake's column. Physics processing is off once the square is complete. When the camera is a quarter of the square from its middle it moves, keeping the cells it still covers. Before the first bake finishes nothing is masked; during a later one the old square stays in use.

The bake is native only, with no script twin: without the gs-sim library (API level 137), as in a plain web export, roofs do not stop anything. Its tests are gs-sim's `examples/roof_mask_checks.gd`.

- A roof is collision on `roof_layers`. A mesh with no collision lets rain through, and invisible collision on those layers (a sky ceiling, a clip brush) stops it: put such bodies on another layer.
- One height per column: under a bridge or an overhang is dry right down to the ground. Character and rigid bodies are ignored.
- Call `rebake_roofs()` when the map's collision changes under a running weather.

## Rain streaks

A streak is held between 0.9 and 1.4 pixels wide whatever its distance, is at most 0.12 of its distance long (0.7 m at most), fades in from 0.6 to 4 m, and keeps `RAIN_ALPHA` of the document's alpha.

## Knobs

| What | Where |
| --- | --- |
| Off, low, high | `GSFxWeather.quality`, or `GSFxConfig.weather_quality` through `apply_config()`. Low draws 30% of the flakes. |
| Player density slider | `density_scale`, `GSFxConfig.weather_density`, multiplies the document's density |
| Colour, wind, density | the document |
| Roofs on or off, layers, cell, bake budget | `roof_mask`, `roof_layers`, `roof_cell`, `roof_budget_usec` |
| Flake cap | 8000, in `GSSimFxWeather` |

## Sound

GameSpice FX ships none. The document's `sound` is an id the game maps to its own sound (a catalogue entry, a stream). `audible_changed(sound, inside)` is emitted when the camera enters or leaves a volume; for a document with no volumes it is emitted once as inside.

## No display

`GSFxWeather.can_render()` is `not GSPlatform.is_headless()`. Without a display, `setup()` keeps the definition and the sound hook still works, but nothing is built, so a dedicated server may load a map document carrying weather at no cost.

## Known limits

- The clock wraps at 600 s; the weather reshuffles once there, which is not visible in falling snow.
- It does not splash, accumulate or wet anything.
