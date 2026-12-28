class_name GSFxLightPool
extends Node3D

## Reused OmniLight3D nodes for impact flashes, so none is built or freed mid-match. Place it yourself; no autoload.

const CHANNEL := "fx.light"

var _n: RefCounted = GSNativeHooks.make(&"GSSimFxLightPool", "impacts light nothing")


## Builds [param count] lights (default [member GSFxPoolConfig.prewarm_lights]) and shows each for [param frames] frames so the renderer compiles them now.
# native-twin: GSSimFxLightPool.prewarm
func prewarm(count: int = -1, frames: int = 2) -> void:
	if _n == null:
		return
	_n.call(&"prewarm", self, GSFxLightBudget.config.prewarm_lights if count < 0 else count)  # perf-lint: allow dynamic_call the pool is native
	if is_inside_tree():
		for i in frames:
			await get_tree().process_frame
	_n.call(&"settle")  # perf-lint: allow dynamic_call the pool is native


## Lights a pooled light at [param at] for [param seconds]; null when the cap is full (the caller still draws the effect, just unlit).
# native-twin: GSSimFxLightPool.flash
func flash(at: Vector3, colour: Color, energy: float, light_range: float, seconds: float) -> OmniLight3D:
	if _n == null or GSFxLightBudget.native == null:
		return null
	return _n.call(&"flash", self, GSFxLightBudget.native, GSFxLightBudget.config.effective_max_lights(),  # perf-lint: allow dynamic_call the pool is native
			at, colour, energy, light_range, seconds)


## Lights built so far, in use or idle.
# native-twin: GSSimFxLightPool.built
func built() -> int:
	return _n.call(&"built") if _n != null else 0  # perf-lint: allow dynamic_call the pool is native


## Idle lights ready for reuse.
# native-twin: GSSimFxLightPool.idle
func idle() -> int:
	return _n.call(&"idle") if _n != null else 0  # perf-lint: allow dynamic_call the pool is native
