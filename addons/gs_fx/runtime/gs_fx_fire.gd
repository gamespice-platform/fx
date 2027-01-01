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
# hot-script: rules runs once per effect. Per-tick work here: WRITE IT IN RUST.
static func area(radius: float, height: float = 2.1) -> GSFxFire:
	return GSSimFxBody.area(radius, height) as GSFxFire


## A wall of fire from [param from] to [param to] (the node sits at [param from]; give both in the parent's space).
static func line(from: Vector3, to: Vector3, height: float = 2.1, width: float = 0.9) -> GSFxFire:
	return GSSimFxBody.line(from, to, height, width) as GSFxFire


## A body on fire: flames climbing a capsule of [param height] and [param radius]. Add it at a character's feet.
static func engulf(height: float = 1.8, radius: float = 0.38) -> GSFxFire:
	return GSSimFxBody.engulf(height, radius) as GSFxFire


## Flame and smoke left behind a moving thing (a meteor, a thrown bottle); [param size] is the thing's radius in metres.
static func trail(size: float = 0.6) -> GSFxFire:
	return GSSimFxBody.trail(size) as GSFxFire


## Burns for [param seconds] from now and then goes out. Call once the node is in the tree.
func burn_for(seconds: float) -> GSFxFire:
	var timer := create_tween()
	timer.tween_interval(maxf(seconds - 0.8, 0.0))
	timer.tween_callback(put_out.bind(0.8))  # perf-lint: allow all built once per effect
	return self


## Flames sink over [param seconds], nothing new is emitted, and the node frees itself once the smoke is gone.
func put_out(seconds: float = 0.6) -> void:
	GSSimFxBody.put_out(self, seconds)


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
