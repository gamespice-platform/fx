class_name GSFxBreak
extends Node

## Splinters, shards, sparks or chunks, and a crack, where a prop breaks, keyed by its material. A game adds one node and calls [method burst] from its break signal; nothing here touches the simulation.
## CPUParticles3D everywhere: bursts are a few dozen one-shot particles, and GPU particles would cost a browser a shader compile.
## Burst roots and their emitters are pooled ([member GSFxBreakConfig.pool]): re-armed by restarting, parked hidden when done.

const CHANNEL := "fx.break"
const MATERIALS: PackedStringArray = ["glass", "wood", "metal", "stone", "plastic"]
const SOUND_VARIANTS := 3

## Source material names (and a few common ones) onto the five this draws.
const ALIASES := {
	"unbreakable_glass": "glass", "glass_frosted": "glass", "window": "glass",
	"plank": "wood", "crate": "wood", "cardboard": "wood", "paper": "wood",
	"concrete": "stone", "rock": "stone", "tile": "stone", "brick": "stone", "ceramic": "stone",
	"tin": "metal", "plate": "metal", "computer": "metal",
	"flesh": "plastic", "web": "plastic", "rubber": "plastic",
}

var config := GSFxBreakConfig.new()
## Why the last [method burst] returned null, empty after one that spawned.
var last_refusal := ""
## Bursts drawn since this node entered the tree.
var spawned := 0
## Burst roots built since this node entered the tree; with [member GSFxBreakConfig.pool] on it stops
## at the busiest moment (at most [member GSFxBreakConfig.max_live]).
var built := 0

var _live: Array[Node3D] = []
var _idle: Array[Node3D] = []
var _ramps := {}
var _quad: QuadMesh = null
var _rng := RandomNumberGenerator.new()
var _materials := {}
var _streams := {}


func _ready() -> void:
	apply_config(config)


func apply_config(cfg: GSFxBreakConfig) -> void:
	config = cfg
	if cfg.seed_value != 0:
		_rng.seed = cfg.seed_value
	else:
		_rng.randomize()


## Takes `fx_quality` (0 off) from a GameSpice Settings manager, duck-typed: GameSpice FX does not depend on it.
func follow(store: Object) -> void:
	if store == null:
		return
	config.enabled = store.get_int(&"fx_quality", 3) > 0
	if not store.changed.is_connected(_on_changed):
		store.changed.connect(_on_changed.bind(store))


func _on_changed(key: StringName, _value: Variant, _why: StringName, store: Object) -> void:
	if key == &"fx_quality":
		config.enabled = store.get_int(&"fx_quality", 3) > 0


## The material this draws for [param name]: one of [constant MATERIALS], else glass for anything unknown.
static func canonical(name: String) -> StringName:
	var n := name.to_lower()
	if MATERIALS.has(n):
		return StringName(n)
	return StringName(String(ALIASES.get(n, "glass")))


func live_count() -> int:
	_prune()
	return _live.size()


## A burst of [param material] at [param at], thrown along [param normal] (the broken face's outward
## direction), [param size] about the prop's width in metres. Returns its root, or null with
## [member last_refusal] set. The root ends itself after its lifetime: parked hidden for the next burst
## when [member GSFxBreakConfig.pool] is on, freed when it is off. Do not hold it past its lifetime.
func burst(material: String, at: Vector3, normal: Vector3 = Vector3.UP, size: float = 1.0) -> Node3D:
	last_refusal = ""
	if not is_inside_tree():
		last_refusal = "not in the tree"
		return null
	if not config.enabled:
		last_refusal = "disabled"
		return null
	if GSPlatform.is_headless() and not config.headless:
		last_refusal = "headless"
		return null
	_prune()
	if config.max_live > 0 and _live.size() >= config.max_live:
		last_refusal = "too many live"
		return null
	var kind := canonical(material)
	var root := _take(kind)
	root.global_transform = Transform3D(Basis.IDENTITY, at)
	root.visible = true
	root.serial += 1
	var up := normal.normalized() if normal.length() > 0.001 else Vector3.UP
	var width := clampf(size, 0.1, 6.0)
	var count := mini(int(round(_base_count(kind) * (0.5 + width * 0.5) * config.effective_scale())), config.max_particles)
	var lifetime := 0.0
	if count > 0:
		lifetime = _particles(root, kind, count, up, width)
	else:
		_attach(root, root.pieces, false)
		_attach(root, root.dust, false)
	var heard := 0.0
	if config.sounds:
		heard = _sound(root, kind)
	else:
		_attach(root, root.crack, false)
	lifetime = maxf(lifetime, heard)
	_live.append(root)
	spawned += 1
	var serial := root.serial
	get_tree().create_timer(maxf(lifetime, 0.1) + 0.3).timeout.connect(func() -> void: _end(root, serial))
	GSLog.trace(CHANNEL, "break", {"material": String(kind), "particles": count})
	return root


