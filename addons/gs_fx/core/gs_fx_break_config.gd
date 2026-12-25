@tool
class_name GSFxBreakConfig
extends GSConfig

## What a player and an operator say about [GSFxBreak]: off, how much, how many at once.
## Layered like every [GSConfig] (defaults < JSON < environment `GS_FX_BREAK_*` < command line `--break-*`).

## Whether breaking props throw particles and make a sound at all.
@export var enabled: bool = true

## Multiplies the particle count of a burst; 0 draws none (sound only).
@export_range(0.0, 4.0, 0.05) var scale: float = 1.0

## Whether a break is heard.
@export var sounds: bool = true

@export_range(-40.0, 12.0, 0.5) var volume_db: float = 0.0

## Most particles one burst may have, after the scale.
@export_range(0, 512, 1) var max_particles: int = 64

## Most bursts alive at once; one more is refused rather than recycled, so a wall of windows costs a fixed amount.
## 0 = unlimited.
@export_range(0, 256, 1) var max_live: int = 12

## Applied on top of [member scale] on a phone or in a browser, where fill rate is the budget.
@export_range(0.0, 1.0, 0.05) var light_scale: float = 0.5

## Draw on a headless process too; only a test wants this.
@export var headless: bool = false

## Reuse burst roots and their emitters (restarted, moved, recoloured; parked hidden when done) instead
## of building a Node3D and CPUParticles3D per break and freeing them on a timer. Off is that old path.
@export var pool: bool = true

## Most parked bursts kept for reuse; one more is freed. 0 keeps every one, which is still bounded: the
## pool never holds more than the busiest moment, at most [member max_live].
@export_range(0, 256, 1, "or_greater") var pool_max_idle: int = 0

## Seed for the random spread; zero seeds from the clock.
@export var seed_value: int = 0


func env_prefix() -> String:
	return "GS_FX_BREAK_"


func cli_prefix() -> String:
	return "--break-"


func validate() -> GSResult:
	if max_particles < 0 or max_live < 0 or pool_max_idle < 0:
		return GSResult.fail(GSError.CODE_INVALID, "max_particles, max_live and pool_max_idle cannot be negative")
	return GSResult.success(null)


## Particle count multiplier after the platform: mobile and web take [member light_scale].
func effective_scale() -> float:
	if not enabled:
		return 0.0
	return scale * (light_scale if GSPlatform.is_mobile() or GSPlatform.is_web() else 1.0)
