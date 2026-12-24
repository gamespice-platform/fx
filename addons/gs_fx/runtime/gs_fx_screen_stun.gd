class_name GSFxScreenStun
extends CanvasLayer
## A flashbang that stuns instead of painting the screen white: a short burned-out bloom, then a blurred, doubled, swaying,
## colourless view with a dark rim that clears over a few seconds. `stun()` is the whole API.

var _material: ShaderMaterial = null
var _rect: ColorRect = null
var _tween: Tween = null

## Caps the initial white, 0 for no flash at all (accessibility; a game hands in `GSFxConfig.flash_cap`).
var flash_cap := 0.85


func _init() -> void:
	layer = 89
	var shader := Shader.new()
	shader.code = SHADER
	_material = ShaderMaterial.new()
	_material.shader = shader
	_rect = ColorRect.new()
	_rect.material = _material
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.visible = false
	add_child(_rect)


## [param strength] 0..1 (how squarely they looked), [param seconds] until it has fully worn off.
func stun(strength: float = 1.0, seconds: float = 4.0) -> void:
	if not is_inside_tree() or strength <= 0.0 or seconds <= 0.0:
		return
	if _tween != null:
		_tween.kill()
	var peak := clampf(strength, 0.0, 1.0)
	_rect.visible = true
	_material.set_shader_parameter(&"amount", peak)
	_material.set_shader_parameter(&"flash", minf(peak, flash_cap))
	_tween = create_tween().set_parallel()
	_tween.tween_property(_material, "shader_parameter/flash", 0.0, minf(seconds * 0.3, 1.2)).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_material, "shader_parameter/amount", 0.0, seconds).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	_tween.chain().tween_callback(_rect.hide)


func clear() -> void:
	if _tween != null:
		_tween.kill()
	_rect.visible = false


const SHADER := """
shader_type canvas_item;

uniform sampler2D screen : hint_screen_texture, filter_linear, repeat_disable;
uniform float amount = 0.0;
uniform float flash = 0.0;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 sway = vec2(sin(TIME * 2.1), cos(TIME * 1.6)) * 0.016 * amount;
	vec2 ghost = vec2(sin(TIME * 1.3) * 0.045 + 0.02, sin(TIME * 0.9) * 0.02) * amount;
	vec2 zoom = (uv - 0.5) * (1.0 - 0.04 * amount * (0.5 + 0.5 * sin(TIME * 3.0))) + 0.5 + sway;
	float spread = 0.012 * amount;
	vec3 sum = vec3(0.0);
	for (int i = 0; i < 6; i++) {
		float a = float(i) * 1.0472;
		vec2 off = vec2(cos(a), sin(a)) * spread;
		sum += textureLod(screen, zoom + off, 0.0).rgb;
		sum += textureLod(screen, zoom + ghost + off * 0.5, 0.0).rgb;
	}
	vec3 colour = sum / 12.0;
	float grey = dot(colour, vec3(0.299, 0.587, 0.114));
	colour = mix(colour, vec3(grey), amount * 0.7);
	float rim = smoothstep(0.18, 0.75, distance(uv, vec2(0.5)));
	colour *= 1.0 - rim * amount * 0.8;
	colour += vec3(grey) * flash * 1.4;
	colour = mix(colour, vec3(0.93, 0.93, 0.9), flash * flash * 0.75);
	COLOR = vec4(colour, 1.0);
}
"""