## What a first [method burst] of each of [param kinds] would compile and load, made now so a game warms it under its loading cover
## (GSGameScenePrewarm.start, GSLoadGate.warm_up): each kind's particle mesh with its material and the dust quad, returned for drawing;
## the crack sounds are loaded and kept when [member GSFxBreakConfig.sounds] is on. The first wood burst otherwise held a frame
## 76 ms in buses-from-hell.
func warm_items(kinds: PackedStringArray = MATERIALS) -> Array[Resource]:
	var out: Array[Resource] = []  # perf-lint: allow alloc once, under the loading cover
	for material: String in kinds:
		var kind := canonical(material)
		var mesh := _mesh(kind)
		if not out.has(mesh):
			out.append(mesh)
		if config.sounds:
			for v in SOUND_VARIANTS:
				var _s := _stream(kind, v)
	out.append(_dust_quad())
	return out


## Bursts parked for reuse.
func idle_count() -> int:
	return _idle.size()


## Ends every live burst now (a map change, a test): parked for reuse, or freed with pooling off.
func park_all() -> void:
	while not _live.is_empty():
		var n: Variant = _live.pop_back()
		if is_instance_valid(n):
			_end(n as _Burst, (n as _Burst).serial)


## Frees the parked bursts; the next ones are built again.
func clear_pool() -> void:
	for n in _idle:
		if is_instance_valid(n):
			n.queue_free()
	_idle.clear()


## A parked root when pooling is on and one is idle, else a new one (the old path).
func _take(kind: StringName) -> _Burst:
	if config.pool and not _idle.is_empty():
		var reused := _idle.pop_back() as _Burst
		if is_instance_valid(reused):
			return reused
	var root := _Burst.new()
	root.name = "Break_%s" % kind  # perf-lint: allow string_build cold path: only when a new root is built
	add_child(root)
	built += 1
	return root


## Retires [param root] if it still belongs to the burst [param serial] (a root parked early and reused
## keeps the old burst's timer, which must not end the new one).
func _end(root: _Burst, serial: int) -> void:
	if not is_instance_valid(root) or root.serial != serial or _idle.has(root):
		return
	_live.erase(root)
	if not config.pool or (config.pool_max_idle > 0 and _idle.size() >= config.pool_max_idle):
		root.queue_free()
		return
	if root.pieces != null:
		root.pieces.emitting = false
	if root.dust != null:
		root.dust.emitting = false
	if root.crack != null:
		root.crack.stop()
	root.visible = false
	_idle.append(root)


## Puts [param node] under [param root] or takes it out (kept on the root for the next burst), so a reused
## burst has exactly the children a fresh one would.
static func _attach(root: _Burst, node: Node, want: bool) -> void:
	if node == null:
		return
	var inside := node.get_parent() == root
	if want and not inside:
		root.add_child(node)
	elif not want and inside:
		root.remove_child(node)


static func _base_count(kind: StringName) -> int:
	match kind:
		&"glass":
			return 28
		&"wood":
			return 22
		&"metal":
			return 18
		&"stone":
			return 16
	return 14


func _particles(root: _Burst, kind: StringName, count: int, up: Vector3, width: float) -> float:
	var p := root.pieces
	if p == null:
		p = CPUParticles3D.new()
		p.name = "Pieces"
		p.one_shot = true
		p.explosiveness = 0.95
		p.local_coords = false
		p.spread = 70.0
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.gravity = Vector3(0.0, -9.8, 0.0)
		p.angular_velocity_min = -540.0
		p.angular_velocity_max = 540.0
		p.initial_velocity_min = 1.0
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		p.lifetime = 1.3
		p.scale_amount_min = 0.7
		p.scale_amount_max = 1.5
		root.pieces = p
	var amount := maxi(count, 1)
	if p.amount != amount:
		p.amount = amount
	p.direction = up
	p.emission_sphere_radius = 0.15 * width
	p.mesh = _mesh(kind)
	p.initial_velocity_max = 5.0 if kind == &"metal" else 3.5
	_attach(root, p, true)
	p.restart()
	p.emitting = true
	var life := p.lifetime
	# A mid-tone, low-alpha haze: bright sprites stack to white, too dim and it vanishes.
	if kind != &"wood" and kind != &"stone":
		_attach(root, root.dust, false)
		return life
	var dust := root.dust
	if dust == null:
		dust = CPUParticles3D.new()
		dust.name = "Dust"
		dust.one_shot = true
		dust.explosiveness = 1.0
		dust.local_coords = false
		dust.spread = 90.0
		dust.initial_velocity_min = 0.3
		dust.initial_velocity_max = 1.2
		dust.gravity = Vector3(0.0, 0.2, 0.0)
		dust.lifetime = 0.9
		dust.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		dust.mesh = _dust_quad()
		root.dust = dust
	var dust_amount := maxi(count / 3, 2)
	if dust.amount != dust_amount:
		dust.amount = dust_amount
	dust.direction = up
	dust.scale_amount_min = 0.45 * width
	dust.scale_amount_max = 0.8 * width
	dust.color_ramp = _dust_ramp(kind)
	_attach(root, dust, true)
	dust.restart()
	dust.emitting = true
	return life


