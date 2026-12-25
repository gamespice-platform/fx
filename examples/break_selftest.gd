extends Node

## Headless checks for [GSFxBreak]: one burst per material with particles and a sound, aliases, frees
## itself, off spawns none, the caps, a headless refusal, pooled reuse that looks like a fresh burst and
## a pool that stays bounded, config layering. Looks: break_demo.tscn.

const SECTIONS := 9
const CHECKS := 62

var _passed := 0
var _failed := 0
var _section_count := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_materials()
	_aliases()
	_switches()
	_caps()
	await _frees()
	_reuse()
	_bounded()
	_config()
	_warm_items()
	print("")
	print("%d sections, %d passed, %d failed" % [_section_count, _passed, _failed])
	if _section_count != SECTIONS or _passed + _failed != CHECKS:
		print("ERROR: %d sections and %d checks ran, %d and %d expected" % [_section_count, _passed + _failed, SECTIONS, CHECKS])
		get_tree().quit(1)
		return
	get_tree().quit(1 if _failed > 0 else 0)


func _make(cfg: GSFxBreakConfig = null) -> GSFxBreak:
	var b := GSFxBreak.new()
	var c := cfg if cfg != null else GSFxBreakConfig.new()
	c.headless = true
	c.seed_value = 5
	b.config = c
	add_child(b)
	return b


func _materials() -> void:
	_section("each material spawns particles and a sound")
	var b := _make()
	for m: String in GSFxBreak.MATERIALS:
		var n := b.burst(m, Vector3(1, 2, 3), Vector3.UP, 1.0)
		_check(n != null, "%s spawns" % m)
		if n == null:
			_check(false, "%s has particles" % m)
			_check(false, "%s has a sound" % m)
			continue
		var p := n.get_node_or_null("Pieces") as CPUParticles3D
		_check(p != null and p.amount > 0 and p.emitting, "%s has emitting particles" % m)
		_check(n.get_node_or_null("Crack") is AudioStreamPlayer3D and (n.get_node("Crack") as AudioStreamPlayer3D).stream != null,
			"%s has a sound with a stream" % m)
	_check(b.spawned == 5, "five bursts counted")
	b.queue_free()


func _aliases() -> void:
	_section("source material names map onto the five")
	_check(GSFxBreak.canonical("concrete") == &"stone", "concrete is stone")
	_check(GSFxBreak.canonical("unbreakable_glass") == &"glass", "unbreakable_glass is glass")
	_check(GSFxBreak.canonical("computer") == &"metal", "computer is metal")
	_check(GSFxBreak.canonical("Wood") == &"wood", "case is ignored")
	_check(GSFxBreak.canonical("nonsense") == &"glass", "unknown falls back to glass")


func _switches() -> void:
	_section("off, no sound, scale 0, headless")
	var cfg := GSFxBreakConfig.new()
	cfg.enabled = false
	var b := _make(cfg)
	_check(b.burst("wood", Vector3.ZERO) == null and b.last_refusal == "disabled", "disabled spawns none")
	b.config.enabled = true
	b.config.sounds = false
	var n := b.burst("wood", Vector3.ZERO)
	_check(n != null and n.get_node_or_null("Crack") == null, "sounds off: particles only")
	b.config.sounds = true
	b.config.scale = 0.0
	n = b.burst("glass", Vector3.ZERO)
	_check(n != null and n.get_node_or_null("Pieces") == null and n.get_node_or_null("Crack") != null, "scale 0: sound only")
	b.config.scale = 1.0
	b.config.headless = false
	_check(b.burst("wood", Vector3.ZERO) == null and b.last_refusal == "headless", "a headless process draws nothing unless told to")
	b.queue_free()


