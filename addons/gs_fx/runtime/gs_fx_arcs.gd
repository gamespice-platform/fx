class_name GSFxArcs
extends Node3D
## Lightning: ribbons whose ends and kinks a shader re-rolls many times a second (no per-frame script), with a flickering light.
## [code]add_child(GSFxArcs.ball(1.2))[/code] is a crackling ball; [code]survivor.add_child(GSFxArcs.shock())[/code] crawls over a body.

const SEGMENTS := 18
static var _arc_shader: Shader = null
static var _core_shader: Shader = null
static var _strip: ArrayMesh = null

var _light: OmniLight3D = null


static func ball(radius: float = 1.0, bolts: int = 18) -> GSFxArcs:
	var fx := GSFxArcs.new()
	fx._bolts(bolts, false, radius, 0.0, 0.035 * radius + 0.012)
	var core := SphereMesh.new()
	core.radius = radius * 0.34
	core.height = radius * 0.68
	if _core_shader == null:
		_core_shader = Shader.new()
		_core_shader.code = CORE
	var material := ShaderMaterial.new()
	material.shader = _core_shader
	material.set_shader_parameter(&"noise", GSFxNoise.texture())
	core.material = material
	var node := MeshInstance3D.new()
	node.mesh = core
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.add_child(node)
	fx._lamp(Vector3.ZERO, radius * 5.0)
	return fx


## Arcs over a standing body of [param height]; add it at the character's feet.
static func shock(height: float = 1.8, radius: float = 0.4, bolts: int = 14) -> GSFxArcs:
	var fx := GSFxArcs.new()
	fx._bolts(bolts, true, radius * 1.1, height, 0.03)
	fx._lamp(Vector3(0.0, height * 0.6, 0.0), 5.0)
	return fx


## One bolt from the ball at [param from] to a victim at [param to] (world space), gone in [param seconds].
static func strike(parent: Node, from: Vector3, to: Vector3, seconds: float = 0.18) -> void:
	for width: float in [0.09, 0.025]:
		var colour := Color(0.35, 0.55, 1.0, 0.5) if width > 0.05 else Color(0.92, 0.96, 1.0)
		var points := PackedVector3Array()
		var side := (to - from).cross(Vector3.UP).normalized()
		points.append(from)
		for i in range(1, 6):
			var jitter := side * randf_range(-0.3, 0.3) + Vector3.UP * randf_range(-0.3, 0.3)
			points.append(from.lerp(to, i / 6.0) + jitter)
		points.append(to)
		for i in points.size() - 1:
			GSFxBeam.zap(parent, points[i], points[i + 1], colour, seconds, width)


func stop() -> void:
	queue_free()


func _bolts(count: int, body: bool, radius: float, height: float, width: float) -> void:
	if _arc_shader == null:
		_arc_shader = Shader.new()
		_arc_shader.code = ARC
	var material := ShaderMaterial.new()
	material.shader = _arc_shader
	material.set_shader_parameter(&"body", body)
	material.set_shader_parameter(&"radius", radius)
	material.set_shader_parameter(&"height", height)
	material.set_shader_parameter(&"width", width)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = _ribbon()
	mm.instance_count = count
	for i in count:
		mm.set_instance_transform(i, Transform3D.IDENTITY)
		mm.set_instance_custom_data(i, Color(float(i + 1) / float(count + 1), randf(), 0.0, 0.0))
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.material_override = material
	var reach := maxf(radius, height) * 2.0 + 0.5
	node.custom_aabb = AABB(Vector3.ONE * -reach, Vector3.ONE * reach * 2.0)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)


static func _ribbon() -> ArrayMesh:
	if _strip == null:
		var vertices := PackedVector3Array()
		var uvs := PackedVector2Array()
		for i in SEGMENTS + 1:
			for side in 2:
				vertices.append(Vector3(side * 2.0 - 1.0, 0.0, 0.0))
				uvs.append(Vector2(side, float(i) / SEGMENTS))
		var arrays := []  # perf-lint: allow all built once per effect
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		_strip = ArrayMesh.new()
		_strip.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLE_STRIP, arrays)
	return _strip


