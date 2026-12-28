class_name GSMuzzleFlash
extends Node3D

## A pooled muzzle flash from Binbun's CC0 pack. Parent it to a weapon's muzzle point (view model or world model, facing -Z) and call [method fire] per shot; it builds its instances once and never allocates after.

enum Size { NONE, VERY_SMALL, SMALL, MEDIUM, BIG }

const ROOT := "res://addons/gs_fx/art/binbun_muzzle/BinbunVFX/muzzle_flash/effects/"
const FOLDERS := {
	Size.VERY_SMALL: "wide_flash/wide_flash_",
	Size.SMALL: "short_flash/short_flash_",
	Size.MEDIUM: "muzzle_flash/muzzle_flash_",
	Size.BIG: "big_flash/big_flash_",
}
const VARIANTS := 6
const POOL := 3
## Weapon category to size. A profile's `extra: {muzzle_flash: big}` overrides it.
const CATEGORY_SIZE := {
	"pistol": Size.VERY_SMALL, "revolver": Size.SMALL, "smg": Size.SMALL, "pdw": Size.SMALL,
	"rifle": Size.MEDIUM, "ar": Size.MEDIUM, "carbine": Size.SMALL, "lmg": Size.MEDIUM,
	"shotgun": Size.BIG, "sniper": Size.BIG, "dmr": Size.MEDIUM, "magnum": Size.MEDIUM,
}
## How long the art's own animation runs; the flash is sped up to fit [member GSMuzzleFlashConfig.lifetime].
const ART_SECONDS := 0.2
const NAMES := {"none": Size.NONE, "very_small": Size.VERY_SMALL, "small": Size.SMALL, "medium": Size.MEDIUM, "big": Size.BIG}

## Shown at the muzzle of the first-person view model: fades near the camera.
@export var first_person: bool = false
@export var size: Size = Size.SMALL
@export var config: GSMuzzleFlashConfig = null

## False gives this flash no light on any tier and takes nothing from the shared light cap, for a game that lights its own shots.
@export var light: bool = true

## 1 to 6 picks that variant of the size; 0 picks one from the node path, so neighbouring guns differ.
@export_range(0, 6) var variant: int = 0

## Flash scenes already loaded, kept for the process so a first shot never reads one from disk.
static var _scenes := {}

## Lets a headless suite build and time flashes, which a server never does.
static var force_available := false

## The built instances and the shots they play (GameSpice Sim's GSSimFxMuzzle). Null without the library: no flash is drawn.
var _pool: RefCounted = GSNativeHooks.make(&"GSSimFxMuzzle", "no muzzle flash is drawn")
## Shots skipped for distance, for a suite.
var culled: int:
	get:
		return _pool.get(&"culled") if _pool != null else 0
var _aimed := false
var _scene_ready := false
var _chosen: PackedScene = null


## The flash size for a weapon: `extra.muzzle_flash` (a size name or "none"), else the category, else small. [param suppressed] gives none.
static func size_for(category: String, extra: Dictionary = {}, suppressed: bool = false) -> Size:
	if suppressed:
		return Size.NONE
	var named := str(extra.get("muzzle_flash", "")).to_lower()
	if NAMES.has(named):
		return NAMES[named]
	return CATEGORY_SIZE.get(category.to_lower(), Size.SMALL)


## Whether flashes can draw here at all: not a headless server.
static func available() -> bool:
	return force_available or not GSPlatform.is_headless()


## Play one flash. Returns false when it was skipped (off, headless, size none).
# native-twin: GSSimFxMuzzle.fire
func fire() -> bool:
	return _ensure_built() and _pool.call(&"fire", self, config, first_person, light, GSFxLightBudget.native, GSFxLightBudget.config.effective_max_lights())  # perf-lint: allow dynamic_call optional native class, one call a shot


## Instances this flash keeps: the full pool on the first-person gun, [member GSMuzzleFlashConfig.world_pool] elsewhere.
func pool_target() -> int:
	return POOL if first_person else clampi(config.world_pool if config != null else 1, 1, POOL)


## Sets the flash to its aimed-down-sights form (opacity [member GSMuzzleFlashConfig.aimed_opacity]) or back. Call it before
## [method fire]; it writes the materials only when the state changes.
func set_aimed(aimed: bool) -> void:
	if aimed == _aimed:
		return
	_aimed = aimed
	if _pool != null:
		_pool.call(&"set_opacity", aimed_alpha())  # perf-lint: allow dynamic_call optional native class, on an aim change only