func _caps() -> void:
	_section("particle and live caps")
	var cfg := GSFxBreakConfig.new()
	cfg.max_particles = 10
	cfg.max_live = 3
	var b := _make(cfg)
	var n := b.burst("glass", Vector3.ZERO, Vector3.UP, 6.0)
	_check((n.get_node("Pieces") as CPUParticles3D).amount <= 10, "a big prop is held to max_particles")
	b.burst("wood", Vector3.ZERO)
	b.burst("wood", Vector3.ZERO)
	_check(b.live_count() == 3, "three live")
	_check(b.burst("wood", Vector3.ZERO) == null and b.last_refusal == "too many live", "the fourth is refused")
	b.config.max_live = 0
	_check(b.burst("wood", Vector3.ZERO) != null, "max_live 0 is unlimited")
	b.queue_free()


func _frees() -> void:
	_section("a burst ends itself: parked with the pool, freed without")
	var b := _make()
	var n := b.burst("wood", Vector3.ZERO)
	var cfg := GSFxBreakConfig.new()
	cfg.pool = false
	var old := _make(cfg)
	var o := old.burst("wood", Vector3.ZERO)
	var ref: WeakRef = weakref(o)
	_check(n.get_parent() == b and o.get_parent() == old, "under the node")
	await get_tree().create_timer(4.0).timeout
	_check(is_instance_valid(n) and not n.visible and b.idle_count() == 1 and b.live_count() == 0, "pooled: parked hidden after its lifetime")
	_check(ref.get_ref() == null and old.get_child_count() == 0, "pool off: gone after its lifetime")
	_check(b.burst("wood", Vector3.ZERO) == n and b.built == 1, "the next burst reuses the parked one")
	_check(old.burst("wood", Vector3.ZERO) != null and old.built == 2, "pool off builds a new one")
	b.queue_free()
	old.queue_free()


func _reuse() -> void:
	_section("a reused burst looks like a fresh one")
	var b := _make()
	var first := b.burst("glass", Vector3(9, 9, 9), Vector3.RIGHT, 4.0)
	first.rotation = Vector3(0.3, 0.2, 0.1)
	b.park_all()
	_check(b.idle_count() == 1 and not first.visible and b.live_count() == 0, "park_all parks it hidden")
	var cfg := GSFxBreakConfig.new()
	cfg.pool = false
	var fresh := _make(cfg)
	for m: String in GSFxBreak.MATERIALS:
		var want := fresh.burst(m, Vector3(1, 2, 3), Vector3(0, 0, 1), 1.5)
		var got := b.burst(m, Vector3(1, 2, 3), Vector3(0, 0, 1), 1.5)
		var same := got == first and _look(got) == _look(want)
		_check(same, "%s: the reused root looks like a fresh one" % m)
		if not same:
			print("        reused %s\n        fresh  %s" % [_look(got), _look(want)])
		b.park_all()
		fresh.park_all()
	_check(b.built == 1, "one root served every material")
	b.config.sounds = false
	var quiet := b.burst("wood", Vector3.ZERO)
	_check(quiet == first and quiet.get_node_or_null("Crack") == null and quiet.get_node_or_null("Dust") != null,
		"sounds off on a reused burst: no Crack child, Dust kept")
	b.park_all()
	b.config.sounds = true
	var shards := b.burst("glass", Vector3.ZERO)
	_check(shards.get_node_or_null("Dust") == null and shards.get_node_or_null("Crack") != null, "glass after wood: no Dust, the Crack is back")
	b.park_all()
	b.config.scale = 0.0
	var sound_only := b.burst("glass", Vector3.ZERO)
	_check(sound_only.get_node_or_null("Pieces") == null and sound_only.get_node_or_null("Crack") != null, "scale 0 on a reused burst: sound only")
	b.queue_free()
	fresh.queue_free()


