extends Node

## Headless checks for [GSFxDecals]: counts, pool cap, fade, switches, placed documents, config layering.
## Looks are checked with decals_demo.tscn.

const SECTIONS := 8
const CHECKS := 81

var _passed := 0
var _failed := 0
var _section_count := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_art()
	_blood()
	_fade()
	_sweeps()
	_switches()
	_placed()
	_config()
	await _blood_node()
	print("")
	print("%d sections, %d passed, %d failed" % [_section_count, _passed, _failed])
	if _section_count != SECTIONS or _passed + _failed != CHECKS:
		print("ERROR: %d sections and %d checks ran, %d and %d expected" % [_section_count, _passed + _failed, SECTIONS, CHECKS])
		get_tree().quit(1)
		return
	get_tree().quit(1 if _failed > 0 else 0)


func _make(cfg: GSFxDecalConfig = null) -> GSFxDecals:
	var d := GSFxDecals.new()
	add_child(d)
	var c := cfg if cfg != null else GSFxDecalConfig.new()
	c.seed_value = 7
	d.apply_config(c)
	return d


func _art() -> void:
	_section("The vendored art slices into textures")
	var frames := GSFxDecalSheet.blood_frames()
	_check(frames.size() == GSFxDecalSheet.BLOOD_FRAMES, "six blood frames")
	_check(frames[0].get_width() == frames[0].get_height() and frames[0].get_width() == 256, "frames are 256 square")
	var names := GSFxDecalSheet.graffiti_names()
	_check(names.size() == 7, "seven graffiti images")
	var all := true
	for n in names:
		var t := GSFxDecalSheet.graffiti(n)
		all = all and t != null and t.get_width() == GSFxDecalSheet.GRAFFITI[n].size.x
	_check(all, "each graffiti texture has its rectangle's width")
	_check(GSFxDecalSheet.graffiti(&"nope") == null, "an unknown name is null")
	var splats := GSFxDecalSheet.splat_frames()
	_check(splats.size() == GSFxDecalSheet.SPLAT_FRAMES and splats[0].get_width() == 128, "splat pack: 16 frames of 128")
	var gibs := true
	for i in range(GSFxDecalSheet.GIB_COUNT):
		var g := GSFxDecalSheet.gib(i)
		gibs = gibs and g != null and g.get_width() > 0 and g.get_width() <= GSFxDecalSheet.GIB_CELL
	_check(gibs, "all 21 gib sprites load, cropped to their pixels")
	_check(GSFxDecalSheet.gib(21) == null and GSFxDecalSheet.decal_image(&"gib_3") != null, "gib_N names resolve, out of range is null")
	_check(GSFxDecalSheet.decal_image(&"gib_x") == null, "a malformed gib name is null")
	var credits := FileAccess.get_file_as_string("res://addons/gs_fx/art/CREDITS.md")
	_check(credits.contains("splat_pack.png") and credits.contains("gibs.png"), "CREDITS.md names every vendored sheet")
	for f in ["blood_splatter.png", "graffiti.png", "splat_pack.png", "gibs.png"]:
		_check(FileAccess.file_exists("res://addons/gs_fx/art/" + f), "art file present: " + f)


func _blood() -> void:
	_section("Blood is pooled and capped, the oldest recycled")
	var cfg := GSFxDecalConfig.new()
	cfg.max_blood = 5
	var d := _make(cfg)
	var first := d.splatter(Vector3(0, 0, 0), Vector3.UP)
	_check(first != null and d.blood_count() == 1, "a splatter is spawned")
	_check(first.top_level and first.position.length() < 0.05, "it is placed in world space")
	for i in range(1, 12):
		d.splatter(Vector3(i, 0, 0), Vector3.UP)
	_check(d.blood_count() == 5, "never more than the cap: 12 spawned, 5 live")
	_check(d.pool_size() == 5, "no node was allocated past the cap")
	_check(d.get_child(0).get_child_count() == 5, "the scene holds exactly 5 nodes")
	var again := d.splatter(Vector3(99, 0, 0), Vector3.UP)
	_check(again == first or d.pool_size() == 5, "at the cap a node is reused")
	_check(again.position.distance_to(Vector3(99, 0, 0)) < 0.05, "the recycled node moved to the new hit")
	var wall := d.splatter(Vector3(0, 1, 0), Vector3(0, 0, 1))
	if wall is Decal:
		_check(wall.basis.y.is_equal_approx(Vector3(0, 0, 1)), "a Decal's projection axis is the surface normal")
		_check(wall.basis.is_orthonormal(), "the basis is a rotation")
	else:
		_check(wall.basis.z.is_equal_approx(Vector3(0, 0, 1)), "a quad faces along the normal")
		_check(wall.basis.is_orthonormal(), "the basis is a rotation")
	_check(d.describe().contains("5 blood"), "describe reports the count")
	d.queue_free()


