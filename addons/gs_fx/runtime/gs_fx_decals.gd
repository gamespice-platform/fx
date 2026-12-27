class_name GSFxDecals
extends Node3D

## Pooled blood splatters from hits plus static wall decals placed from data; purely visual.
## At [method GSFxDecalConfig.effective_blood_cap] the oldest node is reused. Time is explicit: call [method advance] each frame.
## Decal nodes where the renderer has them, quads just off the surface otherwise (Compatibility, browser).

const CHANNEL := "fx.decals"

## A static decal was placed (id may be empty).
signal placed(id: StringName)

var config := GSFxDecalConfig.new()

var _rng := RandomNumberGenerator.new()
var _blood_root := Node3D.new()
var _static_root := Node3D.new()
var _static: Dictionary = {}
var _anon_static := 0
var _tint := Color.WHITE
## The blood: every mark, its age and its pool (GameSpice Sim's GSSimFxBloodPool). Null without the library: no blood is drawn.
var _pool: RefCounted = GSNativeHooks.make(&"GSSimFxBloodPool", "no blood is drawn")


func _init() -> void:
	_blood_root.name = "Blood"
	_static_root.name = "Static"
	add_child(_blood_root)
	add_child(_static_root)
	if _pool != null:
		_pool.call(&"setup", _blood_root, _rng, _make_node, _blood_art)  # perf-lint: allow dynamic_call optional native class, once
	apply_config(config)


## Whether this renderer has Decal nodes. Compatibility (the web, older GPUs) does not.
static func decal_nodes_supported() -> bool:
	if GSPlatform.is_web():
		return false
	return RenderingServer.get_current_rendering_method() != "gl_compatibility"


## Takes a config, seeds the generator and applies the tier, gore switch and caps at once.
func apply_config(cfg: GSFxDecalConfig) -> void:
	config = cfg
	_rng.seed = cfg.seed_value if cfg.seed_value != 0 else int(Time.get_ticks_usec())
	_tint = Color.html(cfg.blood_colour) if Color.html_is_valid(cfg.blood_colour) else Color.WHITE
	if _pool != null:
		_pool.call(&"configure", cfg, _tint, cfg.effective_blood_cap() if cfg.gore else 0)  # perf-lint: allow dynamic_call optional native class, once a settings change
	_static_root.visible = cfg.quality > 0


## True when Decal nodes (not quads) are in use under the current config.
func uses_decal_nodes() -> bool:
	match config.mode:
		GSFxDecalConfig.Mode.DECAL:
			return true
		GSFxDecalConfig.Mode.MESH:
			return false
	return decal_nodes_supported()


## Spawns one blood splatter at a hit. [param size_scale] multiplies the random width; [param frame]
## picks the texture (negative is random; frames past the sixth are the extra splats). Returns the node, or null when gore or quality is off.
# native-twin: GSSimFxBloodPool.splatter
func splatter(position: Vector3, normal: Vector3, size_scale: float = 1.0, frame: int = -1) -> Node3D:
	return _pool.call(&"splatter", position, normal, size_scale, frame) if _pool != null else null  # perf-lint: allow dynamic_call optional native class, one call a mark


## A splatter where a ray from [param origin] along [param direction] lands, or null if it hits nothing within [param reach].
# native-twin: GSSimFxBloodPool.splat_ray
func splatter_ray(world: World3D, origin: Vector3, direction: Vector3, reach: float, mask: int, size_scale: float = 1.0) -> Node3D:
	return _pool.call(&"splat_ray", world, origin, direction, reach, mask, size_scale) if _pool != null and world != null else null  # perf-lint: allow dynamic_call optional native class, one call a ray


## [param count] rays fanned inside a cone of [param spread] radians, each drawing a splatter where it lands. Returns those drawn.
# native-twin: GSSimFxBloodPool.splat_burst
func splatter_burst(world: World3D, origin: Vector3, direction: Vector3, count: int, spread: float, reach: float, mask: int, size_scale: float = 1.0) -> Array[Node3D]:
	var drawn: Array[Node3D]
	if _pool != null and world != null:
		drawn = _pool.call(&"splat_burst", world, origin, direction, count, spread, reach, mask, size_scale)  # perf-lint: allow dynamic_call optional native class, one call a burst
	return drawn