func _bounded() -> void:
	_section("the pool does not grow under repeated breaks")
	var cfg := GSFxBreakConfig.new()
	cfg.max_live = 4
	var b := _make(cfg)
	for round_i in 50:
		for i in 4:
			b.burst(GSFxBreak.MATERIALS[(round_i + i) % 5], Vector3(i, 0, 0))
		b.park_all()
	_check(b.spawned == 200, "200 bursts drawn")
	_check(b.built == 4 and b.idle_count() == 4, "four roots built, all parked")
	_check(b.get_child_count() == 4, "four nodes under the break node")
	b.config.pool_max_idle = 2
	for i in 4:
		b.burst("wood", Vector3.ZERO)
	b.park_all()
	_check(b.idle_count() == 2, "pool_max_idle 2 keeps two and frees the rest")
	b.clear_pool()
	_check(b.idle_count() == 0, "clear_pool empties it")
	var off_cfg := GSFxBreakConfig.new()
	off_cfg.pool = false
	off_cfg.max_live = 4
	var off := _make(off_cfg)
	for round_i in 10:
		for i in 4:
			off.burst("stone", Vector3.ZERO)
		off.park_all()
	_check(off.built == 40 and off.idle_count() == 0, "pool off: the old path builds every burst and keeps none")
	b.queue_free()
	off.queue_free()


## What a player would see of a burst, comparable with ==.
func _look(n: Node3D) -> Dictionary:
	var names: Array[String] = []
	for c in n.get_children():
		names.append(String(c.name))
	names.sort()
	var d := {"visible": n.visible, "xform": n.global_transform, "children": names}
	var p := n.get_node_or_null("Pieces") as CPUParticles3D
	if p != null:
		d["pieces"] = [p.amount, p.emitting, p.one_shot, p.local_coords, p.direction, p.spread, p.emission_sphere_radius,
			p.initial_velocity_min, p.initial_velocity_max, p.lifetime, p.gravity, p.scale_amount_min, p.scale_amount_max,
			p.mesh.get_class(), ((p.mesh as PrimitiveMesh).material as StandardMaterial3D).albedo_color]
	var dust := n.get_node_or_null("Dust") as CPUParticles3D
	if dust != null:
		d["dust"] = [dust.amount, dust.emitting, dust.direction, dust.scale_amount_min, dust.scale_amount_max,
			dust.color_ramp.get_color(0), dust.color_ramp.get_color(1), dust.mesh.get_class()]
	var a := n.get_node_or_null("Crack") as AudioStreamPlayer3D
	if a != null:
		d["crack"] = [a.stream != null, a.volume_db, a.unit_size, a.max_distance]
	return d


func _config() -> void:
	_section("config layering")
	var cfg := GSFxBreakConfig.new()
	var rep: Variant = cfg.apply_dictionary({"enabled": false, "scale": 2.0, "max_live": 4})
	_check(not cfg.enabled and cfg.scale == 2.0 and cfg.max_live == 4, "a dictionary sets keys")
	_check(cfg.effective_scale() == 0.0, "disabled has no effective scale")
	cfg.enabled = true
	_check(cfg.env_prefix() == "GS_FX_BREAK_" and cfg.cli_prefix() == "--break-", "env and cli prefixes")
	_check(cfg.validate().ok, "valid")
	cfg.max_live = -1
	_check(not cfg.validate().ok, "negative caps are refused")
	_check(rep != null, "apply_dictionary reports")
	cfg.max_live = 4
	_check(cfg.pool and cfg.pool_max_idle == 0, "pooled by default, idle pool unlimited (0)")
	cfg.pool_max_idle = -1
	_check(not cfg.validate().ok, "a negative pool_max_idle is refused")


func _warm_items() -> void:
	_section("warm_items hands over what a first burst would compile")
	var b := _make()
	var items := b.warm_items()
	_check(items.size() == GSFxBreak.MATERIALS.size() + 1, "one mesh per material and the dust quad")
	var meshes_ok := true
	for item: Variant in items:
		meshes_ok = meshes_ok and item is Mesh and (item as Mesh).surface_get_material(0) != null
	_check(meshes_ok, "every item is a mesh with its material")
	_check(b.warm_items(PackedStringArray(["crate"]))[0] == items[GSFxBreak.MATERIALS.find("wood")], "an alias warms the same cached mesh")
	var n := b.burst("wood", Vector3.ZERO)
	_check(n != null and (n.get_node("Pieces") as CPUParticles3D).mesh == items[GSFxBreak.MATERIALS.find("wood")],
		"a burst draws the mesh that was warmed")
	b.queue_free()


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
