class_name GSFxWeather
extends Node3D

## Snow or rain that falls inside boxes the mapper named, and nowhere else, drawn around the
## camera and nothing more.
##
## [b]A shader moves every flake; the CPU moves nothing.[/b] One [MultiMesh] of quads, each placed
## in the vertex shader from its instance id and a clock, wrapped into a box that follows the
## camera. There are no particle nodes, no per-frame transforms and no uniform that changes
## except the camera and the clock, which is what makes it cheap enough for the Compatibility
## renderer in a browser (no compute, no threads, no transform feedback).
##
## [b]Volumes and roofs.[/b] A flake that is not inside one of the document's boxes is collapsed
## in the vertex shader, and flakes fade out over the last metre of a volume rather than ending
## in a hard edge. A roof inside a volume is found by GameSpice Sim's [code]GSSimRoofMask[/code]: a
## height map of the static collision around the camera that the shader tests each flake against,
## baked natively in a time budget a physics tick and then free until the camera has moved far.
## Without that native class there is no mask and roofs do not stop anything; there is no script
## twin. The box around the camera is tested against the
## volumes on the CPU, only the boxes it overlaps (the nearest 32) reach the
## shader, and when it overlaps none the node hides and costs nothing.
##
## [b]Purely visual and client side.[/b] It reads no simulation state and writes none. On a
## dedicated server (no display) [method setup] keeps the document, draws nothing and says so
## in [method describe]; the question is asked of the display server, not the operating system.
##
## [codeblock]
## var w := GSFxWeather.new()
## add_child(w)
## var res := w.apply(map_document["weather"])     # a GSResult; a bad document leaves it off
## w.quality = GSFxWeather.Quality.HIGH           # a settings menu drives this
## w.audible_changed.connect(func(id, inside): ...) # fade the game's own rain sound
## # once a frame
## w.advance(delta, camera.global_position)
## [/codeblock]

const CHANNEL := "fx"
const ROOF_CLASS := &"GSSimRoofMask"

## What a game's settings drive. OFF draws nothing, LOW a third of the flakes, HIGH all of them.
enum Quality { OFF, LOW, HIGH }

## How much of a document's colour alpha a rain streak keeps.
const RAIN_ALPHA := 0.55

## Emitted when the camera moves into or out of a volume (or at once, for a document with none,
## when it is set up). [param sound] is the document's sound id, which the game maps to its own
## sound; gs-fx ships none.
signal audible_changed(sound: StringName, inside: bool)

## OFF, LOW or HIGH.
@export var quality: Quality = Quality.HIGH:
	set(value):
		quality = value
		_dirty = true

## Multiplies the document's density. A player's slider, 0 to 2.
@export_range(0.0, 2.0, 0.05) var density_scale: float = 1.0:
	set(value):
		density_scale = value
		_dirty = true

## Whether roofs stop the precipitation. Off draws it through them, as before API level 24.
@export var roof_mask: bool = true:
	set(value):
		roof_mask = value
		rebake_roofs()

## The physics layers that count as a roof. Moving bodies never do.
@export_flags_3d_physics var roof_layers: int = 1:
	set(value):
		roof_layers = value
		rebake_roofs()

## The side of one roof cell in metres.
@export_range(0.25, 4.0, 0.05, "or_greater") var roof_cell: float = 0.5:
	set(value):
		roof_cell = maxf(value, 0.05)
		rebake_roofs()

## Microseconds of a physics tick the mask's bake may take; 0 bakes it all at once.
@export var roof_budget_usec: int = 1000

## Whether the sound hook says "inside" right now.
var inside: bool = false

## The whole frame. Null without the library: no weather is drawn and its sound never says inside.
var _native: RefCounted = GSNativeHooks.make(&"GSSimFxWeather", "no weather is drawn")

var definition: GSFxWeatherDef = null

var _mmi: MultiMeshInstance3D = null
var _material: ShaderMaterial = null
var _render: bool = false
var _dirty: bool = true
var _clock: float = 0.0
var _gust := Vector3.ZERO
var _drift := Vector3.ZERO
var _flakes: int = 0
var _active: int = 0
var _box := Vector3(28, 18, 28)
var _last_viewer := Vector3(INF, INF, INF)
var _roofs: Object = null