## The opacity the flash draws with now: [member GSMuzzleFlashConfig.aimed_opacity] while aimed, else 1.
func aimed_alpha() -> float:
	return config.aimed_opacity if _aimed and config != null else 1.0


## Hides every flash at once: a weapon switch, death, a reparent.
# native-twin: GSSimFxMuzzle.stop
func stop() -> void:
	if _pool != null:
		_pool.call(&"stop")  # perf-lint: allow dynamic_call optional native class, once a switch


## Whether any flash is still showing, for a suite.
# native-twin: GSSimFxMuzzle.showing
func is_showing() -> bool:
	return _pool != null and _pool.call(&"showing")  # perf-lint: allow dynamic_call optional native class, suites only


## Whether the pool is complete (or can never be), so [method fire] builds nothing.
func is_ready() -> bool:
	return _pool == null or _pool.call(&"size") >= pool_target() or (_scene_ready and _chosen == null) or not available() or size == Size.NONE


func _ready() -> void:
	# Build the pool a node a frame once attached, so the first shot finds it done and no frame pays for all of it.
	if _pool != null and available() and size != Size.NONE:
		# Deferred by name so the scene load stays out of the per-frame call graph.
		call_deferred("_prepare")
		set_process(true)
	else:
		set_process(false)


func _exit_tree() -> void:
	stop()


# hot-script: hook builds the pool a node a frame while a level warms, then switches itself off
func _process(_delta: float) -> void:
	if not _scene_ready:
		return
	if is_ready():
		set_process(false)
	elif _pool.call(&"may_build"):  # perf-lint: allow dynamic_call optional native class, while the pool is built
		_add_one()


## Resolves the config, size and scene once; false when this flash can never draw.
func _prepare() -> bool:
	if _scene_ready:
		return _chosen != null
	_scene_ready = true
	if config == null:
		config = GSMuzzleFlashConfig.new()
	if not available() or config.quality <= 0 or size == Size.NONE:
		return false
	var s: int = mini(int(size), config.max_size)
	var pick := variant if variant > 0 else (hash(get_path()) % VARIANTS) + 1
	_chosen = _scene("%s%s%02d.tscn" % [ROOT, FOLDERS[s], pick])
	return _chosen != null


func _add_one() -> void:
	var mode := 2 if config.quality == 1 else (1 if config.quality == 2 else 0)
	var node := _chosen.instantiate() as Node3D
	# The art is authored pointing along +X; a muzzle point faces -Z, so turn it to follow the barrel.
	node.rotation.y = PI * 0.5
	node.set("autoplay", false)
	node.set("one_shot", true)
	node.set("alpha_mode", mode)
	# The art's proximity fade is a soft-particle fade against the depth behind the flash: it softens where the flash meets
	# the gun, but never fades a flash by its distance from the camera, so the camera fade does that.
	var fade := first_person and config.first_person_fade > 0.0
	node.set("proximity_fade", fade)
	if fade:
		node.set("proximity_fade_distance", config.first_person_fade)
		node.set("camera_fade_near", config.first_person_fade_near)  # perf-lint: allow dynamic_call once per pooled node
		node.set("camera_fade_distance", config.first_person_fade)  # perf-lint: allow dynamic_call once per pooled node
	if _aimed and config.aimed_opacity != 1.0:
		node.set("opacity", config.aimed_opacity)  # perf-lint: allow dynamic_call once per pooled node
	node.set("light_enable", light and config.quality >= 2 and config.light_scale > 0.0)
	node.set("light_energy"
, float(node.get("light_energy")) * config.light_scale)
	if config.light_color.a > 0.0:
		node.set("light_color", config.light_color)
	if config.light_range > 0.0:
		var lamp := node.get_node_or_null("Light") as Light3D
		if lamp is OmniLight3D:
			(lamp as OmniLight3D).omni_range = config.light_range
	_tint(node)
	var grow := config.first_person_scale if first_person else config.world_scale
	if grow != 1.0:
		# The art's particles use local coordinates, so the instance's scale sizes the whole flash.
		node.scale = Vector3.ONE * grow
	node.visible = false
	add_child(node)
	# The art runs 0.2 s; the sped copy lasts the config's lifetime, particles and light with it.
	node.set("speed_scale", ART_SECONDS / maxf(config.lifetime, 0.01))
	_pool.call(&"add", node)  # perf-lint: allow dynamic_call once per pooled node


