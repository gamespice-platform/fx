extends RefCounted

## Model textures by the `texture_quality` setting, live. A texture at `<root>/assets/<rel>` is swapped for
## `<root>/tiers/<tier>/<rel>` (shipped) or a downloaded pack's `<mount>/<root name>/<rel>`, in place, so every
## instance and material copy follows. Only the selected tier is downloaded. Textures load off the main thread, a few
## at a time; each slot keeps what it draws until its file is ready. No `class_name`: preload by path.

const TIERS: Array[String] = ["low", "medium", "high", "very_high", "ultra"]
## The tier for each step of the stock setting: 3 was saved as "ultra" before "very_high" had a value, so it is 4.
const SETTING_TIERS: Array[String] = ["low", "medium", "high", "ultra", "very_high"]
const KEY := &"texture_quality"
const META := &"gs_fx_tier_originals"
## On a texture made at runtime from a tiered one: [the source Texture2D, the Callable that made it].
const DERIVED := &"gs_fx_tier_derived"
const SLOTS: Array[StringName] = [
	&"albedo_texture", &"normal_texture", &"roughness_texture",
	&"metallic_texture", &"ao_texture", &"emission_texture",
]
const RETRY_FIRST_SEC := 10.0
const RETRY_MAX_SEC := 600.0
## Loads running at once. Each finished one is uploaded on the main thread, so this bounds the uploads of one frame.
const IN_FLIGHT := 2
## The shared busy bar's progress feed (gs-core), used when the project has it.
const PROGRESS := "res://addons/gs_core/loading/gs_load_progress.gd"
const STAGE := &"textures"

## The tier the textures under `assets/` are, unless [member base_tiers] says otherwise for that folder.
static var base_tier: String = "high"
## Addon folder name (`fc_weapons`) -> the tier its `assets/` are.
static var base_tiers: Dictionary[String, String] = {}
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
## Path -> the [WeakRef to a material, slot, original] triples waiting for it.
static var _waiting: Dictionary[String, Array] = {}
static var _queue: Array[String] = []
static var _loading: Array[String] = []
static var _done := 0
static var _total := 0
static var _progress: Script = null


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


## Marks [param result], a runtime copy (repainted, remapped) of [param source], so its slot keeps following the tier:
## [param make] is called with the new tier's texture and returns the copy of that one. Null keeps the old copy.
# hot-script: hook once per copy made, on a model load or a tier change
static func derived(result: Texture2D, source: Texture2D, make: Callable) -> Texture2D:
	if result != null and result != source:
		result.set_meta(DERIVED, [source, make])  # perf-lint: allow alloc once per copy made
	return result


## The file texture [param texture] is, or was made from.
# hot-script: hook once per slot, on a model load or a tier change
static func _source_of(texture: Texture2D) -> Texture2D:
	if texture != null and texture.has_meta(DERIVED):
		return texture.get_meta(DERIVED)[0] as Texture2D
	return texture


## Puts [param material] on the wanted tier and keeps it there. A duplicate of a registered material
## carries its originals, so register the copy too.
static func register(material: BaseMaterial3D) -> void:
	if material == null or _seen.has(material.get_instance_id()):
		return
	if not material.has_meta(META):
		var originals: Dictionary[StringName, Texture2D] = {}
		for slot: StringName in SLOTS:
			var texture := _source_of(material.get(slot) as Texture2D)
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


## True while textures are still loading; what is on screen is not yet the wanted tier.
static func busy() -> bool:
	return not _waiting.is_empty()


## The tier the textures under [param root]'s `assets/` are.
static func base_of(root: String) -> String:
	return base_tiers.get(root.get_file(), base_tier)


## The file [param original] is drawn from at the wanted tier: the nearest tier on hand, else itself.
static func path_for(original: String) -> String:
	var at := original.rfind("/assets/")
	if at < 0:
		return original
	var root := original.substr(0, at)
	var rel := original.substr(at + 8)
	# At or below the base tier a missing file means the texture is already that small: never draw a smaller one.
	var base := base_of(root)
	var floor_at := TIERS.find(wanted) if TIERS.find(wanted) <= TIERS.find(base) else 0
	for tier: String in nearest(wanted):
		if TIERS.find(tier) < floor_at:
			continue
		for mount: String in _mounts.get(tier, PackedStringArray()):  # perf-lint: allow alloc once per texture, on a tier change
			var packed := mount.path_join(root.get_file()).path_join(rel)
			if ResourceLoader.exists(packed):
				return packed
		if tier == base:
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
	_drop_loads()
	base_tier = "high"
	base_tiers.clear()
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
		if not _ours(current, original):
			continue
		var path := path_for(original.resource_path)
		if path == _source_of(current).resource_path:
			continue
		if path == original.resource_path:
			_put(material, slot, original)
		elif ResourceLoader.has_cached(path):
			var held := load(path) as Texture2D
			if held != null:
				_put(material, slot, held)
		else:
			_want(path, material, slot, original)