func _lamp(at: Vector3, reach: float) -> void:
	if not GSFxLightBudget.try_take(30.0):
		return
	_light = OmniLight3D.new()
	_light.light_color = Color(0.55, 0.7, 1.0)
	_light.omni_range = reach
	_light.position = at
	add_child(_light)


func _ready() -> void:
	if _light == null:
		return
	var flicker := _light.create_tween().set_loops()
	for energy: float in [4.0, 0.6, 2.8, 1.0, 5.0, 0.4, 1.8]:
		flicker.tween_property(_light, "light_energy", energy, 0.045)


const ARC := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform bool body = false;
uniform float radius = 1.0;
uniform float height = 1.8;
uniform float width = 0.03;
varying flat float alive;

float hash(float n) {
	return fract(sin(n * 91.3458) * 47453.5453);
}

vec3 on_shape(float n) {
	float angle = hash(n) * 6.28318;
	float z = hash(n + 1.7) * 2.0 - 1.0;
	float ring = sqrt(1.0 - z * z);
	if (body) {
		return vec3(cos(angle) * radius, hash(n + 3.1) * height, sin(angle) * radius);
	}
	return vec3(cos(angle) * ring, z, sin(angle) * ring) * radius * (0.6 + 0.4 * hash(n + 5.0));
}

void vertex() {
	float roll = floor(TIME * 16.0 + INSTANCE_CUSTOM.y * 8.0);
	float n = INSTANCE_CUSTOM.x * 173.0 + roll * 1.31;
	vec3 a = body ? on_shape(n) : vec3(0.0);
	vec3 b = on_shape(n + 11.0);
	if (body) {
		float turn = atan(a.z, a.x) + (hash(n + 8.0) - 0.5) * 2.2;
		b = vec3(cos(turn) * radius, 0.0, sin(turn) * radius);
		b.y = clamp(a.y + (hash(n + 4.0) - 0.5) * 0.9, 0.0, height);
	}
	float t = UV.y;
	vec3 dir = normalize(b - a + vec3(0.0001));
	float kink = floor(t * 9.0);
	float blend = fract(t * 9.0);
	vec3 j0 = vec3(hash(n + kink), hash(n + kink + 31.0), hash(n + kink + 57.0)) - 0.5;
	vec3 j1 = vec3(hash(n + kink + 1.0), hash(n + kink + 32.0), hash(n + kink + 58.0)) - 0.5;
	float span = distance(a, b);
	vec3 p = mix(a, b, t) + mix(j0, j1, blend) * span * 0.34 * sin(t * 3.14159);
	if (body) {
		p.xz *= max(1.0, radius / max(length(p.xz), 0.001));
	}
	vec3 eye = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
	vec3 side = normalize(cross(dir, eye - p));
	VERTEX = p + side * VERTEX.x * width * (1.0 - t * 0.6);
	alive = step(0.25, hash(n + 77.0));
}

void fragment() {
	float core = 1.0 - abs(UV.x - 0.5) * 2.0;
	ALBEDO = mix(vec3(0.18, 0.34, 1.0), vec3(0.95, 0.98, 1.0), smoothstep(0.45, 0.85, core)) * 1.6;
	ALPHA = core * alive;
}
"""

const CORE := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, shadows_disabled;

uniform sampler2D noise : repeat_enable, filter_linear_mipmap;

void fragment() {
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float n = texture(noise, UV * vec2(3.0, 2.0) + vec2(TIME * 0.7, -TIME * 0.45)).r;
	float m = texture(noise, UV * vec2(5.0, 3.0) - vec2(TIME * 0.9, TIME * 0.3)).r;
	float vein = 1.0 - smoothstep(0.0, 0.09, abs(n - m));
	ALBEDO = vec3(0.25, 0.45, 1.0) * pow(1.0 - facing, 2.0) * 2.0 + vec3(0.9, 0.95, 1.0) * vein + vec3(0.15, 0.25, 0.7) * facing;
	ALPHA = 0.9;
}
"""
