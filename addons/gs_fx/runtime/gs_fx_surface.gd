class_name GSFxSurface
extends Node3D
## A round pool lying on the floor: bubbling acid or walkable lava, drawn by one shader on one disc, with rising bubbles and fumes.
## [code]add_child(GSFxSurface.lava(5.0))[/code], end with [method drain]. Visual only; no collision.

static var _shaders: Dictionary[StringName, Shader] = {}

var _material: ShaderMaterial = null
var _emitters: Array[CPUParticles3D] = []


static func acid(radius: float) -> GSFxSurface:
	return GSSimFxBody.surface(radius, false) as GSFxSurface


static func lava(radius: float) -> GSFxSurface:
	return GSSimFxBody.surface(radius, true) as GSFxSurface


func drain(seconds: float = 1.0) -> void:
	GSSimFxBody.drain(self, seconds)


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
