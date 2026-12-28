class_name GSFxShake
extends RefCounted

## Camera shake as a value. It computes an offset and never touches a camera.
##
## Same rule as GameSpice Spectate's "computes a transform and touches no camera", and for the
## same payoff: one implementation serves a 3D rig, a 2D one, a spectator's camera and a
## headless suite, with no second code path and nothing to keep in step.
##
## [codeblock]
## shake.add(0.4)                       # a grenade nearby
## shake.advance(delta)                 # once a frame
## camera.position = base + shake.offset()
## camera.rotation.z = base_roll + shake.roll()
## [/codeblock]
##
## [b]Trauma, not offset.[/b] Callers add trauma in 0..1 and the shake is trauma squared
## (or cubed), which is the standard trick and is worth the explanation: a linear falloff
## reads as a shake that stops abruptly, because the last few per cent of a linear ramp is
## still visible motion. A squared falloff spends most of its time near zero, so the shake
## fades out rather than switching off — and two small shakes together stay small while
## one big one is unmistakable.
##
## The displacement comes from sampled noise rather than from a random number per frame.
## [b]Random per frame is not shake, it is jitter[/b]: consecutive frames are unrelated,
## so the camera vibrates at the frame rate and reads as a rendering fault. Noise sampled
## along a moving t gives a continuous path, which is what a shaken camera actually does —
## and it means the shake looks the same at 60 and at 144 frames per second, which random
## per frame does not.

var _n: RefCounted = GSNativeHooks.make(&"GSSimFxShake", "the camera does not shake")

## How fast the trauma decays, per second.
var decay_per_second: float = 1.4:
	set(value):
		decay_per_second = value
		if _n != null:
			_n.set(&"decay_per_second", value)

## How far the camera moves at full trauma, in metres.
var max_offset: float = 0.35:
	set(value):
		max_offset = value
		if _n != null:
			_n.set(&"max_offset", value)

## How far it rolls at full trauma, in radians.
var max_roll: float = 0.08:
	set(value):
		max_roll = value
		if _n != null:
			_n.set(&"max_roll", value)

## How quickly the noise is traversed. Higher is a sharper, faster shake.
var frequency: float = 22.0:
	set(value):
		frequency = value
		if _n != null:
			_n.set(&"frequency", value)

## The exponent trauma is raised to. 2 or 3; see the class description.
var exponent: float = 2.0:
	set(value):
		exponent = value
		if _n != null:
			_n.set(&"exponent", value)

## A multiplier a player controls, and which must be able to reach zero.
##
## [b]Not a nicety.[/b] Camera shake is one of the two or three commonest causes of
## simulator sickness, and a game with no way to turn it off is a game some people cannot
## play at all. It is a settings entry in [GSFxConfig] for that reason and the manager
## reads it on every frame rather than at start-up, so turning it off takes effect
## immediately rather than at the next map.
var scale: float = 1.0:
	set(value):
		scale = value
		if _n != null:
			_n.set(&"scale", value)


## Adds trauma. Clamped at 1, so a hundred explosions is not a hundred times the shake.
# native-twin: GSSimFxShake.add
func add(amount: float) -> void:
	if _n != null:
		_n.call(&"add", amount)  # perf-lint: allow dynamic_call the shake is native


## Adds trauma scaled by distance, which is what an explosion actually wants.
# native-twin: GSSimFxShake.add_at
func add_at(amount: float, distance: float, falloff_distance: float) -> void:
	if _n != null:
		_n.call(&"add_at", amount, distance, falloff_distance)  # perf-lint: allow dynamic_call the shake is native


# native-twin: GSSimFxShake.advance
func advance(delta: float) -> void:
	if _n != null:
		_n.call(&"advance", delta)  # perf-lint: allow dynamic_call the shake is native


# native-twin: GSSimFxShake.trauma
func trauma() -> float:
	return _n.call(&"trauma") if _n != null else 0.0  # perf-lint: allow dynamic_call the shake is native


# native-twin: GSSimFxShake.active
func active() -> bool:
	return _n != null and _n.call(&"active")  # perf-lint: allow dynamic_call the shake is native


## The displacement to add to a camera's position this frame.
# native-twin: GSSimFxShake.offset
func offset() -> Vector3:
	return _n.call(&"offset") if _n != null else Vector3.ZERO  # perf-lint: allow dynamic_call the shake is native


## The 2D displacement, for a [Camera2D] or any game whose world is a plane.
##
## The X and Y components of the same three-axis sample. Which two of the three are taken
## does not matter -- they come from three offsets into one noise field precisely so they
## are uncorrelated -- and naming them X and Y rather than X and Z keeps the answer in the
## axes a [Camera2D] actually has.
func offset_2d() -> Vector2:
	var o := offset()
	return Vector2(o.x, o.y)


## The roll to add, in radians.
# native-twin: GSSimFxShake.roll
func roll() -> float:
	return _n.call(&"roll") if _n != null else 0.0  # perf-lint: allow dynamic_call the shake is native


# native-twin: GSSimFxShake.reset
func reset() -> void:
	if _n != null:
		_n.call(&"reset")  # perf-lint: allow dynamic_call the shake is native


func describe_lines() -> PackedStringArray:
	return PackedStringArray([
		"shake: trauma %.3f, scale %.2f%s" % [
			trauma(), scale, "  (off)" if scale <= 0.0 else ""
		],
	])
