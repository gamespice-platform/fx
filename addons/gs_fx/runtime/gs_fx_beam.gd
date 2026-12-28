class_name GSFxBeam
extends Node3D

## A straight energy beam between two points: a thin glowing cylinder that shimmers and fades.
## One-shot ([method zap]) frees itself; a held beam ([method hold]) is kept alive by calling
## [method set_ends] every frame and fades once the caller stops.

var colour: Color = Color(0.45, 0.8, 1.0):
	set(value):
		colour = value
		if _tube != null:
			_tube.set(&"colour", value)
var width: float = 0.08:
	set(value):
		width = value
		if _tube != null:
			_tube.set(&"width", value)
var lifetime: float = 0.25:
	set(value):
		lifetime = value
		if _tube != null:
			_tube.set(&"lifetime", value)

## The native tube under this node; it fades, hides or frees the beam by itself.
var _tube: MeshInstance3D = null
var _held: bool = false


## One short flash from [param from] to [param to], added under [param parent].
static func zap(parent: Node, from: Vector3, to: Vector3, p_colour: Color = Color(0.45, 0.8, 1.0),
		seconds: float = 0.25, p_width: float = 0.08) -> GSFxBeam:
	var beam := GSFxBeam.new()
	beam.colour = p_colour
	beam.lifetime = seconds
	beam.width = p_width
	parent.add_child(beam)
	beam.set_ends(from, to)
	return beam


## A beam to keep alive by calling [method set_ends] each frame.
static func hold(parent: Node, p_colour: Color = Color(0.45, 0.8, 1.0), p_width: float = 0.1) -> GSFxBeam:
	var beam := GSFxBeam.new()
	beam.colour = p_colour
	beam.width = p_width
	beam._held = true
	parent.add_child(beam)
	return beam


func _ready() -> void:
	top_level = true
	visible = false
	if not ClassDB.class_exists(&"GSSimFxBeam"):
		GSLog.warn("fx", "beams are not drawn", {"missing": "GSSimFxBeam"})
		return
	_tube = ClassDB.instantiate(&"GSSimFxBeam")
	_tube.set(&"colour", colour)
	_tube.set(&"width", width)
	_tube.set(&"lifetime", lifetime)
	_tube.set(&"held", _held)
	add_child(_tube)


## Places the beam; a zero-length one hides it.
# native-twin: GSSimFxBeam.set_ends
func set_ends(from: Vector3, to: Vector3) -> void:
	if _tube != null:
		_tube.call(&"set_ends", from, to)  # perf-lint: allow dynamic_call the beam is native
