class_name GSFxScreenTunnel
extends CanvasLayer
## Mild adrenaline tunnel vision: the rim dims, smears and loses colour with a slow heartbeat; the middle stays untouched.

var _material: ShaderMaterial = null
var _rect: ColorRect = null
var _tween: Tween = null


func _init() -> void:
	layer = 88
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


## Eases to [param amount] (0..1, 0 is off) over [param fade] seconds and stays there.
func set_rush(amount: float, fade: float = 1.5) -> void:
	if not is_inside_tree():
		return
	if _tween != null:
		_tween.kill()
	_tween = create_tween()
	if amount > 0.0:
		_rect.visible = true
	_tween.tween_property(_material, "shader_parameter/amount", clampf(amount, 0.0, 1.0), fade)
	if amount <= 0.0:
		_tween.tween_callback(_rect.hide)


const SHADER := """
shader_type canvas_item;

uniform sampler2D screen : hint_screen_texture, filter_linear, repeat_disable;
uniform float amount = 0.0;

void fragment() {
	vec2 from = SCREEN_UV - 0.5;
	float beat = fract(TIME * 1.55);
	float pulse = exp(-beat * 14.0) + 0.6 * exp(-abs(beat - 0.24) * 18.0);
	float rim = smoothstep(0.26 - 0.03 * pulse * amount, 0.72, length(from));
	vec3 colour = vec3(0.0);
	for (int i = 0; i < 5; i++) {
		colour += textureLod(screen, 0.5 + from * (1.0 - float(i) * 0.012 * rim * amount), 0.0).rgb;
	}
	colour /= 5.0;
	float grey = dot(colour, vec3(0.299, 0.587, 0.114));
	colour = mix(colour, vec3(grey), rim * amount * 0.5);
	colour *= 1.0 - rim * amount * (0.55 + 0.12 * pulse);
	colour.r += rim * amount * pulse * 0.04;
	COLOR = vec4(colour, 1.0);
}
"""
