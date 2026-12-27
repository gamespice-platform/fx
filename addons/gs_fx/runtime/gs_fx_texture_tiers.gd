extends RefCounted

## Model textures by the `texture_quality` setting, live. A texture at `<root>/assets/<rel>` is swapped for
## `<root>/tiers/<tier>/<rel>` (shipped) or a downloaded pack's `<mount>/<root name>/<rel>`, in place, so every
## instance and material copy follows. Only the selected tier is downloaded. No `class_name`: preload by path.

const TIERS: Array[String] = ["low", "medium", "high", "very_high", "ultra"]
## The tier for each step of the stock setting: 3 was saved as "ultra" before "very_high" had a value, so it is 4.
const SETTING_TIERS: Array[String] = ["low", "medium", "high", "ultra", "very_high"]
const KEY := &"texture_quality"
const META := &"gs_fx_tier_originals"
const SLOTS: Array[StringName] = [
	&"albedo_texture", &"normal_texture", &"roughness_texture",
	&"metallic_texture", &"ao_texture", &"emission_texture",
]
const RETRY_FIRST_SEC := 10.0
const RETRY_MAX_SEC := 600.0

## The tier the textures under `assets/` are.
static var base_tier: String = "high"
## Tier -> Array of {"id", "version"}: the content packs holding it. A tier with none is never fetched.
static var packs: Dictionary = {}  # perf-lint: allow untyped_array plain data a game writes
static var wanted: String = "high"
static var _client: Object = null
static var _store: Object = null
static var _mounts: Dictionary[String, PackedStringArray] = {}
static var _materials: Array[WeakRef] = []
static var _seen: Dictionary[int, bool] = {}
static var _fetching: Dictionary[String, bool] = {}
static var _retry_sec: float = RETRY_FIRST_SEC


## The tier for a setting value (a step) or a tier name; "high" for anything else.
static func for_setting(value: Variant) -> String:
	if value is int or value is float:
		return SETTING_TIERS[clampi(int(value), 0, SETTING_TIERS.size() - 1)]
	var named := str(value).to_lower().replace(" ", "_")  # perf-lint: allow string_build on a setting change
	return named if TIERS.has(named) else "high"


## [param tier] then every other tier, nearest first and the lower of two equals first.
static func nearest(tier: String) -> Array[String]:
	var out: Array[String] = []  # perf-lint: allow alloc on a tier change
	var at := maxi(TIERS.find(tier), 0)
	for step: int in TIERS.size():
		for index: int in [at - step, at + step]:
			if index >= 0 and index < TIERS.size() and not out.has(TIERS[index]):
				out.append(TIERS[index])
	return out


## Follows [param store] (duck-typed `get_value` and `changed`, as gs-settings) and fetches through
## [param client] (duck-typed `ensure`, as gs-cloud). Safe to call again, and with either null.
static func watch(store: Object, client: Object) -> void:
	if client != null:
		_client = client
	if store != null and store != _store and store.has_signal(&"changed"):
		_store = store
		store.connect(&"changed", _on_changed)
	if _store != null and is_instance_valid(_store):
		set_quality(for_setting(_store.call(&"get_value", KEY)))  # perf-lint: allow dynamic_call a duck-typed store, per model load
	else:
		_fetch()


static func set_quality(tier: String) -> void:
	if tier != wanted:
		wanted = tier
		_retry_sec = RETRY_FIRST_SEC
		_apply_all()
	_fetch()


## Puts [param material] on the wanted tier and keeps it there. A duplicate of a registered material
## carries its originals, so register the copy too.
static func register(material: BaseMaterial3D) -> void:
	if material == null or _seen.has(material.get_instance_id()):
		return
	if not material.has_meta(META):
		var originals: Dictionary[StringName, Texture2D] = {}
		for slot: StringName in SLOTS:
			var texture := material.get(slot) as Texture2D
			if texture != null and texture.resource_path.contains("/assets/"):
				originals[slot] = texture
		if originals.is_empty():
			return
		material.set_meta(META, originals)
	_seen[material.get_instance_id()] = true
	_materials.append(weakref(material))
	_apply(material)


## Registers every mesh material under [param root].
static func register_tree(root: Node) -> void:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		var mesh_node := node as MeshInstance3D
		if mesh_node == null or mesh_node.mesh == null:
			continue
		register(mesh_node.material_override as BaseMaterial3D)
		for surface: int in mesh_node.mesh.get_surface_count():
			register(mesh_node.get_active_material(surface) as BaseMaterial3D)


