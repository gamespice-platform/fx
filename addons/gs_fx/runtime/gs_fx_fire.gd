class_name GSFxFire
extends Node3D
## Fire: flame tongues placed once in a MultiMesh and animated wholly by a shader (no per-frame script), with embers, smoke
## and a flickering light. Works under Compatibility and web. Visual only: it never damages anything.
##
## [code]add_child(GSFxFire.area(5.0))[/code], [code]GSFxFire.line(a, b)[/code], [code]avatar.add_child(GSFxFire.engulf())[/code],
## [code]rock.add_child(GSFxFire.trail(1.0))[/code]; end any of them with [method put_out] or [method burn_for].

## Scales every flame, ember and smoke count; a low-end client lowers it before building.
static var density := 1.0
static var _shader: Shader = null

var _material: ShaderMaterial = null
var _light: OmniLight3D = null
var _emitters: Array[CPUParticles3D] = []
var _out := false


## A burning patch of [param radius] metres; [param height] is slightly taller than a standing survivor by default.
static func area(radius: float, height: float = 2.1) -> GSFxFire:
	var fire := GSFxFire.new()
	var rng := _rng(radius)
	var count := maxi(8, int(clampf(radius * radius * 12.0, 24.0, 320.0) * density))
	var at: Array[Vector3] = []  # perf-lint: allow all built once per effect
	var size: Array[Vector2] = []  # perf-lint: allow all built once per effect
	for i in count:
		var angle := rng.randf() * TAU
		var far := sqrt(rng.randf()) * radius
		at.append(Vector3(cos(angle) * far, 0.0, sin(angle) * far))
		var tall := height * rng.randf_range(0.6, 1.0) * lerpf(1.1, 0.7, far / maxf(radius, 0.01))
		size.append(Vector2(tall * rng.randf_range(0.55, 0.8), tall))
	fire._flames(at, size, AABB(Vector3(-radius - 1.0, -0.5, -radius - 1.0), Vector3(radius * 2.0 + 2.0, height + 2.0, radius * 2.0 + 2.0)))
	fire._ambient(Vector3(radius * 0.8, 0.1, radius * 0.8), height, clampf(radius / 3.0, 0.5, 2.5))
	fire._lamp(Vector3(0.0, height * 0.6, 0.0), radius + 4.0)
	return fire


## A wall of fire from [param from] to [param to] (the node sits at [param from]; give both in the parent's space).
static func line(from: Vector3, to: Vector3, height: float = 2.1, width: float = 0.9) -> GSFxFire:
	var fire := GSFxFire.new()
	fire.position = from
	var run := to - from
	var length := run.length()
	var side := run.cross(Vector3.UP).normalized()
	var rng := _rng(length)
	var count := maxi(6, int(clampf(length * width * 9.0, 8.0, 320.0) * density))
	var at: Array[Vector3] = []  # perf-lint: allow all built once per effect
	var size: Array[Vector2] = []  # perf-lint: allow all built once per effect
	for i in count:
		var along := (float(i) + rng.randf()) / float(count)
		at.append(run * along + side * rng.randf_range(-0.5, 0.5) * width)
		var tall := height * rng.randf_range(0.5, 1.0)
		size.append(Vector2(tall * rng.randf_range(0.4, 0.65), tall))
	var box := AABB(Vector3.ZERO, Vector3.ZERO).expand(run).grow(width + height)
	fire._flames(at, size, box)
	for step in clampi(int(length / 4.0) + 1, 1, 6):
		var mid := run * ((step + 0.5) / float(clampi(int(length / 4.0) + 1, 1, 6)))
		fire._ambient(Vector3(2.0, 0.1, width), height, 0.8, mid)
	fire._lamp(run * 0.5 + Vector3.UP * height * 0.6, minf(length * 0.5 + 4.0, 16.0))
	return fire