const _SHADER := """
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, skip_vertex_transform, shadows_disabled;

uniform vec4 tint : source_color = vec4(1.0);
uniform float clock = 0.0;
uniform vec3 cam = vec3(0.0);
uniform vec3 box_size = vec3(28.0, 18.0, 28.0);
uniform vec3 fall = vec3(0.0, -1.6, 0.0);
uniform vec3 gust = vec3(0.0);
uniform vec3 drift = vec3(0.0);
uniform float flake_size = 0.07;
uniform float streak = 0.0;
uniform float sway = 0.0;
uniform int vol_count = 0;
uniform vec3 vol_min[32];
uniform vec3 vol_max[32];
uniform sampler2D roof_map : filter_nearest, repeat_disable;
uniform vec2 roof_origin = vec2(0.0);
uniform float roof_size = 0.0;

varying float a;
varying float above_roof;
varying float shape_seed;

float h(float n) { return fract(sin(n * 127.1) * 43758.5453); }

void vertex() {
	float id = float(INSTANCE_ID);
	vec3 seed = vec3(h(id + 1.0), h(id + 2.0), h(id + 3.0));
	vec3 vel = fall * (0.85 + 0.3 * h(id + 4.0));
	vec3 local = mod(seed * box_size + vel * clock + drift - cam + box_size * 0.5, box_size);
	vec3 w = cam - box_size * 0.5 + local;
	w.x += sin(clock * 1.3 + id) * sway;
	w.z += cos(clock * 1.1 + id * 1.7) * sway;

	// How far inside the nearest volume this flake is; a flake outside all of them is gone.
	float margin = 1.0e4;
	if (vol_count > 0) {
		margin = -1.0;
		for (int i = 0; i < 32; i++) {
			if (i >= vol_count) { break; }
			vec3 lo = w - vol_min[i];
			vec3 hi = vol_max[i] - w;
			margin = max(margin, min(min(min(lo.x, lo.y), min(lo.z, hi.x)), min(hi.y, hi.z)));
		}
	}
	vec2 c2 = (local.xz / box_size.xz - 0.5) * 2.0;
	float ring = 1.0 - smoothstep(0.7, 1.0, max(abs(c2.x), abs(c2.y)));
	float vert = clamp(min(local.y, box_size.y - local.y) / (box_size.y * 0.15), 0.0, 1.0);
	a = tint.a * clamp(margin, 0.0, 1.0) * ring * vert;

	// The roof over (or the floor under) this flake, from the height map.
	float roof = -1.0e9;
	vec2 ruv = roof_size > 0.0 ? (w.xz - roof_origin) / roof_size : vec2(-1.0);
	if (ruv.x >= 0.0 && ruv.y >= 0.0 && ruv.x < 1.0 && ruv.y < 1.0) {
		roof = textureLod(roof_map, ruv, 0.0).r;
	}

	vec3 c = (VIEW_MATRIX * vec4(w, 1.0)).xyz;
	vec3 offset;
	if (streak > 0.0) {
		// Width in pixels, not metres: a drop by the lens stays a hairline and a far one does
		// not flicker away. A streak widened past its real size is dimmed to match.
		float d = max(length(c), 0.001);
		float px = d * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
		float width = clamp(flake_size, px * 0.9, px * 1.4);
		a *= clamp(flake_size / width, 0.6, 1.0) * smoothstep(0.6, 4.0, d);
		vec3 dir = normalize((VIEW_MATRIX * vec4(normalize(fall + gust), 0.0)).xyz);
		vec3 side = normalize(cross(dir, c / d));
		offset = side * VERTEX.x * width + dir * VERTEX.y * min(streak, d * 0.12);
	} else {
		// Most flakes small and a few clumps, each turning as it falls. A flake is never under a
		// pixel and a half wide, or it would flicker; one widened that way is dimmed to match.
		float d = max(length(c), 0.001);
		float px = d * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
		float real = flake_size * mix(0.55, 1.8, h(id + 5.0) * h(id + 6.0));
		float width = max(real, px * 1.5);
		a *= clamp(real / width, 0.45, 1.0) * smoothstep(0.25, 1.2, d);
		float spin = clock * (h(id + 7.0) - 0.5) * 4.0 + id;
		vec2 p = VERTEX.xy * vec2(1.0, mix(0.45, 1.0, abs(sin(spin * 0.7))));
		offset = vec3(mat2(vec2(cos(spin), sin(spin)), vec2(-sin(spin), cos(spin))) * p * width, 0.0);
		shape_seed = h(id + 8.0) * 6.28318;
	}
	c += offset;
	above_roof = w.y + (INV_VIEW_MATRIX * vec4(offset, 0.0)).y - roof;
	VERTEX = a > 0.0 ? c : vec3(0.0);
}

void fragment() {
	if (above_roof < 0.0) {
		discard;
	}
	float m;
	if (streak > 0.0) {
		m = (1.0 - abs(UV.x * 2.0 - 1.0)) * sin(UV.y * 3.14159);
	} else {
		// A ragged six-armed crystal, not a ball.
		vec2 p = UV - 0.5;
		float turn = atan(p.y, p.x);
		float edge = 0.5 * (0.6 + 0.28 * abs(cos(turn * 3.0)) + 0.12 * sin(turn * 5.0 + shape_seed));
		m = 1.0 - smoothstep(edge * 0.45, edge, length(p));
	}
	ALBEDO = tint.rgb;
	ALPHA = a * m;
}
"""