## A slot the game has since filled with its own (painted, resized) texture is left alone.
static func _ours(current: Texture2D, original: Texture2D) -> bool:
	return current != null and _source_of(current).resource_path.get_file() == original.resource_path.get_file()


# hot-script: hook once per slot, on a tier change
## [param texture] into [param slot], through the slot's own copy step when what it draws was made at runtime.
static func _put(material: BaseMaterial3D, slot: StringName, texture: Texture2D) -> void:
	var current := material.get(slot) as Texture2D
	if current != null and current.has_meta(DERIVED):
		var make := current.get_meta(DERIVED)[1] as Callable
		if not make.is_valid():
			return
		texture = derived(make.call(texture) as Texture2D, texture, make)  # perf-lint: allow dynamic_call once per slot, on a tier change
		if texture == null:
			return
	material.set(slot, texture)


static func _apply_all() -> void:
	# What was not started yet is for the old tier; a running load finishes and is dropped if unwanted.
	for path: String in _queue:
		_waiting.erase(path)
	_total -= _queue.size()
	_queue.clear()
	var kept: Array[WeakRef] = []  # perf-lint: allow alloc on a tier change
	_seen.clear()
	for ref: WeakRef in _materials:
		var material := ref.get_ref() as BaseMaterial3D
		if material != null:
			kept.append(ref)
			_seen[material.get_instance_id()] = true
			_apply(material)
	_materials = kept


static func _want(path: String, material: BaseMaterial3D, slot: StringName, original: Texture2D) -> void:
	if not _waiting.has(path):
		_waiting[path] = []  # perf-lint: allow alloc once per path, on a tier change
		_queue.append(path)
		_total += 1
	_waiting[path].append([weakref(material), slot, original])  # perf-lint: allow alloc once per slot, on a tier change
	var tree := Engine.get_main_loop() as SceneTree  # perf-lint: allow singleton_lookup on a tier change
	if not tree.process_frame.is_connected(_poll):
		tree.process_frame.connect(_poll)


## Connected to `process_frame` only while something is loading: hands out finished textures, starts the next.
static func _poll() -> void:
	var at := _loading.size() - 1
	while at >= 0:
		var path := _loading[at]
		var status := ResourceLoader.load_threaded_get_status(path)
		if status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			_loading.remove_at(at)
			var texture: Texture2D = null
			if status == ResourceLoader.THREAD_LOAD_LOADED:
				texture = ResourceLoader.load_threaded_get(path) as Texture2D
			_hand_out(path, texture)
		at -= 1
	while _loading.size() < IN_FLIGHT and not _queue.is_empty():
		var next: String = _queue.pop_front()
		if ResourceLoader.load_threaded_request(next) == OK:
			_loading.append(next)
		else:
			_hand_out(next, null)
	_report()
	if _waiting.is_empty():
		_stop()


static func _hand_out(path: String, texture: Texture2D) -> void:
	var slots: Array = _waiting.get(path, [])  # perf-lint: allow all the triples of one path, once per path on a tier change
	_waiting.erase(path)
	_done += 1
	if texture == null:
		return
	for entry: Array in slots:  # perf-lint: allow untyped_array one triple
		var material := (entry[0] as WeakRef).get_ref() as BaseMaterial3D
		var original := entry[2] as Texture2D
		# The tier may have changed since this was asked for.
		if material != null and path_for(original.resource_path) == path \
				and _ours(material.get(entry[1]) as Texture2D, original):
			_put(material, entry[1], texture)


static func _report() -> void:
	if _progress == null:
		if not ResourceLoader.exists(PROGRESS):
			return
		_progress = load(PROGRESS) as Script
		_progress.call(&"set_label", STAGE, "Loading textures")  # perf-lint: allow dynamic_call once
	_progress.call(&"report", STAGE, _done, _total if not _waiting.is_empty() else 0)  # perf-lint: allow dynamic_call only while loading


static func _stop() -> void:
	_done = 0
	_total = 0
	var tree := Engine.get_main_loop() as SceneTree  # perf-lint: allow singleton_lookup when loading ends
	if tree != null and tree.process_frame.is_connected(_poll):
		tree.process_frame.disconnect(_poll)


static func _drop_loads() -> void:
	for path: String in _loading:
		ResourceLoader.load_threaded_get(path)
	_loading.clear()
	_queue.clear()
	_waiting.clear()
	if _total > 0:
		_report()
	_stop()


## Downloads the wanted tier, when it is above the base one and a pack holds it. The current tier stays
## on screen until it is mounted; a failure is retried later, ever less often.
static func _fetch() -> void:
	var tier := wanted
	if _client == null or _mounts.has(tier) or _fetching.has(tier) or not packs.has(tier) \
			or TIERS.find(tier) <= _lowest_base():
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


static func _lowest_base() -> int:
	var lowest := TIERS.find(base_tier)
	for folder: String in base_tiers:
		lowest = mini(lowest, TIERS.find(base_tiers[folder]))
	return lowest