func _fade() -> void:
	_section("Blood holds, fades, then returns to the pool")
	var cfg := GSFxDecalConfig.new()
	cfg.blood_hold = 10.0
	cfg.blood_fade = 4.0
	var d := _make(cfg)
	d.splatter(Vector3.ZERO, Vector3.UP)
	d.advance(9.0)
	_check(d.blood_count() == 1 and is_equal_approx(d.blood_alpha(0), 1.0), "fully visible during the hold")
	d.advance(3.0)
	_check(d.blood_count() == 1 and is_equal_approx(d.blood_alpha(0), 0.5), "half faded two seconds into a four-second fade")
	d.advance(2.0)
	_check(d.blood_count() == 0 and d.pool_size() == 1, "gone after the fade; the node is kept for reuse")
	var n := d.splatter(Vector3(1, 0, 0), Vector3.UP)
	_check(d.pool_size() == 1 and is_equal_approx(d.blood_alpha(0), 1.0) and n.visible, "the reused node is opaque again")
	cfg.blood_hold = 0.0
	d.advance(1000.0)
	_check(d.blood_count() == 1, "a hold of zero never fades")
	d.queue_free()


func _sweeps() -> void:
	_section("The native sweep keeps the script's blood and volumes")
	if not ClassDB.class_exists(GSFxSweep.CLASS):
		print("  (no native sweep here, both sides run the script)")
	var steps: Array[String] = []
	var picks: Array[Array] = []
	var insides: Array[String] = []
	var expired: Array[int] = []
	for on: bool in [true, false]:
		GSFxSweep.native = on
		steps.append(_blood_steps())
		var w := GSFxWeather.new()
		w._material = ShaderMaterial.new()
		w.definition = GSFxWeatherDef.new()
		for i in range(60):
			w.definition.volumes.append(AABB(Vector3(i * 1.7, 0, (i * 7) % 5), Vector3(2, 6, 3)))
		var row: Array = []
		var seen := ""
		for x: float in [0.0, 31.3, 55.5, 300.0]:
			row.append(w._pick(AABB(Vector3(x - 40.0, -3, -6), Vector3(80, 12, 12)), Vector3(x, 1, 0.3)))
			for key: String in ["vol_count", "vol_min", "vol_max"]:
				row.append(w._material.get_shader_parameter(key))
			w._update_inside(Vector3(x, 1, 1))
			seen += str(w.inside)
		picks.append(row)
		insides.append(seen)
		w.free()
		expired.append(_live_left())
	GSFxSweep.native = true
	_check(steps[0] == steps[1], "blood ages, fades and leaves on the same step")
	_check(picks[0] == picks[1], "the shader is told the same volumes")
	_check(insides[0] == insides[1], "the camera is inside the same volumes")
	_check(expired == [1, 1], "an effect whose time is up or whose node is gone leaves, the other stays")


## What sixteen steps leave of eight splatters of different ages.
func _blood_steps() -> String:
	var cfg := GSFxDecalConfig.new()
	cfg.blood_hold = 1.0
	cfg.blood_fade = 0.7
	var d := _make(cfg)
	var out := ""
	for i in range(16):
		if i < 8:
			d.splatter(Vector3(i, 0, 0), Vector3.UP)
		d.advance(0.13)
		out += "%d:" % d.blood_count()
		for n in range(d.blood_count()):
			out += "%.9f," % d.blood_alpha(n)
	d.free()
	return out


func _live_left() -> int:
	var fx := GSFxManager.new()
	var nodes: Array[Node3D] = []
	for i in range(3):
		nodes.append(Node3D.new())
		fx._live.append({"id": &"x", "node": nodes[i], "expires": 0 if i == 0 else 1 << 40, "scene": "", "decal": false})
	nodes[2].free()
	fx.advance(0.016)
	var left := fx._live.size()
	nodes[1].free()
	fx.free()
	return left