## A body on fire: flames climbing a capsule of [param height] and [param radius]. Add it at a character's feet.
static func engulf(height: float = 1.8, radius: float = 0.38) -> GSFxFire:
	var fire := GSFxFire.new()
	var rng := _rng(height)
	var count := maxi(8, int(52.0 * density))
	var at: Array[Vector3] = []  # perf-lint: allow all built once per effect
	var size: Array[Vector2] = []  # perf-lint: allow all built once per effect
	for i in count:
		var angle := rng.randf() * TAU
		var y := (float(i) / float(count)) * height * 0.82
		at.append(Vector3(cos(angle) * radius * 1.05, y, sin(angle) * radius * 1.05))
		var tall := rng.randf_range(0.35, 0.7)
		size.append(Vector2(tall * 0.55, tall))
	fire._flames(at, size, AABB(Vector3(-1.5, -0.5, -1.5), Vector3(3.0, height + 2.0, 3.0)))
	fire._ambient(Vector3(radius, height * 0.4, radius), height, 0.35, Vector3.UP * height * 0.4)
	fire._lamp(Vector3(0.0, height * 0.6, 0.0), 4.0)
	return fire


## Flame and smoke left behind a moving thing (a meteor, a thrown bottle); [param size] is the thing's radius in metres.
static func trail(size: float = 0.6) -> GSFxFire:
	var fire := GSFxFire.new()
	var flame := fire._particles(int(48 * density), 0.45, Color(1.0, 0.55, 0.14, 0.95), true, size * 1.6)
	flame.local_coords = false
	(flame.mesh as QuadMesh).material.render_priority = 1
	flame.emission_sphere_radius = size * 0.7
	flame.gravity = Vector3(0.0, 1.5, 0.0)
	flame.initial_velocity_max = 1.0
	flame.scale_amount_curve = _shrink()
	var smoke := fire._particles(int(36 * density), 1.8, Color(0.07, 0.06, 0.055, 0.6), false, size * 2.4)
	smoke.local_coords = false
	smoke.emission_sphere_radius = size * 0.6
	smoke.gravity = Vector3(0.0, 0.8, 0.0)
	fire._lamp(Vector3.ZERO, 5.0 + size * 4.0)
	return fire


## Burns for [param seconds] from now and then goes out. Call once the node is in the tree.
func burn_for(seconds: float) -> GSFxFire:
	var timer := create_tween()
	timer.tween_interval(maxf(seconds - 0.8, 0.0))
	timer.tween_callback(put_out.bind(0.8))  # perf-lint: allow all built once per effect
	return self


## Flames sink over [param seconds], nothing new is emitted, and the node frees itself once the smoke is gone.
func put_out(seconds: float = 0.6) -> void:
	if _out:
		return
	_out = true
	if not is_inside_tree():
		queue_free()
		return
	for emitter in _emitters:
		emitter.emitting = false
	var tween := create_tween().set_parallel()
	if _material != null:
		tween.tween_property(_material, "shader_parameter/fade", 0.0, seconds)
	if _light != null:
		tween.tween_property(_light, "light_energy", 0.0, seconds)
	tween.chain().tween_interval(2.0)
	tween.chain().tween_callback(queue_free)


static func _rng(salt: float) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(salt) + 31
	return rng


static func _shrink() -> Curve:
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 1.0))
	curve.add_point(Vector2(1.0, 0.1))
	return curve


func _flames(at: Array[Vector3], size: Array[Vector2], bounds: AABB) -> void:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	_material = ShaderMaterial.new()
	_material.shader = _shader
	_material.set_shader_parameter(&"noise", GSFxNoise.texture())
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	quad.center_offset = Vector3(0.0, 0.5, 0.0)
	quad.material = _material
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = quad
	mm.instance_count = at.size()
	var rng := _rng(float(at.size()))
	for i in at.size():
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, at[i]))
		mm.set_instance_custom_data(i, Color(rng.randf(), size[i].x, size[i].y, rng.randf()))
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.custom_aabb = bounds
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)


func _ambient(extents: Vector3, height: float, amount: float, at: Vector3 = Vector3.ZERO) -> void:
	var embers := _particles(int(30 * amount * density), 1.6, Color(1.0, 0.62, 0.2, 1.0), true, 0.05)
	embers.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	embers.emission_box_extents = extents
	embers.position = at + Vector3.UP * 0.3
	embers.gravity = Vector3(0.0, 1.4, 0.0)
	embers.spread = 35.0
	embers.initial_velocity_min = 0.6
	embers.initial_velocity_max = 2.2
	var smoke := _particles(int(16 * amount * density), 2.6, Color(0.05, 0.045, 0.04, 0.42), false, 1.1)
	smoke.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	smoke.emission_box_extents = extents
	smoke.position = at + Vector3.UP * height * 0.8
	smoke.gravity = Vector3(0.0, 0.9, 0.0)
	smoke.initial_velocity_max = 0.8


