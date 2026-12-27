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
## volumes on the CPU, only the boxes it overlaps (the nearest [constant MAX_ACTIVE]) reach the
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

## Volumes handed to the shader at once. A uniform array is a fixed size, and thirty-two is more
## than a camera's box ever overlaps on a map that used eighteen in total.
const MAX_ACTIVE := 32

## The most flakes one weather node will ever allocate.
const MAX_FLAKES := 8000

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

## The Rust frame; null on a subclass (its overrides run), without the native library, or with
## [member GSFxSweep.native] off.
var _native: Object = _make_native()

var definition: GSFxWeatherDef = null

var _mmi: MultiMeshInstance3D = null
var _material: ShaderMaterial = null
var _render: bool = false
var _sweep: Object = GSFxSweep.of(self, GSFxWeather)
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
		offset = vec3(VERTEX.xy * flake_size, 0.0);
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
		m = 1.0 - smoothstep(0.25, 0.5, length(UV - 0.5));
	}
	ALBEDO = tint.rgb;
	ALPHA = a * m;
}
"""


## Whether this process can draw at all. False on a dedicated server or any headless run.
## Asked of the display server, so it is a capability and not an operating-system name.
static func can_render() -> bool:
	return not GSPlatform.is_headless()


## The volumes of [param volumes] that touch [param region], the nearest [param cap] of them to
## [param viewer] when more than that do. Pure, so it is tested without a renderer.
static func select_volumes(volumes: Array[AABB], region: AABB, viewer: Vector3, cap: int = MAX_ACTIVE) -> Array[AABB]:
	var hit: Array[AABB] = []
	for v in volumes:
		if v.intersects(region):
			hit.append(v)
	if hit.size() > cap:
		hit.sort_custom(func(x: AABB, y: AABB) -> bool: return _distance_to(x, viewer) < _distance_to(y, viewer))
		hit.resize(cap)
	return hit


## Whether [param point] is inside any of [param volumes].
static func inside_any(volumes: Array[AABB], point: Vector3) -> bool:
	for v in volumes:
		if v.has_point(point):
			return true
	return false


## How many flakes a document of [param kind] and [param density] draws at [param q].
static func flakes_for(kind: StringName, density: float, q: Quality) -> int:
	if q == Quality.OFF or density <= 0.0:
		return 0
	var base := 3000.0 if kind == GSFxWeatherDef.RAIN else 2500.0
	var n := base * density * (0.3 if q == Quality.LOW else 1.0)
	return mini(int(n), MAX_FLAKES)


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
	_box = Vector3(24, 20, 24) if rain else Vector3(28, 18, 28)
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
	_material.set_shader_parameter("flake_size", 0.012 if rain else 0.11)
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
		return
	if definition == null:
		return
	_update_inside(viewer)
	if not _render:
		return
	if _dirty:
		_apply_quality()
	if _flakes == 0:
		_mmi.visible = false
		return
	_clock = fmod(_clock + delta, 600.0)
	if roof_mask and (_roofs.call(&"stale", viewer) if _roofs != null else ClassDB.class_exists(ROOF_CLASS)):  # perf-lint: allow dynamic_call one native call a frame
		_start_roofs(viewer)
	if _gust != Vector3.ZERO or _drift != Vector3.ZERO:
		# Integrated, not multiplied by the clock: a changing gust must not teleport every flake.
		_drift = Vector3(fposmod(_drift.x + _gust.x * delta, _box.x), 0.0, fposmod(_drift.z + _gust.z * delta, _box.z))
		_material.set_shader_parameter("drift", _drift)
	if viewer != _last_viewer:
		_last_viewer = viewer
		if not definition.volumes.is_empty():
			_active = _pick(AABB(viewer - _box * 0.5, _box), viewer)
		else:
			_active = -1
			_material.set_shader_parameter("vol_count", 0)
		_mmi.global_position = viewer
		_material.set_shader_parameter("cam", viewer)
	# Hidden when the camera's surroundings overlap no volume: nothing is submitted at all.
	_mmi.visible = _active != 0
	_material.set_shader_parameter("clock", _clock)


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
# native-twin: GSSimFxSweep.select
func _pick(region: AABB, viewer: Vector3) -> int:
	if _sweep != null:
		return _sweep.call(&"select", definition.volumes, region, viewer, MAX_ACTIVE, _material)  # perf-lint: allow dynamic_call one call for the whole list
	var picked := select_volumes(definition.volumes, region, viewer)
	var lo := PackedVector3Array()
	var hi := PackedVector3Array()
	lo.resize(MAX_ACTIVE)
	hi.resize(MAX_ACTIVE)
	for i in range(picked.size()):
		lo[i] = picked[i].position
		hi[i] = picked[i].end
	_material.set_shader_parameter("vol_count", picked.size())
	_material.set_shader_parameter("vol_min", lo)
	_material.set_shader_parameter("vol_max", hi)
	return picked.size()


# native-twin: GSSimFxSweep.inside
func _update_inside(viewer: Vector3) -> void:
	var now := definition.volumes.is_empty()
	if not now:
		now = _sweep.call(&"inside", definition.volumes, viewer) if _sweep != null else inside_any(definition.volumes, viewer)  # perf-lint: allow dynamic_call one call for the whole list
	if now != inside:
		inside = now
		audible_changed.emit(definition.sound, inside)


func _apply_quality() -> void:
	_dirty = false
	_flakes = flakes_for(definition.kind, definition.density * density_scale, quality)
	_mmi.multimesh.instance_count = _flakes
	_mmi.visible = _flakes > 0
	_last_viewer = Vector3(INF, INF, INF)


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


## Metres from [param p] to the nearest point of [param box]; zero inside it.
static func _distance_to(box: AABB, p: Vector3) -> float:
	var nearest := p.clamp(box.position, box.end)
	return nearest.distance_to(p)


## Only the stock script gets one: a subclass may have its own idea of a frame.
func _make_native() -> Object:
	if GSFxSweep.native and get_script() == GSFxWeather and ClassDB.class_exists(&"GSSimFxWeather"):
		return ClassDB.instantiate(&"GSSimFxWeather")
	return null
