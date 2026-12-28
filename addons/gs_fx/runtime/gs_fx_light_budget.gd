class_name GSFxLightBudget
extends RefCounted

## One process-wide count of lit dynamic lights, so muzzle flashes and pooled lights share a cap.

const CHANNEL := "fx.light"

static var config := GSFxPoolConfig.new()

## The native count, handed to every light pool.
static var native: RefCounted = GSNativeHooks.make(&"GSSimFxLightBudget", "effects light nothing")


## Takes a slot for [param seconds]; false when the cap is full, and the caller draws without a light.
# native-twin: GSSimFxLightBudget.try_take
static func try_take(seconds: float) -> bool:
	if native == null:
		return false
	var cap := config.effective_max_lights()
	if native.call(&"try_take", seconds, cap):  # perf-lint: allow dynamic_call the budget is native
		return true
	var refused: int = native.get(&"refused")
	if refused == 1 or refused % 100 == 0:
		GSLog.debug(CHANNEL, "light cap reached", {"cap": cap, "refused": refused})
	return false


## Lights holding a slot now.
# native-twin: GSSimFxLightBudget.live
static func live() -> int:
	return native.call(&"live") if native != null else 0  # perf-lint: allow dynamic_call the budget is native


## Frees every slot and the refusal count, for a map change or a suite.
# native-twin: GSSimFxLightBudget.reset
static func reset() -> void:
	if native != null:
		native.call(&"reset")  # perf-lint: allow dynamic_call the budget is native
