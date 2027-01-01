extends RefCounted

## Model textures by the `texture_quality` setting, live. A texture at `<root>/assets/<rel>` is swapped for
## `<root>/tiers/<tier>/<rel>` (shipped) or a downloaded pack's `<mount>/<root name>/<rel>`, in place, so every
## instance and material copy follows. Only the selected tier is downloaded. Textures load off the main thread, a few
## at a time; each slot keeps what it draws until its file is ready. No `class_name`: preload by path.

const TIERS: Array[String] = ["low", "medium", "high", "very_high", "ultra"]
## The tier for each step of the stock setting: 3 was saved as "ultra" before "very_high" had a value, so it is 4.
const SETTING_TIERS: Array[String] = ["low", "medium", "high", "ultra", "very_high"]
const KEY := &"texture_quality"
## On a texture made at runtime from a tiered one: [the source Texture2D, the Callable that made it].
const DERIVED := &"gs_fx_tier_derived"
const RETRY_FIRST_SEC := 10.0
const RETRY_MAX_SEC := 600.0

## The tier the textures under `assets/` are, unless [member base_tiers] says otherwise for that folder.
static var base_tier: String:
	get:
		return _n.base_tier
	set(value):
		_n.base_tier = value
## Addon folder name (`fc_weapons`) -> the tier its `assets/` are.
static var base_tiers: Dictionary:
	get:
		return _n.base_tiers
	set(value):
		_n.base_tiers = value
## Tier -> Array of {"id", "version"}: the content packs holding it. A tier with none is never fetched.
static var packs: Dictionary = {}  # perf-lint: allow untyped_array plain data a game writes
static var wanted: String:
	get:
		return _n.wanted
## The registered materials, the file each slot draws and the threaded loads, all in GameSpice Sim.
static var _n := GSSimTextureTiers.new()
static var _client: Object = null
static var _store: Object = null
static var _fetching: Dictionary[String, bool] = {}
static var _retry_sec: float = RETRY_FIRST_SEC


## The tier for a setting value (a step) or a tier name; "high" for anything else.
# hot-script: rules runs on an event: a settings change. Per-tick work here: WRITE IT IN RUST.
static func for_setting(value: Variant) -> String:
	if value is int or value is float:
		return SETTING_TIERS[clampi(int(value), 0, SETTING_TIERS.size() - 1)]
	var named := str(value).to_lower().replace(" ", "_")  # perf-lint: allow string_build on a setting change
	return named if TIERS.has(named) else "high"


## [param tier] then every other tier, nearest first and the lower of two equals first.
static func nearest(tier: String) -> Array[String]:
	return GSSimTextureTiers.nearest(tier)


## Follows [param store] (duck-typed `get_value` and `changed`, as gs-settings) and fetches through
## [param client] (duck-typed `ensure`, as gs-cloud). Safe to call again, and with either null.
# hot-script: rules runs once at load or setup: hooks the settings node. Per-tick work here: WRITE IT IN RUST.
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


# hot-script: rules runs on an event: a settings change. Per-tick work here: WRITE IT IN RUST.
static func set_quality(tier: String) -> void:
	if tier != wanted:
		_n.wanted = tier
		_retry_sec = RETRY_FIRST_SEC
		_n.apply_all()
	_fetch()


## Marks [param result], a runtime copy (repainted, remapped) of [param source], so its slot keeps following the tier:
## [param make] is called with the new tier's texture and returns the copy of that one. Null keeps the old copy.
# hot-script: hook once per copy made, on a model load or a tier change
static func derived(result: Texture2D, source: Texture2D, make: Callable) -> Texture2D:
	if result != null and result != source:
		result.set_meta(DERIVED, [source, make])  # perf-lint: allow alloc once per copy made
	return result


## Puts [param material] on the wanted tier and keeps it there. A duplicate of a registered material
## carries its originals, so register the copy too.
static func register(material: BaseMaterial3D) -> void:
	_n.register(material)


## Registers every mesh material under [param root].
static func register_tree(root: Node) -> void:
	_n.register_tree(root)


## True while textures are still loading; what is on screen is not yet the wanted tier.
static func busy() -> bool:
	return _n.busy()


## The tier the textures under [param root]'s `assets/` are.
static func base_of(root: String) -> String:
	return _n.base_of(root)


## The file [param original] is drawn from at the wanted tier: the nearest tier on hand, else itself.
static func path_for(original: String) -> String:
	return _n.path_for(original)


## Forgets everything (tests).
static func reset() -> void:
	if _store != null and is_instance_valid(_store) and _store.is_connected(&"changed", _on_changed):
		_store.disconnect(&"changed", _on_changed)
	_store = null
	_client = null
	_n.reset()
	packs = {}
	_fetching.clear()
	_retry_sec = RETRY_FIRST_SEC


static func _on_changed(key: StringName, value: Variant, _why: Variant = null) -> void:
	if key == KEY:
		set_quality(for_setting(value))


## Downloads the wanted tier, when it is above the base one and a pack holds it. The current tier stays
## on screen until it is mounted; a failure is retried later, ever less often.
static func _fetch() -> void:
	var tier := wanted
	if _client == null or _n.has_mount(tier) or _fetching.has(tier) or not packs.has(tier) \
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
		_retry_sec = RETRY_FIRST_SEC
		_n.mount(tier, mounts)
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
