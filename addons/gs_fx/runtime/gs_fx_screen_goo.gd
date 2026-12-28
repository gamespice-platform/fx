class_name GSFxScreenGoo
extends CanvasLayer

## A full-screen goo, ink or oil overlay that blinds the viewer more as its amount rises.
## Fed by [method set_status] (a stacking status's count and time left) or [method apply] directly.
## One procedural canvas shader, no textures or screen read, so it is cheap on phones and browsers; it only draws.

const SHADER_CODE := """
shader_type canvas_item;
uniform float amount : hint_range(0.0, 1.0) = 0.0;
uniform vec4 goo_color : source_color = vec4(0.02, 0.02, 0.03, 1.0);
uniform float time_s = 0.0;

void fragment() {
	vec2 uv = UV;
	vec2 c = uv - vec2(0.5);
	// Creeps in from the edges, ragged and drifting, then closes over the middle.
	float edge = length(c * vec2(1.0, 1.25)) * 1.4;
	float rag = sin(uv.x * 23.0 + time_s * 0.8) * 0.045 + sin(uv.y * 17.0 - time_s * 0.6 + uv.x * 5.0) * 0.04
		+ sin((uv.x + uv.y) * 41.0 + time_s * 1.3) * 0.02;
	// Drips run down from the top.
	float drip = max(0.0, sin(uv.x * 37.0) * 0.5 + sin(uv.x * 11.0 + 2.0) * 0.5) * (1.0 - uv.y) * 0.25;
	float reach = edge + rag + drip * amount;
	float cover = smoothstep(1.15 - amount * 1.35, 1.25 - amount * 1.35 + 0.18, reach);
	COLOR = vec4(goo_color.rgb, cover * min(1.0, amount * 6.0));
}
"""

## Emitted when the overlay's amount crosses from nothing to something and back.
signal active_changed(active: bool)

## Most that all applications together may reach (1 is a full blackout).
@export_range(0.0, 1.0) var max_amount: float = 1.0
## Amount each status stack adds in [method set_status].
@export_range(0.0, 1.0) var per_stack_amount: float = 0.4
## Seconds the status path takes to reach its amount, and to leave once under [member status_fade_out] left.
@export var status_fade_in: float = 0.25
@export var status_fade_out: float = 1.0
@export var goo_color: Color = Color(0.02, 0.02, 0.03, 1.0):
	set(value):
		goo_color = value
		if _material != null:
			_material.set_shader_parameter("goo_color", value)

var _material: ShaderMaterial = null
var _rect: ColorRect = null
## The amounts (GameSpice Sim's GSSimFxGoo). Null without the library: the screen stays clear.
var _native: RefCounted = GSNativeHooks.make(&"GSSimFxGoo", "goo never covers the screen")


func _init() -> void:
	layer = 90
	_rect = ColorRect.new()
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	var shader := Shader.new()
	shader.code = SHADER_CODE
	_material = ShaderMaterial.new()
	_material.shader = shader
	_rect.material = _material
	_rect.visible = false
	add_child(_rect)
	set_process(false)


func _process(delta: float) -> void:
	advance(delta)


## One application of goo: rises over [param fade_in], holds, falls over [param fade_out] by [param seconds] after it started.
## Applications add together up to [member max_amount].
# native-twin: GSSimFxGoo.apply
func apply(amount: float, seconds: float, fade_in: float = 0.2, fade_out: float = 0.8) -> void:
	if _native != null:
		_native.call(&"apply", amount, seconds, fade_in, fade_out)  # perf-lint: allow dynamic_call optional native class, one call a hit
		set_process(true)


## The status path: [param stacks] applications on the victim and [param seconds_left] on the newest.
# native-twin: GSSimFxGoo.set_status
func set_status(stacks: int, seconds_left: float) -> void:
	if _native != null:
		_native.call(&"set_status", stacks, seconds_left, per_stack_amount, max_amount, status_fade_out)  # perf-lint: allow dynamic_call optional native class, one call a frame at most
		set_process(true)


## Removes everything at once.
func clear() -> void:
	if _native != null:
		_native.call(&"clear")  # perf-lint: allow dynamic_call optional native class, once a clear
	advance(0.0)


## Total amount now, 0 to [member max_amount].
func amount() -> float:
	return _native.get(&"amount") if _native != null else 0.0


# native-twin: GSSimFxGoo.advance
func advance(delta: float) -> void:
	var said: int = _native.call(&"advance", _rect, _material, delta, max_amount, status_fade_in) if _native != null else 0  # perf-lint: allow dynamic_call optional native class, one call a frame while goo shows
	if said & 1:
		active_changed.emit(_native.get(&"active"))
	if said & 2 == 0:
		set_process(false)


func describe() -> Dictionary:
	return {"amount": amount(), "applications": _native.call(&"applications") if _native != null else 0, "status": _native.get(&"status") if _native != null else 0.0}  # perf-lint: allow dynamic_call tests and tools