## Whether this process can draw at all. False on a dedicated server or any headless run.
## Asked of the display server, so it is a capability and not an operating-system name.
static func can_render() -> bool:
	return not GSPlatform.is_headless()


func _ready() -> void:
	set_physics_process(false)


## Reads a game's [GSFxConfig]: its weather tier and density slider.
func apply_config(config: GSFxConfig) -> void:
	quality = config.weather_quality as Quality
	density_scale = config.weather_density


## Validates [param doc] and sets up from it. A bad document leaves the previous weather alone.
func apply(doc: Dictionary) -> GSResult:
	var res := GSFxWeatherDef.parse(doc)
	if not res.ok:
		GSLog.warn(CHANNEL, "weather document refused", {"why": res.error.message})
		return res
	setup(res.value)
	return GSResult.success(res.value)


## Uses [param def]. Builds the drawing only where there is a display.
func setup(def: GSFxWeatherDef) -> void:
	definition = def
	_render = can_render()
	_dirty = true
	_last_viewer = Vector3(INF, INF, INF)
	inside = false
	rebake_roofs()
	if not _render:
		GSLog.debug(CHANNEL, "weather kept, not drawn: no display", {"kind": def.kind})
		return
	if _mmi == null:
		_build()
	var rain := def.kind == GSFxWeatherDef.RAIN
	_box = Vector3(24, 20, 24) if rain else Vector3(22, 16, 22)
	var fall := Vector3(0, -14.0 if rain else -1.6, 0) + def.wind
	# Rain is faint: a document's colour is the drop's colour, not how much of the view it takes.
	var tint := def.colour
	if rain:
		tint.a *= RAIN_ALPHA
	_material.set_shader_parameter("tint", tint)
	_material.set_shader_parameter("box_size", _box)
	_material.set_shader_parameter("fall", fall)
	# The rain sizes are upper bounds: the shader holds a streak to about a pixel wide and
	# shortens one close to the camera.
	_material.set_shader_parameter("flake_size", 0.012 if rain else 0.032)
	_material.set_shader_parameter("streak", 0.7 if rain else 0.0)
	_material.set_shader_parameter("sway", 0.0 if rain else 0.3)
	_mmi.custom_aabb = AABB(-_box * 0.5 - Vector3.ONE, _box + Vector3.ONE * 2.0)


## Leans the fall by [param wind] (metres per second, horizontal) on top of the document's steady wind, so gusts reach the drawing. Zero removes it.
func set_gust(wind: Vector3) -> void:
	_gust = Vector3(wind.x, 0.0, wind.z)
	if _material != null:
		_material.set_shader_parameter("gust", _gust)


## The gust lean set by [method set_gust].
func gust() -> Vector3:
	return _gust


## Once a frame, with where the camera is. Moves nothing but the clock and the follow.
# native-twin: GSSimFxWeather.advance
func advance(delta: float, viewer: Vector3) -> void:
	if _native != null:
		_native.call("advance", self, delta, viewer)  # perf-lint: allow dynamic_call one call a frame into Rust


## One line for a console or a debug overlay.
func describe() -> String:
	if definition == null:
		return "weather: none"
	return "weather: %s, %s, quality %s, %d flakes, %s" % [
		definition.describe(),
		"drawn" if _render else "not drawn (no display)",
		Quality.keys()[quality], _flakes,
		"%d volumes near" % _active if _active >= 0 else "everywhere",
	]


## Forgets the roof mask, so it is baked again from the next [method advance]. Call it when the
## map's collision changes under a running weather.
func rebake_roofs() -> void:
	_roofs = null
	set_physics_process(false)
	if _material != null:
		_material.set_shader_parameter("roof_size", 0.0)


func _start_roofs(viewer: Vector3) -> void:
	if _roofs == null:
		_roofs = ClassDB.instantiate(ROOF_CLASS)
		_roofs.call(&"setup", roof_cell, roof_layers)  # perf-lint: allow dynamic_call once a weather
	_roofs.call(&"start", viewer)  # perf-lint: allow dynamic_call once a bake
	set_physics_process(true)


# Runs only while a mask is baking: one native call, which casts the rays and, when done, fills the material.
func _physics_process(_delta: float) -> void:
	if _roofs == null or not is_inside_tree():
		set_physics_process(false)
		return
	var space := get_world_3d().direct_space_state  # perf-lint: allow singleton_lookup once a tick
	if _roofs.call(&"step", space, roof_budget_usec, _material):  # perf-lint: allow dynamic_call one native call a tick
		set_physics_process(false)


## Tells the shader the volumes that reach into [param region]; how many.
func _build() -> void:
	var shader := Shader.new()
	shader.code = _SHADER
	_material = ShaderMaterial.new()
	_material.shader = shader
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	quad.material = _material
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = quad
	_mmi = MultiMeshInstance3D.new()
	_mmi.multimesh = mm
	_mmi.top_level = true
	_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mmi)
	set_physics_process(false)