func _switches() -> void:
	_section("Gore, quality and mode switches")
	var cfg := GSFxDecalConfig.new()
	cfg.max_blood = 40
	var d := _make(cfg)
	for i in range(30):
		d.splatter(Vector3(i, 0, 0), Vector3.UP)
	_check(d.blood_count() == 30, "30 splatters under the full cap")
	cfg.quality = 1
	d.apply_config(cfg)
	_check(d.blood_count() == 10, "quality 1 trims to a quarter of the cap at once")
	cfg.quality = 0
	d.apply_config(cfg)
	_check(d.blood_count() == 0 and d.splatter(Vector3.ZERO, Vector3.UP) == null, "quality 0 draws no blood")
	cfg.quality = 3
	cfg.gore = false
	d.apply_config(cfg)
	_check(d.splatter(Vector3.ZERO, Vector3.UP) == null and d.blood_count() == 0, "gore off spawns nothing")
	cfg.gore = true
	d.apply_config(cfg)
	_check(d.splatter(Vector3.ZERO, Vector3.UP) != null, "gore on again spawns")
	cfg.mode = GSFxDecalConfig.Mode.MESH
	var m := _make(cfg)
	_check(not m.uses_decal_nodes() and m.splatter(Vector3.ZERO, Vector3.UP) is MeshInstance3D, "mesh mode builds quads")
	cfg.mode = GSFxDecalConfig.Mode.DECAL
	var dd := _make(cfg)
	_check(dd.uses_decal_nodes() and dd.splatter(Vector3.ZERO, Vector3.UP) is Decal, "decal mode builds Decal nodes")
	var q := _make(GSFxDecalConfig.new())
	q.config.quality = 0
	q.apply_config(q.config)
	var r := q.place({"image": "alien", "position": [0, 0, 0]})
	_check(r.ok and not q.get_child(1).visible, "quality 0 hides static decals too")
	for x in [d, m, dd, q]:
		x.queue_free()


func _placed() -> void:
	_section("Static decals come from data")
	var cfg := GSFxDecalConfig.new()
	cfg.max_static = 3
	var d := _make(cfg)
	var r := d.place({"id": "a", "image": "alien", "position": [1, 2, 3], "normal": [0, 0, 1], "width": 2.0})
	_check(r.ok and d.static_count() == 1, "a good document places one")
	var node: Node3D = r.value
	_check(node.position.distance_to(Vector3(1, 2, 3)) < 0.05, "at its position")
	var tex := GSFxDecalSheet.graffiti(&"alien")
	var expect_h := 2.0 * tex.get_height() / tex.get_width()
	var h: float = (node as Decal).size.z if node is Decal else ((node as MeshInstance3D).mesh as QuadMesh).size.y
	_check(is_equal_approx(h, expect_h), "height follows the image's aspect")
	_check(d.place({"id": "a", "image": "beast", "position": [0, 0, 0]}).code() == GSError.CODE_CONFLICT, "a duplicate id is refused")
	_check(d.place({"image": "zzz", "position": [0, 0, 0]}).code() == GSError.CODE_INVALID, "an unknown image is refused")
	_check(d.place({"image": "alien", "position": [0, 0]}).code() == GSError.CODE_INVALID, "a short position is refused")
	_check(d.place({"image": "alien", "position": [0, 0, 0], "normals": [0, 0, 1]}).code() == GSError.CODE_INVALID, "a misspelt key is refused")
	_check(d.place({"image": "alien", "position": [0, 0, 0], "width": 0}).code() == GSError.CODE_INVALID, "a zero width is refused")
	_check(d.static_count() == 1, "none of the bad ones was placed")
	var batch := d.place_all([{"image": "spider", "position": [0, 0, 0]}, {"image": "robot", "position": [1, 0, 0]}])
	_check(batch.ok and batch.value == 2 and d.static_count() == 3, "place_all places a list")
	_check(d.place({"image": "beast", "position": [0, 0, 0]}).code() == GSError.CODE_STATE, "past max_static is refused")
	d.config.max_static = 0
	_check(d.place({"id": "x", "image": "beast", "position": [0, 0, 0]}).ok, "max_static 0 is unlimited")
	d.remove(&"x")
	d.config.max_static = 3
	_check(d.remove(&"a") and not d.remove(&"a") and d.static_count() == 2, "remove frees a slot, once")
	var before := d.static_count()
	var bad := d.place_all([{"image": "robot", "position": [0, 0, 0]}, {"image": "nope", "position": [0, 0, 0]}])
	_check(not bad.ok and bad.error.message.contains("decal 1") and d.static_count() == before, "a bad document in a list places none")
	d.clear_static()
	_check(d.static_count() == 0, "clear_static empties")
	d.queue_free()


