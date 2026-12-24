class_name GSFxSurface
extends Node3D
## A round pool lying on the floor: bubbling acid or walkable lava, drawn by one shader on one disc, with rising bubbles and fumes.
## [code]add_child(GSFxSurface.lava(5.0))[/code], end with [method drain]. Visual only; no collision.

static var _shaders: Dictionary[StringName, Shader] = {}

var _material: ShaderMaterial = null
var _emitters: Array[CPUParticles3D] = []


static func acid(radius: float) -> GSFxSurface:
	var pool := GSFxSurface.new()
	pool._disc(&"acid", ACID, radius)
	pool._rise(radius, int(radius * radius * 3.0), 0.8, 0.1, Color(0.6, 1.0, 0.25, 0.8), true, 0.35)
	pool._rise(radius, int(radius * 6.0), 2.4, 0.9, Color(0.32, 0.45, 0.14, 0.3), false, 0.5)
	return pool


static func lava(radius: float) -> GSFxSurface:
	var pool := GSFxSurface.new()
	pool._disc(&"lava", LAVA, radius)
	pool._rise(radius, int(radius * radius * 1.5), 1.6, 0.07, Color(1.0, 0.55, 0.12, 1.0), true, 1.4)
	pool._rise(radius, int(radius * 4.0), 2.8, 1.3, Color(0.08, 0.05, 0.04, 0.25), false, 0.7)
	return pool


func drain(seconds: float = 1.0) -> void:
	if not is_inside_tree():
		queue_free()
		return
	for emitter in _emitters:
		emitter.emitting = false
	var tween := create_tween()
	tween.tween_property(_material, "shader_parameter/fade", 0.0, seconds)
	tween.tween_interval(2.0)
	tween.tween_callback(queue_free)


func _disc(id: StringName, code: String, radius: float) -> void:
	var shader: Shader = _shaders.get(id)
	if shader == null:
		shader = Shader.new()
		shader.code = code
		_shaders[id] = shader
	_material = ShaderMaterial.new()
	_material.shader = shader
	_material.set_shader_parameter(&"noise", GSFxNoise.texture())
	_material.set_shader_parameter(&"radius", radius)
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * radius * 2.0
	plane.material = _material
	var node := MeshInstance3D.new()
	node.mesh = plane
	node.position.y = 0.03
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)


func _rise(radius: float, amount: int, life: float, size: float, colour: Color, additive: bool, speed: float) -> void:
	var p := CPUParticles3D.new()
	p.amount = clampi(int(amount * GSFxFire.density), 2, 160)
	p.lifetime = life
	p.preprocess = life
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(radius * 0.7, 0.02, radius * 0.7)
	p.direction = Vector3.UP
	p.spread = 25.0
	p.gravity = Vector3.ZERO
	p.initial_velocity_min = speed * 0.3
	p.initial_velocity_max = speed
	p.scale_amount_min = 0.4
	p.scale_amount_max = 1.4
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1, 1, 1, 0))
	ramp.add_point(0.25, Color(1, 1, 1, 1))
	ramp.set_color(ramp.get_point_count() - 1, Color(1, 1, 1, 0))
	p.color_ramp = ramp
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * size
	quad.material = GSFxSoftSprite.material(colour, additive)
	p.mesh = quad
	p.position.y = 0.1
	add_child(p)
	_emitters.append(p)


const ACID := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, shadows_disabled;

uniform sampler2D noise : repeat_enable, filter_linear_mipmap;
uniform float radius = 3.0;
uniform float fade = 1.0;
varying vec3 local;

void vertex() {
	local = VERTEX;
}

void fragment() {
	vec2 p = local.xz;
	float a = texture(noise, p * 0.17 + vec2(TIME * 0.025, -TIME * 0.018)).r;
	float b = texture(noise, p * 0.43 + vec2(-TIME * 0.04, TIME * 0.033) + a * 0.3).r;
	float edge = radius * (0.82 + 0.3 * texture(noise, p * 0.23).r);
	float inside = 1.0 - smoothstep(edge - 0.35, edge, length(p));
	float pop = smoothstep(0.62, 0.72, b) * (1.0 - smoothstep(0.72, 0.8, b));
	float foam = smoothstep(edge - 0.6, edge - 0.25, length(p)) * smoothstep(0.35, 0.65, b);
	ALBEDO = mix(vec3(0.03, 0.09, 0.0), vec3(0.22, 0.45, 0.02), smoothstep(0.35, 0.7, a));
	EMISSION = vec3(0.35, 0.85, 0.04) * (pop * 1.6 + foam * 0.9 + smoothstep(0.55, 0.85, a) * 0.35);
	ROUGHNESS = 0.08;
	SPECULAR = 0.8;
	ALPHA = inside * 0.9 * fade;
}
"""

const LAVA := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, shadows_disabled;

uniform sampler2D noise : repeat_enable, filter_linear_mipmap;
uniform float radius = 5.0;
uniform float fade = 1.0;
varying vec3 local;

void vertex() {
	local = VERTEX;
}

void fragment() {
	vec2 p = local.xz;
	vec2 flow = vec2(texture(noise, p * 0.09 + TIME * 0.012).r, texture(noise, p * 0.09 + 0.5 - TIME * 0.009).r) - 0.5;
	float crust = texture(noise, p * 0.21 + flow * 0.45 + vec2(TIME * 0.008, 0.0)).r;
	float fine = texture(noise, p * 0.66 + flow * 0.3).r;
	float crack = 1.0 - smoothstep(0.015, 0.11, abs(crust - 0.5 + (fine - 0.5) * 0.12));
	float molten = max(crack, smoothstep(0.62, 0.78, crust));
	float pulse = 0.85 + 0.15 * sin(TIME * 1.7 + crust * 20.0);
	float edge = radius * (0.9 + 0.18 * texture(noise, p * 0.19).r);
	float inside = 1.0 - smoothstep(edge - 0.3, edge, length(p));
	vec3 rock = vec3(0.05, 0.018, 0.012) + vec3(0.12, 0.02, 0.0) * fine;
	vec3 melt = mix(vec3(0.85, 0.12, 0.0), vec3(1.0, 0.54, 0.12), smoothstep(0.3, 0.8, molten * pulse));
	melt = mix(melt, vec3(1.0, 0.86, 0.45), smoothstep(0.86, 1.0, crack * fine * 1.7));
	ALBEDO = mix(rock, melt * 1.35, molten * pulse);
	ALPHA = inside * fade;
}
"""