## Validates and places one static decal from a document, a [GSResult] holding its node.
## Keys: image, position, normal, width, roll, colour, opacity, id.
## Unknown keys are refused so a misspelt "normal" cannot read as the default and paint the floor.
func place(doc: Dictionary) -> GSResult:
	var res := _parse(doc)
	if not res.ok:
		return res
	var p: Dictionary = res.value
	if config.max_static > 0 and _static.size() >= config.max_static:
		return GSResult.fail(GSError.CODE_STATE, "static decal cap reached", str(config.max_static))
	var id: StringName = p["id"]
	if id == &"":
		_anon_static += 1
		id = StringName("_anon%d" % _anon_static)
	if _static.has(id):
		return GSResult.fail(GSError.CODE_CONFLICT, "decal id already placed", str(id))
	var node := _make_node()
	_static_root.add_child(node)
	_configure(node, p["tex"], p["position"], p["normal"], p["size"], p["roll"], p["colour"], p["opacity"])
	_static[id] = node
	placed.emit(p["id"])
	return GSResult.success(node)


## Places every document, or none: a bad one is reported with its index and nothing is placed.
## The value is the number placed.
func place_all(docs: Array) -> GSResult:
	for i in range(docs.size()):
		if typeof(docs[i]) != TYPE_DICTIONARY:
			return GSResult.fail(GSError.CODE_INVALID, "decal %d is not a dictionary" % i)
		var r := _parse(docs[i])
		if not r.ok:
			return r.wrap("decal %d" % i)
	if config.max_static > 0 and _static.size() + docs.size() > config.max_static:
		return GSResult.fail(GSError.CODE_STATE, "static decal cap reached", str(config.max_static))
	for d in docs:
		var r := place(d)
		if not r.ok:
			return r
	return GSResult.success(docs.size())


## Removes a static decal by id; false when there is none.
func remove(id: StringName) -> bool:
	var node: Node3D = _static.get(id)
	if node == null:
		return false
	_static.erase(id)
	node.queue_free()
	return true


func clear_static() -> void:
	for n in _static.values():
		n.queue_free()
	_static.clear()


func clear_blood() -> void:
	if _pool != null:
		_pool.call(&"clear")  # perf-lint: allow dynamic_call optional native class, once a clear


## Ages the blood: holds, then fades, then returns the node to the pool.
# native-twin: GSSimFxBloodPool.advance
func advance(delta: float) -> void:
	if _pool != null:
		_pool.call(&"advance", delta)  # perf-lint: allow dynamic_call optional native class, one call a frame


func blood_count() -> int:
	return _pool.call(&"count") if _pool != null else 0  # perf-lint: allow dynamic_call optional native class, tests and describe


func static_count() -> int:
	return _static.size()


## Nodes held in the pool, live and idle.
func pool_size() -> int:
	return _pool.call(&"pool_size") if _pool != null else 0  # perf-lint: allow dynamic_call optional native class, tests and describe


## Alpha (0 to 1) of the n-th oldest live splatter, for tests and tools.
func blood_alpha(n: int) -> float:
	return _pool.call(&"alpha", n) if _pool != null else 0.0  # perf-lint: allow dynamic_call optional native class, tests only


func describe() -> String:
	return "GSFxDecals: %d blood (cap %d), %d static, %s, gore %s, quality %d" % [
		blood_count(), config.effective_blood_cap(), _static.size(),
		"Decal nodes" if uses_decal_nodes() else "quads", "on" if config.gore else "off", config.quality]


## The pictures blood is drawn with, asked for by the pool with the first mark after a settings change.
# hot-script: hook the art the native pool asks for, once a settings change
func _blood_art() -> Array[Texture2D]:
	var frames := GSFxDecalSheet.blood_frames()
	if frames.is_empty():
		GSLog.warn(CHANNEL, "blood art missing")
	elif config.extra_blood:
		frames = frames + GSFxDecalSheet.splat_frames()
	return frames