func _config() -> void:
	_section("The config layers like every GSConfig")
	var cfg := GSFxDecalConfig.new()
	_check(cfg.gore and cfg.quality == 3 and cfg.max_blood == 96, "defaults")
	var unknown := cfg.apply_dictionary({"max_blood": 12, "gore": "false", "blood_hold": 3, "blood_colour": "#40ff40"}, "test")
	_check(cfg.max_blood == 12 and not cfg.gore and is_equal_approx(cfg.blood_hold, 3.0), "a dictionary overrides the defaults")
	_check(cfg.validate().ok, "the result validates")
	cfg.blood_colour = "banana"
	_check(not cfg.validate().ok, "a bad colour fails validation")
	cfg.blood_colour = "#40ff40"
	cfg.blood_size_min = 3.0
	_check(not cfg.validate().ok, "min above max fails validation")
	_check(cfg.env_prefix() == "GS_FX_DECAL_" and cfg.cli_prefix() == "--decal-", "environment and command-line prefixes")
	OS.set_environment("GS_FX_DECAL_MAX_BLOOD", "33")
	var envd := GSFxDecalConfig.new()
	envd.apply_env()
	OS.unset_environment("GS_FX_DECAL_MAX_BLOOD")
	_check(envd.max_blood == 33, "the environment overrides")
	var file := "user://decal_cfg_test.json"
	var f := FileAccess.open(file, FileAccess.WRITE)
	f.store_string('{"quality": 1, "max_blood": 40}')
	f.close()
	var fd := GSFxDecalConfig.new()
	_check(fd.apply_json_file(file).ok and fd.quality == 1 and fd.max_blood == 40, "a JSON file overrides")
	_check(fd.effective_blood_cap() == 10, "the effective cap is a quarter of 40 at quality 1")
	var d := _make(fd)
	for i in range(30):
		d.splatter(Vector3.ZERO, Vector3.UP)
	_check(d.blood_count() == 10, "the layered config governs the pool")
	_check(cfg.unknown_keys.is_empty() and unknown.size() == 4, "four keys applied, none unknown")
	var tint := _make(envd)
	envd.blood_colour = "#40ff40"
	tint.apply_config(envd)
	var n := tint.splatter(Vector3.ZERO, Vector3.UP)
	var col: Color = n.modulate if n is Decal else (n.material_override as StandardMaterial3D).albedo_color
	_check(col.g > col.r, "the blood colour tints the splatter")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
	d.queue_free()
	tint.queue_free()


func _blood_node() -> void:
	_section("GSFxBlood casts to the surface behind a hit and under a victim")
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(20, 1, 20)
	shape.shape = box
	floor_body.add_child(shape)
	add_child(floor_body)
	floor_body.global_position = Vector3(0, -0.5, 0)
	var b := GSFxBlood.new()
	add_child(b)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_check(b.splat_below(Vector3.ZERO) != null, "under a victim: the floor is found")
	_check(b.decals.blood_count() == 1, "and one splatter lives")
	_check(b.splat_below(Vector3(0, -6, 0)) == null, "no surface in reach, none drawn")
	_check(b.splat_behind(Vector3(0, 3, 0), Vector3(0, 1.5, 0)) != null, "behind a hit: the surface beyond the point")
	_check(b.splat_behind(Vector3.ONE, Vector3.ONE) == null, "a zero-length shot draws none")
	var burst := b.splat_burst(Vector3(0, 1, 0), Vector3.DOWN, 5, 0.3)
	_check(burst.size() == 5, "a burst fanned down paints the floor once per ray")
	_check(b.splat_burst(Vector3(0, 1, 0), Vector3.DOWN, 0).is_empty() and b.splat_burst(Vector3.ZERO, Vector3.ZERO, 4).is_empty(), "no rays or no direction draws none")
	b.mask = 0
	_check(b.splat_below(Vector3.ZERO) == null, "a mask that excludes the floor draws none")
	b.mask = 0xFFFFFFFF
	_check(b.splat_at(Vector3.ZERO, Vector3.UP) == null, "a server splat with no camera draws none")
	var cam := Camera3D.new()
	add_child(cam)
	cam.global_position = Vector3(0, 2, 5)
	var drawn := 0
	for i in 40:
		if b.splat_at(Vector3(i * 0.1, 0, 0), Vector3.UP) != null:
			drawn += 1
	_check(drawn == GSFxBlood.SPLATS_PER_SECOND, "server splats are limited per second (%d)" % drawn)
	_check(b.splat_at(Vector3(500, 0, 0), Vector3.UP, 60.0) == null, "and none far from the camera")
	b.decals.config.gore = false
	_check(b.splat_below(Vector3.ZERO) == null, "gore off draws none")
	b.clear()
	_check(b.decals.blood_count() == 0, "clear empties the pool")
	b.queue_free()
	cam.queue_free()
	floor_body.queue_free()


func _section(title: String) -> void:
	_section_count += 1
	print("")
	print("-- %s" % title)


func _check(condition: bool, what: String) -> void:
	if condition:
		_passed += 1
		print("   ok   %s" % what)
	else:
		_failed += 1
		print("  FAIL  %s" % what)