## The file [param original] is drawn from at the wanted tier: the nearest tier on hand, else itself.
static func path_for(original: String) -> String:
	var at := original.rfind("/assets/")
	if at < 0:
		return original
	var root := original.substr(0, at)
	var rel := original.substr(at + 8)
	# At or below the base tier a missing file means the texture is already that small: never draw a smaller one.
	var floor_at := TIERS.find(wanted) if TIERS.find(wanted) <= TIERS.find(base_tier) else 0
	for tier: String in nearest(wanted):
		if TIERS.find(tier) < floor_at:
			continue
		for mount: String in _mounts.get(tier, PackedStringArray()):  # perf-lint: allow alloc once per texture, on a tier change
			var packed := mount.path_join(root.get_file()).path_join(rel)
			if ResourceLoader.exists(packed):
				return packed
		if tier == base_tier:
			return original
		var local := "%s/tiers/%s/%s" % [root, tier, rel]  # perf-lint: allow string_build once per texture, on a tier change
		if ResourceLoader.exists(local):
			return local
	return original


## Forgets everything (tests).
static func reset() -> void:
	if _store != null and is_instance_valid(_store) and _store.is_connected(&"changed", _on_changed):
		_store.disconnect(&"changed", _on_changed)
	_store = null
	_client = null
	base_tier = "high"
	packs = {}
	wanted = "high"
	_mounts.clear()
	_materials.clear()
	_seen.clear()
	_fetching.clear()
	_retry_sec = RETRY_FIRST_SEC


static func _on_changed(key: StringName, value: Variant, _why: Variant = null) -> void:
	if key == KEY:
		set_quality(for_setting(value))


static func _apply(material: BaseMaterial3D) -> void:
	var originals: Dictionary = material.get_meta(META)  # perf-lint: allow untyped_array meta read back
	for slot: StringName in originals:
		var original := originals[slot] as Texture2D
		var current := material.get(slot) as Texture2D
		# A slot the game has since filled with its own (painted, resized) texture is left alone.
		if current == null or current.resource_path.get_file() != original.resource_path.get_file():
			continue
		var path := path_for(original.resource_path)
		if path == current.resource_path:
			continue
		var next := original if path == original.resource_path else load(path) as Texture2D
		if next != null:
			material.set(slot, next)


static func _apply_all() -> void:
	var kept: Array[WeakRef] = []  # perf-lint: allow alloc on a tier change
	_seen.clear()
	for ref: WeakRef in _materials:
		var material := ref.get_ref() as BaseMaterial3D
		if material != null:
			kept.append(ref)
			_seen[material.get_instance_id()] = true
			_apply(material)
	_materials = kept


## Downloads the wanted tier, when it is above the base one and a pack holds it. The current tier stays
## on screen until it is mounted; a failure is retried later, ever less often.
static func _fetch() -> void:
	var tier := wanted
	if _client == null or _mounts.has(tier) or _fetching.has(tier) or not packs.has(tier) \
			or TIERS.find(tier) <= TIERS.find(base_tier):
		return
	_fetching[tier] = true
	var mounts := PackedStringArray()  # perf-lint: allow alloc once a download
	var failed := false
	for pack: Dictionary in packs[tier]:  # perf-lint: allow untyped_array plain data
		var id_text := str(pack["id"])  # perf-lint: allow string_build once a download
		var id := StringName(id_text)  # perf-lint: allow alloc once a download
		var version := str(pack["version"])  # perf-lint: allow string_build once a download
		var got: Variant = await _client.call(&"ensure", id, version)  # perf-lint: allow dynamic_call once a download
		if got != null and bool(got.ok):
			mounts.append(str(got.value))  # perf-lint: allow string_build once a download
		else:
			failed = true
	_fetching.erase(tier)
	if not mounts.is_empty() and not failed:
		_mounts[tier] = mounts
		_retry_sec = RETRY_FIRST_SEC
		_apply_all()
		return
	var tree := Engine.get_main_loop() as SceneTree  # perf-lint: allow singleton_lookup on a failed download
	if tree != null and wanted == tier:
		tree.create_timer(_retry_sec).timeout.connect(_fetch)
		_retry_sec = minf(_retry_sec * 2.0, RETRY_MAX_SEC)