const _PRIMARY: StringName = &"primary_color"
const _SECONDARY: StringName = &"secondary_color"
## The flames' and the glow's emission uniforms.
const _EMISSION: Array[StringName] = [&"emission_strength", &"emission_amount"]


## Writes the flash's colours onto its own materials. The art's root sets them while the scene instances, before its particle
## children exist, so they never reached the materials, which kept the colours of the .tres they share: variant 1's flames are
## pink and teal, read as a pink star on a gun (zz_m4 judge). The controller duplicates the materials on the first write.
func _tint(node: Node3D) -> void:
	var core: Color = config.flash_color if config.flash_color.a > 0.0 else node.get(_PRIMARY)
	var edge: Color = config.flash_edge_color if config.flash_edge_color.a > 0.0 else node.get(_SECONDARY)
	node.set(_PRIMARY, core)
	node.set(_SECONDARY, edge)
	if config.emission_scale == 1.0:
		return
	for child in node.get_children():
		var shown := child as GeometryInstance3D
		var mat := shown.material_override as ShaderMaterial if shown != null else null
		if mat == null:
			continue
		# Every flash material sets its emission uniform; one it leaves unset belongs to the other shader.
		for key: StringName in _EMISSION:
			var was: Variant = mat.get_shader_parameter(key)
			if was == null:
				continue
			var base := float(was)
			mat.set_shader_parameter(key, base * config.emission_scale)


## Finishes the pool at once (a shot before the frames did); false when nothing can draw.
func _ensure_built() -> bool:
	if _pool == null or not _prepare():
		return false
	for _i in pool_target() - int(_pool.call(&"size")):  # perf-lint: allow dynamic_call optional native class, one call a shot
		_add_one()
	return true


static func _scene(path: String) -> PackedScene:
	if not _scenes.has(path):
		_scenes[path] = load(path) as PackedScene
	return _scenes[path]


## Loads and pins flash scenes until [param budget_ms] is spent; true once all 24 are pinned. Call it once a frame under a loading cover rather than paying every load in one frame.
static func pin_scenes(budget_ms: int) -> bool:
	var until := Time.get_ticks_msec() + budget_ms
	for s: int in FOLDERS:
		for v in range(1, VARIANTS + 1):
			var path := "%s%s%02d.tscn" % [ROOT, FOLDERS[s], v]
			if _scenes.has(path):
				continue
			if Time.get_ticks_msec() >= until:
				return false
			_scene(path)
	return true


## The meshes and materials (particle process and draw-pass materials too) the flashes of [param variants] draw, every size, for a
## loading-cover warm-up ([method GSLoadGate.warm_up]): the first shot otherwise compiles the flash's particle and spatial shaders
## in its own frame (Zombie Zone zz_stadium, staging02: 489 ms). Empty [param variants] is all six. Pins the scenes it reads, so the
## first [method fire] loads nothing either. Each scene is instanced once to read it and freed; call it once, under the cover.
static func warm_items(variants: Array[int] = []) -> Array[Resource]:
	var out: Array[Resource] = []  # perf-lint: allow alloc once, under the loading cover
	if not available():
		return out
	var found: Array = []  # perf-lint: allow all GSRenderWarmup.collect's own type, once under the cover
	for s: int in FOLDERS:
		for v in range(1, VARIANTS + 1):
			if not variants.is_empty() and not variants.has(v):
				continue
			var scene := _scene("%s%s%02d.tscn" % [ROOT, FOLDERS[s], v])  # perf-lint: allow all once at load
			if scene == null:
				continue
			var node := scene.instantiate()
			found = GSRenderWarmup.collect(node, found)
			node.free()
	for item: Variant in found:
		if item is Resource:
			out.append(item as Resource)
	return out


## Pins every flash scene (see [method pin_scenes]), then draws one flash of each size once under [param parent] (put it in view, under the loading cover), so the first shot of a match costs no scene load, shader compile or light. Returns the rig; free it a few frames later. Null when flashes cannot draw here.
static func prewarm(parent: Node3D, config: GSMuzzleFlashConfig = null) -> Node3D:
	if parent == null or not available():
		return null
	var rig := Node3D.new()
	rig.name = "MuzzleFlashPrewarm"
	parent.add_child(rig)
	pin_scenes(1 << 30)
	for s: int in FOLDERS:
		var flash := GSMuzzleFlash.new()
		flash.size = s as Size
		flash.variant = 1
		flash.config = config
		rig.add_child(flash)
		flash.fire()
	return rig