func _make_node() -> Node3D:
	var node := _new_node()
	node.top_level = true
	return node


func _new_node() -> Node3D:
	if uses_decal_nodes():
		var d := Decal.new()
		d.cull_mask = 0xFFFFF
		d.distance_fade_enabled = config.fade_distance > 0.0
		d.distance_fade_begin = config.fade_distance
		d.distance_fade_length = maxf(config.fade_distance * 0.2, 1.0)
		return d
	var m := MeshInstance3D.new()
	m.mesh = QuadMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.render_priority = 1
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return m


func _configure(node: Node3D, tex: Texture2D, pos: Vector3, normal: Vector3, size: Vector2,
		roll: float, colour: Color, opacity: float) -> void:
	var n := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	var ref := Vector3.UP if absf(n.y) < 0.99 else Vector3.FORWARD
	var up := (ref - n * ref.dot(n)).normalized().rotated(n, deg_to_rad(roll))
	var right := up.cross(n)
	node.visible = true
	if node is Decal:
		# A Decal projects along its -Y, so Y is the surface normal; the texture's top is -Z.
		node.basis = Basis(right, n, -up)
		node.position = pos
		node.size = Vector3(size.x, config.depth, size.y)
		node.texture_albedo = tex
		node.modulate = Color(colour.r, colour.g, colour.b, colour.a * opacity)
	else:
		node.basis = Basis(right, up, n)
		node.position = pos + n * 0.012
		(node.mesh as QuadMesh).size = size
		var mat := node.material_override as StandardMaterial3D
		mat.albedo_texture = tex
		mat.albedo_color = Color(colour.r, colour.g, colour.b, colour.a * opacity)


const _KEYS := ["id", "image", "position", "normal", "width", "roll", "colour", "opacity"]


func _parse(doc: Dictionary) -> GSResult:
	for k in doc:
		if not _KEYS.has(String(k)):
			return GSResult.fail(GSError.CODE_INVALID, "unknown decal key", str(k))
	var tex := GSFxDecalSheet.decal_image(StringName(str(doc.get("image", ""))))
	if tex == null:
		return GSResult.fail(GSError.CODE_INVALID, "unknown decal image", str(doc.get("image", "")))
	var pos = _vec3(doc.get("position"))
	if pos == null:
		return GSResult.fail(GSError.CODE_INVALID, "position must be [x, y, z]")
	var normal = _vec3(doc.get("normal", [0, 1, 0]))
	if normal == null or (normal as Vector3).length_squared() < 0.0001:
		return GSResult.fail(GSError.CODE_INVALID, "normal must be a non-zero [x, y, z]")
	var width := float(doc.get("width", 1.0))
	if width <= 0.0 or width > 50.0:
		return GSResult.fail(GSError.CODE_INVALID, "width must be above 0 and at most 50")
	var colour := Color.WHITE
	if doc.has("colour"):
		if not Color.html_is_valid(str(doc["colour"])):
			return GSResult.fail(GSError.CODE_INVALID, "colour is not an html colour")
		colour = Color.html(str(doc["colour"]))
	var aspect := float(tex.get_height()) / float(tex.get_width())
	return GSResult.success({
		"id": StringName(str(doc.get("id", ""))), "tex": tex, "position": pos, "normal": normal,
		"size": Vector2(width, width * aspect), "roll": float(doc.get("roll", 0.0)),
		"colour": colour, "opacity": clampf(float(doc.get("opacity", 1.0)), 0.0, 1.0),
	})


static func _vec3(v: Variant) -> Variant:
	if v is Vector3:
		return v
	if v is Array and (v as Array).size() == 3:
		for x in v:
			if typeof(x) != TYPE_INT and typeof(x) != TYPE_FLOAT:
				return null
		return Vector3(v[0], v[1], v[2])
	return null