func _particles(amount: int, life: float, colour: Color, additive: bool, size: float) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = maxi(amount, 2)
	p.lifetime = life
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.direction = Vector3.UP
	p.gravity = Vector3.ZERO
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.3
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1, 1, 1, 0))
	ramp.add_point(0.15, Color(1, 1, 1, 1))
	ramp.set_color(ramp.get_point_count() - 1, Color(1, 1, 1, 0))
	p.color_ramp = ramp
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * size
	quad.material = GSFxSoftSprite.material(colour, additive)
	p.mesh = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	_emitters.append(p)
	return p


func _lamp(at: Vector3, reach: float) -> void:
	if not GSFxLightBudget.try_take(30.0):
		return
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.5, 0.16)
	_light.omni_range = reach
	_light.light_energy = 2.6
	_light.position = at
	add_child(_light)


func _ready() -> void:
	if _light == null:
		return
	var flicker := _light.create_tween().set_loops()
	for energy: float in [3.3, 2.1, 2.9, 1.9, 3.0, 2.4]:
		flicker.tween_property(_light, "light_energy", energy, 0.07 + energy * 0.012)


const SHADER := """
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform sampler2D noise : repeat_enable, filter_linear_mipmap;
uniform float fade = 1.0;

varying flat float seed;
varying flat float gain;

void vertex() {
	seed = INSTANCE_CUSTOM.x;
	float wide = INSTANCE_CUSTOM.y;
	float tall = INSTANCE_CUSTOM.z * 1.45 * (0.35 + 0.65 * fade);
	float gust = texture(noise, vec2(TIME * 0.11 + seed, seed * 7.0)).r;
	tall *= 0.75 + 0.5 * gust;
	gain = 0.8 + 0.4 * INSTANCE_CUSTOM.w;
	vec3 right = normalize(cross(vec3(0.0, 1.0, 0.0), INV_VIEW_MATRIX[2].xyz));
	vec3 fwd = cross(right, vec3(0.0, 1.0, 0.0));
	VERTEX = vec3(VERTEX.x * wide, VERTEX.y * tall, 0.0);
	VERTEX.x += sin(TIME * 2.3 + seed * 40.0 + UV.y) * 0.12 * wide * (1.0 - UV.y);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(vec4(right, 0.0), vec4(0.0, 1.0, 0.0, 0.0), vec4(fwd, 0.0), MODEL_MATRIX[3]);
}

void fragment() {
	float up = 1.0 - UV.y;
	vec2 uv = vec2(UV.x * 0.55 + seed, UV.y * 0.6 + TIME * (0.9 + seed * 0.4));
	float a = texture(noise, uv).r;
	float b = texture(noise, uv * 2.1 + vec2(0.37, TIME * 0.7)).r;
	float warp = (a - 0.5) * 0.75 * up;
	float side = abs(UV.x - 0.5 + warp) * 2.0;
	float body = (1.0 - smoothstep(0.15, 0.95, side + up * up * 0.85)) * smoothstep(0.0, 0.12, up + 0.02);
	float tongue = body * smoothstep(up * 0.62, up * 0.62 + 0.35, b * 0.75 + a * 0.45);
	float heat = clamp(tongue * (1.18 - up) * gain, 0.0, 1.0);
	vec3 colour = mix(vec3(0.35, 0.02, 0.0), vec3(1.0, 0.25, 0.01), smoothstep(0.05, 0.4, heat));
	colour = mix(colour, vec3(1.0, 0.62, 0.08), smoothstep(0.4, 0.7, heat));
	colour = mix(colour, vec3(1.0, 0.93, 0.62), smoothstep(0.84, 1.1, heat));
	float alpha = smoothstep(0.02, 0.3, tongue) * fade;
	ALBEDO = colour * alpha * 1.1;
	ALPHA = alpha * 0.6;
}
"""
