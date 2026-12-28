extends Node

## The texture tier rules: which file is drawn per setting, and what is downloaded.

const Tiers := preload("res://addons/gs_fx/runtime/gs_fx_texture_tiers.gd")

var _passed := 0
var _failed := 0


class Store:
	extends Node
	signal changed(key: StringName, value: Variant, reason: StringName)
	var value := 1

	func get_value(_key: StringName) -> Variant:
		return value

	func choose(next: int) -> void:
		value = next
		changed.emit(&"texture_quality", next, &"user")


class Got:
	var ok := true
	var value := "user://tier_test/mount"


class Cloud:
	var asked: Array[String] = []
	var downloads := 0
	var cache := {}
	var fail := false

	func ensure(id: StringName, _version: String) -> Got:
		asked.append(String(id))
		var got := Got.new()
		got.ok = not fail
		if got.ok and not cache.has(id):
			cache[id] = true
			downloads += 1
		return got


func _ready() -> void:
	_check("the setting's steps map to tiers, 3 ultra and 4 very high",
		range(5).map(Tiers.for_setting) == ["low", "medium", "high", "ultra", "very_high"])
	_check("nearest goes down first", Tiers.nearest("very_high") == ["very_high", "high", "ultra", "medium", "low"])

	var cloud := Cloud.new()
	var store := Store.new()
	_declare()
	Tiers.watch(store, cloud)
	store.choose(0)
	store.choose(2)
	_check("nothing is fetched at low, medium or a base tier", cloud.asked.is_empty())
	store.choose(4)
	_check("choosing very high fetches that tier only", cloud.asked == ["vh"])
	store.choose(0)
	store.choose(4)
	_check("a mounted tier is not asked for again", cloud.asked == ["vh"])
	store.choose(3)
	_check("ultra (value 3) fetches ultra, not very high", cloud.asked == ["vh", "ultra"])

	Tiers.reset()
	_declare()
	store.value = 4
	Tiers.watch(store, cloud)
	_check("a saved setting fetches at startup", cloud.asked.size() == 3)
	_check("and a second run is served from the cache", cloud.downloads == 2)

	Tiers.reset()
	_declare()
	cloud.fail = true
	Tiers.watch(store, cloud)
	_check("a failed download leaves the base file drawn",
		Tiers.path_for("res://addons/x/assets/a.jpg") == "res://addons/x/assets/a.jpg")

	Tiers.reset()
	DirAccess.make_dir_recursive_absolute("user://tier_test/low_only/tiers/low")
	var small := "user://tier_test/low_only/tiers/low/a.tres"
	ResourceSaver.save(Resource.new(), small)
	var original := "user://tier_test/low_only/assets/a.tres"
	Tiers.set_quality("low")
	_check("low draws the low file", Tiers.path_for(original) == small)
	Tiers.set_quality("medium")
	_check("medium never drops to the low file", Tiers.path_for(original) == original)

	Tiers.reset()
	store.value = 2
	_declare()
	Tiers.base_tiers["x"] = "medium"
	Tiers.packs["high"] = [{"id": "hi", "version": "1"}]
	var lower := Cloud.new()
	Tiers.watch(store, lower)
	_check("a folder whose assets are medium fetches high", lower.asked == ["hi"])
	_check("and draws it from the pack",
		Tiers.base_of("res://addons/x") == "medium" and Tiers.base_of("res://addons/y") == "high")

	Tiers.reset()
	await _off_thread()

	Tiers.reset()
	store.free()
	print("%d passed, %d failed" % [_passed, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


func _off_thread() -> void:
	var root := "user://tier_test/async"
	_save(root + "/assets/t.res", 8)
	_save(root + "/tiers/low/t.res", 2)
	var material := StandardMaterial3D.new()
	material.albedo_texture = load(root + "/assets/t.res") as Texture2D
	Tiers.register(material)
	var frames := get_tree().process_frame
	_check("nothing is polled while idle", not Tiers.busy() and frames.get_connections().is_empty())

	Tiers.set_quality("low")
	_check("the switch itself loads nothing", material.albedo_texture.get_width() == 8 and Tiers.busy())
	await _idle()
	_check("the file is swapped in once loaded", material.albedo_texture.get_width() == 2)
	_check("and polling stops", frames.get_connections().is_empty())

	Tiers.set_quality("high")
	_check("the shipped file goes back at once", material.albedo_texture.get_width() == 8 and not Tiers.busy())

	Tiers.set_quality("low")
	Tiers.set_quality("high")
	await _idle()
	_check("a load for a tier no longer wanted is dropped", material.albedo_texture.get_width() == 8)

	Tiers.set_quality("low")
	await get_tree().process_frame
	Tiers.set_quality("high")
	await _idle()
	_check("so is one already running", material.albedo_texture.get_width() == 8)
	_check("and polling stops again", frames.get_connections().is_empty())

	# A runtime copy of the texture (repainted): made again from each tier's file.
	var source := material.albedo_texture
	var painted := material.duplicate() as StandardMaterial3D
	painted.albedo_texture = Tiers.derived(_double(source), source, _double)
	Tiers.register(painted)
	_check("registering a copy on the drawn tier keeps it", painted.albedo_texture.get_width() == 16)
	Tiers.set_quality("low")
	await _idle()
	_check("a derived copy follows the tier down", painted.albedo_texture.get_width() == 4)
	Tiers.set_quality("high")
	await _idle()
	_check("and back up", painted.albedo_texture.get_width() == 16)


func _double(texture: Texture2D) -> Texture2D:
	var image := texture.get_image()
	return ImageTexture.create_from_image(Image.create(image.get_width() * 2, image.get_height() * 2, false, Image.FORMAT_RGBA8))


func _idle() -> void:
	for _frame in 600:
		if not Tiers.busy():
			return
		await get_tree().process_frame
	_check("loading finishes", false)


func _save(path: String, size: int) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	ResourceSaver.save(ImageTexture.create_from_image(Image.create(size, size, false, Image.FORMAT_RGB8)), path)


func _declare() -> void:
	Tiers.packs = {"very_high": [{"id": "vh", "version": "1"}], "ultra": [{"id": "ultra", "version": "1"}]}


func _check(what: String, ok: bool) -> void:
	if ok:
		_passed += 1
	else:
		_failed += 1
		print("  FAIL ", what)