## One colour ramp per dusty material, shared by every burst of it.
func _dust_ramp(kind: StringName) -> Gradient:
	var key := String(kind)
	if _ramps.has(key):
		return _ramps[key]
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.5, 0.44, 0.36, 0.35) if kind == &"wood" else Color(0.5, 0.5, 0.48, 0.35))
	ramp.set_color(1, Color(0.4, 0.36, 0.3, 0.0))
	_ramps[key] = ramp
	return ramp


## The soft sprite quad every dust emitter draws.
func _dust_quad() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
		_quad.material = GSFxSoftSprite.material(Color.WHITE, false)
	return _quad


func _mesh(kind: StringName) -> Mesh:
	var key := String(kind)
	if _materials.has(key):
		return _materials[key]
	var mat := StandardMaterial3D.new()
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mesh: Mesh
	match kind:
		&"glass":
			mat.albedo_color = Color(0.75, 0.92, 1.0, 0.55)
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			var shard := PrismMesh.new()
			shard.size = Vector3(0.07, 0.11, 0.01)
			mesh = shard
		&"wood":
			mat.albedo_color = Color(0.62, 0.43, 0.24)
			var splinter := BoxMesh.new()
			splinter.size = Vector3(0.035, 0.035, 0.26)
			mesh = splinter
		&"metal":
			mat.albedo_color = Color(1.0, 0.82, 0.4)
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.emission_enabled = true
			mat.emission = Color(1.0, 0.6, 0.2)
			var spark := BoxMesh.new()
			spark.size = Vector3(0.015, 0.015, 0.07)
			mesh = spark
		&"stone":
			mat.albedo_color = Color(0.5, 0.5, 0.48)
			var chunk := BoxMesh.new()
			chunk.size = Vector3(0.08, 0.06, 0.07)
			mesh = chunk
		_:
			mat.albedo_color = Color(0.85, 0.25, 0.2)
			var piece := BoxMesh.new()
			piece.size = Vector3(0.07, 0.04, 0.06)
			mesh = piece
	mesh.material = mat
	_materials[key] = mesh
	return mesh


func _sound(root: _Burst, kind: StringName) -> float:
	var stream := _stream(kind, _rng.randi() % SOUND_VARIANTS)
	if stream == null:
		_attach(root, root.crack, false)
		return 0.0
	var a := root.crack
	if a == null:
		a = AudioStreamPlayer3D.new()
		a.name = "Crack"
		a.unit_size = 8.0
		a.max_distance = 60.0
		root.crack = a
	a.stream = stream
	a.volume_db = config.volume_db
	a.pitch_scale = _rng.randf_range(0.9, 1.1)
	_attach(root, a, true)
	a.play()
	return stream.get_length()


func _stream(kind: StringName, variant: int) -> AudioStream:
	var path := "%s/art/break_sounds/%s_%d.ogg" % [(GSFxBreak as Script).resource_path.get_base_dir().get_base_dir(), kind, variant]
	if _streams.has(path):
		return _streams[path]
	var s: AudioStream = null
	if ResourceLoader.exists(path):
		s = load(path) as AudioStream
	if s == null:
		GSLog.warn(CHANNEL, "break sound missing", {"path": path})
	_streams[path] = s
	return s


func describe() -> Dictionary:
	return {"enabled": config.enabled, "scale": config.effective_scale(), "live": _live.size(), "spawned": spawned,
		"pool": config.pool, "idle": _idle.size(), "built": built}


func _prune() -> void:
	var alive: Array[Node3D] = []
	for n in _live:
		if is_instance_valid(n):
			alive.append(n)
	_live = alive


## A burst root and its emitters. Children it does not need this time are taken out of the tree and kept
## here, and freed with it.
class _Burst extends Node3D:
	var serial := 0
	var pieces: CPUParticles3D = null
	var dust: CPUParticles3D = null
	var crack: AudioStreamPlayer3D = null

	func _notification(what: int) -> void:
		if what != NOTIFICATION_PREDELETE:
			return
		for n: Node in [pieces, dust, crack]:
			if n != null and is_instance_valid(n) and n.get_parent() == null:
				n.free()
