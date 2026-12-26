class_name GSFxManager
extends Node

## The node a game holds: an id and a place, and an effect appears — or honestly does not.
##
## [codeblock]
## var fx := GSFxManager.new()
## fx.catalogue = my_catalogue
## add_child(fx)
## fx.setup()
##
## fx.viewer_position = camera.global_position    # once a frame
## fx.spawn(&"muzzle_flash", muzzle.global_transform)
## fx.spawn_decal(&"bullet_hole", hit_transform)
## fx.shake_at(&"grenade", where)
##
## fx.advance(delta)                              # once a frame
## camera.position = base + fx.shake.offset()
## [/codeblock]
##
## **Every refusal here is safe, and that is a property rather than a hope.** An effect
## never changes the simulation, so a client over budget, on a low quality tier, too far
## away, or still downloading its content, is playing the same game as everybody else. The
## moment an effect is allowed to deal damage or move a body, none of this is true — which
## is why GameSpice Combat owns damage and GameSpice Effects owns what happens over time.

const SERVICE := &"gs_fx"
const CHANNEL := "fx"

## Something was spawned, or was refused and why. A settings screen and a profiler both
## want this, and so does anybody wondering where the smoke went.
signal spawned(id: StringName, node: Node, why: StringName)

## A screen flash was asked for. [param applied] is false when it was capped, rate
## limited, or refused by the player's own setting.
signal flashed(id: StringName, colour: Color, peak: float, applied: bool)

@export var catalogue: GSFxCatalogue = null

@export var config: GSFxConfig = null

## Where spawned effects are parented. Resolved per instance, in the inspector.
##
## A [GSNodeRef] rather than a path, for the family's rule and for a practical reason: an
## effect parented into the world is destroyed with the world on a map change, and one
## parented to the manager is not. Which of those a game wants is a decision the game
## makes, not this addon.
@export var world_ref: GSNodeRef = null

@export var register_as_service: bool = true

## Layers [method spawn_decal] looks for a surface on; 0 skips the check and trusts the caller.
@export_flags_3d_physics var decal_surface_mask: int = 0xFFFFFFFF

## How far either side of the requested point a decal may be moved onto a surface.
@export var decal_reach: float = 0.3

## Where the camera is, for culling. A game sets this once a frame.
var viewer_position: Vector3 = Vector3.ZERO

## Which way it is looking, for [member GSFxConfig.cull_behind].
var viewer_forward: Vector3 = Vector3.FORWARD

## The shake, which computes a value and touches no camera.
var shake: GSFxShake = null

## The current screen flash colour and strength. A game draws it; this does not.
##
## Same rule as the shake and as GameSpice Spectate's camera: one implementation serves a 3D
## game, a 2D one and a headless suite because it produces a number rather than a
## [ColorRect].
var flash_colour: Color = Color(0, 0, 0, 0)

var _world: Node = null
var _live: Array[Dictionary] = []
var _sweep: Object = GSFxSweep.of(self, GSFxManager)
var _decals: Array[Dictionary] = []
var _concurrent: Dictionary = {}
var _budget_left := 0
## What started since the last [method advance]: the only effects a higher-priority request
## may displace, because nobody has seen a frame of them yet.
var _this_frame: Array[Dictionary] = []
var _flash_times: Array[int] = []
var _flash_decay_ms := 250
var _scene_cache: Dictionary = {}
## Retired instances of [member GSFxDef.pooled] effects, out of the tree and ready for
## [method _instance], beside the scene path each came from (parallel arrays, newest last).
var _pool_nodes: Array[Node] = []
var _pool_scenes := PackedStringArray()
## Per scene path: whether its instances may be pooled (no script anywhere in them).
var _poolable: Dictionary[String, bool] = {}
## Idle [member GSFxDef.pooled] decals, out of the tree (see [member GSFxConfig.decal_pool]).
var _decal_pool := GSFxDecalPool.new()
## Decals reused instead of instanced: moved in place from a full ring, or taken from the
## idle pool. Read by benches and the selftest.
var decals_reused := 0


func _init() -> void:
	shake = GSFxShake.new()
	if config == null:
		config = GSFxConfig.new()


func setup() -> GSResult:
	if catalogue == null:
		catalogue = GSFxCatalogue.new()
	var res := catalogue.validate()
	if not res.ok:
		return res.wrap("fx catalogue")
	if config == null:
		config = GSFxConfig.new()
	var cres := config.validate()
	if not cres.ok:
		return cres.wrap("fx config")

	if world_ref != null:
		var wres := world_ref.resolve(self)
		if wres.ok:
			_world = wres.value
	if _world == null:
		_world = self

	_budget_left = config.frame_budget
	if register_as_service:
		GSRegistry.register(SERVICE, self)
	return GSResult.success(null)


func _exit_tree() -> void:
	clear()
	if register_as_service:
		GSRegistry.unregister_instance(SERVICE, self)


# --- The frame --------------------------------------------------------------

## Ages everything and refills the budget. Called once a frame by the game.
##
## Explicit rather than [method Node._process] for the reason every tickable thing in this
## family is explicit: a game that pauses, a replay being scrubbed and a suite stepping one
## frame at a time all need to decide when this happens, and `_process` decides for them.
# native-twin: GSSimFxSweep.expired
func advance(delta: float) -> void:
	shake.scale = config.shake_scale
	shake.advance(delta)

	if flash_colour.a > 0.0:
		var fade := delta * 1000.0 / maxf(float(_flash_decay_ms), 1.0)
		flash_colour.a = maxf(0.0, flash_colour.a - fade)

	var now := Time.get_ticks_msec()
	if _sweep != null:
		if not _live.is_empty():
			var done: PackedInt32Array = _sweep.call(&"expired", _live, now)  # perf-lint: allow dynamic_call one call for the whole list
			for i in done:
				_retire(i)
	else:
		for i in range(_live.size() - 1, -1, -1):
			var entry := _live[i]
			if now >= int(entry["expires"]) or not is_instance_valid(entry["node"]):
				_retire(i)

	# A lowered cap applies from the next frame, not only at the next decal.
	_trim_decals()
	_this_frame.clear()
	_budget_left = config.frame_budget if config.frame_budget > 0 else 1 << 30


# --- Spawning ---------------------------------------------------------------

## Spawns an effect at a transform. Returns the node, or null when it was refused.
func spawn(id: StringName, at: Transform3D, scale_hint: float = 1.0) -> Node:
	var def := catalogue.find(id) if catalogue != null else null
	if def == null:
		spawned.emit(id, null, &"unknown")
		return null

	match def.kind:
		GSFxDef.Kind.SHAKE:
			shake.add(def.shake_trauma * scale_hint)
			spawned.emit(id, null, &"ok")
			return null
		GSFxDef.Kind.SCREEN:
			flash(id)
			return null
		_:
			pass

	var why := _may_spawn(def, at.origin)
	if why != &"ok":
		spawned.emit(id, null, why)
		return null

	var node := _instance(def, at)
	if node == null:
		spawned.emit(id, null, &"missing")
		return null

	_budget_left -= def.cost
	_concurrent[id] = int(_concurrent.get(id, 0)) + 1
	var entry := {
		"id": id,
		"node": node,
		"expires": Time.get_ticks_msec() + def.lifetime_ms,
		"decal": def.kind == GSFxDef.Kind.DECAL,
		"cost": def.cost,
		"priority": def.priority,
		"scene": def.scene_path if def.pooled else "",
	}
	_this_frame.append(entry)
	if def.kind == GSFxDef.Kind.DECAL:
		_decals.append(entry)
		_trim_decals()
	_live.append(entry)
	spawned.emit(id, node, &"ok")
	return node


## Spawns each of [param ids] once at [param at] (put it in view, under the loading cover) so the first real one costs no scene load or shader compile. Returns the nodes; they retire by their own lifetime.
func warm(ids: Array, at: Transform3D) -> Array[Node]:
	var out: Array[Node] = []
	for id: Variant in ids:
		var node := spawn(StringName(id), at)
		if node != null:
			out.append(node)
	return out


## Spawns at a 2D position, on the XZ plane.
##
## Two entry points rather than one widened signature, which is the choice GameSpice Props and
## GameSpice NPC made when they grew a second dimension: a caller holding a [Vector2] is a
## different caller, and widening the existing signature changes every call site in the
## family for the benefit of the new one.
func spawn_2d(id: StringName, at: Vector2, rotation: float = 0.0) -> Node:
	var t := Transform3D.IDENTITY
	t.origin = Vector3(at.x, 0.0, at.y)
	t.basis = Basis(Vector3.UP, rotation)
	return spawn(id, t)


## A decal on the entry face and one on the exit face of every wall in [param penetrations] (the entries of GameSpice Combat's `GSShot.penetrations`). Returns how many were placed; none when [member GSFxConfig.penetration_decals] is off.
func spawn_penetration_decals(penetrations: Array, id: StringName = &"bullet_hole") -> int:
	if config == null or not config.penetration_decals:
		return 0
	var placed := 0
	for p in penetrations:
		for side in [["entry", "entry_normal"], ["exit", "exit_normal"]]:
			var normal: Vector3 = p.get(side[1], Vector3.ZERO)
			if normal.length_squared() < 0.25 or not p.has(side[0]):
				continue
			normal = normal.normalized()
			var at := Transform3D(Basis.looking_at(-normal, _any_up(normal)), (p[side[0]] as Vector3) + normal * 0.05)
			if spawn_decal(id, at) != null:
				placed += 1
	return placed


## A bullet mark at each bounce point in [param ricochets] (GameSpice Combat's `GSShot.ricochets`). Returns how many were placed; none when [member GSFxConfig.penetration_decals] is off.
func spawn_ricochet_decals(ricochets: Array, id: StringName = &"bullet_hole") -> int:
	if config == null or not config.penetration_decals:
		return 0
	var placed := 0
	for r in ricochets:
		var normal: Vector3 = r.get("normal", Vector3.ZERO)
		if normal.length_squared() < 0.25 or not r.has("point"):
			continue
		normal = normal.normalized()
		var at := Transform3D(Basis.looking_at(-normal, _any_up(normal)), (r["point"] as Vector3) + normal * 0.05)
		if spawn_decal(id, at) != null:
			placed += 1
	return placed


## Spawns a decal, which is a spawn with a ring behind it. Along the transform's -Z a surface must lie within [member decal_reach]: the decal is snapped onto it, follows it when it is a prop or a platform, and is refused as [code]&"no_surface"[/code] for open air (a miss's endpoint) or a character (it walks away).
func spawn_decal(id: StringName, at: Transform3D) -> Node:
	if decal_surface_mask == 0:
		return spawn(id, at)
	var hit := surface_at(at)
	if hit.is_empty():
		spawned.emit(id, null, &"no_surface")
		return null
	var fitted := Transform3D(Basis.looking_at(-hit["normal"], _any_up(hit["normal"])), hit["position"])
	var node := spawn(id, fitted)
	var body := hit["collider"] as Node3D
	if node != null and (body is RigidBody3D or body is AnimatableBody3D):
		node.reparent(body, true)
	return node


## Spawns any effect (an impact spark, a hit flash) at [param at] on the surface along its -Z, as [method spawn_decal] does for a decal but without refitting its orientation. Refused as [code]&"no_surface"[/code] for open air or a character; a RigidBody3D or AnimatableBody3D hit adopts the effect so it moves and dies with the body.
func spawn_on_surface(id: StringName, at: Transform3D) -> Node:
	if decal_surface_mask == 0:
		return spawn(id, at)
	var hit := surface_at(at)
	if hit.is_empty():
		spawned.emit(id, null, &"no_surface")
		return null
	var node := spawn(id, at)
	var body := hit["collider"] as Node3D
	if node != null and (body is RigidBody3D or body is AnimatableBody3D):
		node.reparent(body, true)
	return node


## The first surface a decal or impact effect may sit on along [param at]'s -Z within [member decal_reach] either side, as an intersect_ray result (position, normal, collider), or empty. Characters and ragdoll bones never qualify.
func surface_at(at: Transform3D) -> Dictionary:
	var world := get_viewport().world_3d if get_viewport() != null else null
	if world == null or not at.origin.is_finite():
		return {}
	var forward := -at.basis.z.normalized()
	var query := PhysicsRayQueryParameters3D.create(
		at.origin - forward * decal_reach, at.origin + forward * decal_reach, decal_surface_mask)
	query.collide_with_areas = false
	var found := world.direct_space_state.intersect_ray(query)
	if found.is_empty():
		return {}
	var body: Object = found["collider"]
	if body is CharacterBody3D or body is PhysicalBone3D:
		return {}
	return found


static func _any_up(normal: Vector3) -> Vector3:
	return Vector3.RIGHT if absf(normal.dot(Vector3.UP)) > 0.99 else Vector3.UP


## Adds this effect's shake, scaled by how far away it was.
func shake_at(id: StringName, position: Vector3, falloff: float = 30.0) -> void:
	var def := catalogue.find(id) if catalogue != null else null
	if def == null or def.shake_trauma <= 0.0:
		return
	shake.add_at(def.shake_trauma, viewer_position.distance_to(position), falloff)


func _may_spawn(def: GSFxDef, where: Vector3) -> StringName:
	if config.quality < def.min_quality:
		return &"quality"

	if def.max_distance > 0.0:
		var limit := def.max_distance * config.distance_scale
		var to := where - viewer_position
		if to.length() > limit:
			return &"distance"
		if config.cull_behind and to.length() > 1.0 and viewer_forward.dot(to.normalized()) < -0.2:
			return &"behind"

	if def.max_concurrent > 0 and int(_concurrent.get(def.id, 0)) >= def.max_concurrent:
		return &"concurrent"

	# The budget before the instance cap, so a request the budget refuses has not already
	# retired a live effect to make room for itself.
	if config.frame_budget > 0 and def.cost > _budget_left and not _make_room(def):
		return &"budget"

	if config.max_instances > 0 and _live.size() >= config.max_instances:
		# Recycling the oldest rather than refusing. An effect's whole value is
		# being seen at the moment it happens, so the newest is always worth more than the
		# oldest -- the opposite of the audio pool, where stealing by age is what makes a
		# gunshot lose to a footstep.
		if not _retire_oldest():
			return &"instances"

	return &"ok"


## Places [param node] at [param at] BEFORE it enters the tree.
##
## [b]Before, because a particle emitter fires on entering.[/b] This used to add the
## scene and then set its transform, so an emitter in world coordinates -- the default
## for [CPUParticles3D] and [GPUParticles3D] -- spent its first burst at the world's
## origin and only the later particles came from where the effect was asked for. The
## node itself ended up in the right place, which is all a check of `global_position`
## could see; game-airdrift's gate effects found it only by being rendered (96b2be2).
## A 2D node takes the transform's X and Z as its position and its yaw as its rotation,
## which is how [method spawn_2d] encodes them.
func _place(node: Node, at: Transform3D) -> void:
	if node is Node3D:
		var parent := _world as Node3D
		(node as Node3D).transform = (
			parent.global_transform.affine_inverse() * at
			if parent != null and parent.is_inside_tree() else at
		)
	elif node is Node2D:
		var flat := Transform2D(at.basis.get_euler().y, Vector2(at.origin.x, at.origin.z))
		var parent_2d := _world as Node2D
		(node as Node2D).transform = (
			parent_2d.get_global_transform().affine_inverse() * flat
			if parent_2d != null and parent_2d.is_inside_tree() else flat
		)


func _instance(def: GSFxDef, at: Transform3D = Transform3D.IDENTITY) -> Node:
	var packed := _load_packed(def)
	if packed == null:
		return null
	if _pools_decals(def):
		return _decal_instance(def, packed, at)
	var node := _take_pooled(def) if def.pooled and def.kind != GSFxDef.Kind.DECAL else null
	var reused := node != null
	if not reused:
		node = packed.instantiate()
	_place(node, at)
	_world.add_child(node)
	if reused:
		_rewind(node)
	return node


## The definition's scene, loaded once; null when it is not (yet) there.
func _load_packed(def: GSFxDef) -> PackedScene:
	if def.scene_path.is_empty():
		return null
	var packed: PackedScene = _scene_cache.get(def.scene_path)
	if packed == null:
		if not ResourceLoader.exists(def.scene_path):
			# Not an error. A client whose content pack is still arriving asks for scenes
			# it does not have, and skipping one is safe by this addon's central property.
			GSLog.debug(CHANNEL, "no such scene", {"path": def.scene_path})
			return null
		packed = load(def.scene_path) as PackedScene
		if packed == null:
			return null
		_scene_cache[def.scene_path] = packed
	return packed


func _pools_decals(def: GSFxDef) -> bool:
	return def.pooled and def.kind == GSFxDef.Kind.DECAL and config.decal_pool \
		and config.pool_per_scene > 0


## A decal for [param def]: with the ring full, its oldest decal of the same scene still
## under the world moves here in place (no tree exit or enter); else an idle one from the
## decal pool; else a new instance. A reused one is reset to the scene's own state first,
## so it equals a fresh one whatever the last caller did to it.
func _decal_instance(def: GSFxDef, packed: PackedScene, at: Transform3D) -> Node:
	var scene := def.scene_path
	if _poolable.get(scene, true) and _decals.size() >= config.max_decals:
		for entry: Dictionary in _decals:
			if entry["scene"] != scene:
				continue
			var held: Variant = entry["node"]
			if not is_instance_valid(held):
				continue
			var moved := held as Node
			if moved.get_parent() != _world or moved.is_queued_for_deletion():
				continue
			var at_live := _live.find(entry)
			if at_live < 0:
				continue
			_forget(at_live)
			_decal_pool.reset(moved, scene, packed)
			_place(moved, at)
			decals_reused += 1
			return moved
	var node := _decal_pool.take(scene)
	if node != null:
		_decal_pool.reset(node, scene, packed)
		decals_reused += 1
	else:
		node = packed.instantiate()
	_place(node, at)
	_world.add_child(node)
	return node


## Instances [param count] decals of [param id] ahead into the idle decal pool, under a
## loading cover, so the first hits of a round cost no instantiate (-1 =
## [member GSFxConfig.decal_prefill]). Only a [member GSFxDef.pooled] DECAL with
## [member GSFxConfig.decal_pool] on; tops up to the count, never past
## [member GSFxConfig.decal_pool_max_idle]. Returns how many were made.
func prefill(id: StringName, count: int = -1) -> int:
	var def := catalogue.find(id) if catalogue != null else null
	if def == null or not _pools_decals(def):
		return 0
	var packed := _load_packed(def)
	if packed == null:
		return 0
	if not _poolable.has(def.scene_path):
		var probe := packed.instantiate()
		_poolable[def.scene_path] = not _has_script(probe)
		probe.free()
	if not _poolable[def.scene_path]:
		return 0
	var want := config.decal_prefill if count < 0 else count
	want = mini(want, config.max_decals) - _decal_pool.idle_count(def.scene_path)
	if want <= 0:
		return 0
	_decal_pool.max_idle = config.decal_pool_max_idle
	return _decal_pool.fill(def.scene_path, packed, want)


## Idle pooled decals, of [param scene] or (empty) of every scene.
func decal_pool_idle(scene: String = "") -> int:
	return _decal_pool.idle_count(scene)


func _take_pooled(def: GSFxDef) -> Node:
	for i in range(_pool_nodes.size() - 1, -1, -1):
		if _pool_scenes[i] != def.scene_path:
			continue
		# Variant: a caller may have freed a kept node, and a freed one in a typed Node
		# variable is an error.
		var held: Variant = _pool_nodes[i]
		_pool_nodes.remove_at(i)
		_pool_scenes.remove_at(i)
		if is_instance_valid(held):
			return held as Node
	return null


## Keeps [param node] for the next spawn of [param scene] when the pool has room and the
## manager still owns it outright. False: the caller frees it.
func _keep(node: Node, scene: String) -> bool:
	var cap := config.pool_per_scene
	if cap <= 0 or scene.is_empty() or node.is_queued_for_deletion() or node.get_parent() != _world:
		return false
	if not _poolable.has(scene):
		_poolable[scene] = not _has_script(node)
	if not _poolable[scene] or _pool_scenes.count(scene) >= cap:
		return false
	_world.remove_child(node)
	_pool_nodes.append(node)
	_pool_scenes.append(scene)
	return true


static func _has_script(node: Node) -> bool:
	if node.get_script() != null:
		return true
	for i in node.get_child_count():
		if _has_script(node.get_child(i)):
			return true
	return false


## Starts a reused instance over: particles from their first burst, autoplay animations and
## sounds from the top, as a fresh instance does on entering the tree.
static func _rewind(node: Node) -> void:
	if node is GPUParticles3D:
		(node as GPUParticles3D).restart()
	elif node is CPUParticles3D:
		(node as CPUParticles3D).restart()
	elif node is GPUParticles2D:
		(node as GPUParticles2D).restart()
	elif node is CPUParticles2D:
		(node as CPUParticles2D).restart()
	elif node is AnimationPlayer:
		var player := node as AnimationPlayer
		if not player.autoplay.is_empty():
			player.stop()
			player.play(player.autoplay)
	elif node is AudioStreamPlayer3D:
		var sound3 := node as AudioStreamPlayer3D
		if sound3.autoplay:
			sound3.play()
	elif node is AudioStreamPlayer2D:
		var sound2 := node as AudioStreamPlayer2D
		if sound2.autoplay:
			sound2.play()
	for i in node.get_child_count():
		_rewind(node.get_child(i))


## Frees every kept instance. [method clear] calls it, so a map change starts empty.
func clear_pool() -> void:
	for i in _pool_nodes.size():
		var held: Variant = _pool_nodes[i]
		if is_instance_valid(held):
			(held as Node).queue_free()
	_pool_nodes.clear()
	_pool_scenes.clear()
	_decal_pool.clear()


func pooled_count() -> int:
	return _pool_nodes.size() + _decal_pool.idle_count()


## Frees this frame's budget for [param def] by retiring effects of lower priority that
## started this frame, lowest priority first and the newest of a tie first. All or nothing:
## when even all of them would not make room, nothing is retired.
##
## [b]Only this frame's.[/b] The budget is what may START in a frame; an effect from an earlier
## frame has been seen and costs nothing more, so displacing it would refund nothing real.
## [member GSFxDef.priority] used to be documented as "higher survives when the budget is
## spent" and read by nothing: the budget went first come, first served.
func _make_room(def: GSFxDef) -> bool:
	var lower: Array[Dictionary] = []
	var freed := 0
	for entry: Dictionary in _this_frame:
		if int(entry["priority"]) < def.priority:
			lower.append(entry)
			freed += int(entry["cost"])
	if _budget_left + freed < def.cost:
		return false
	lower.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["priority"]) < int(b["priority"]) \
			or (int(a["priority"]) == int(b["priority"]) and _this_frame.find(a) > _this_frame.find(b)))
	for entry: Dictionary in lower:
		if def.cost <= _budget_left:
			break
		var at := _live.find(entry)
		if at >= 0:
			_retire(at)
		_budget_left += int(entry["cost"])
	return def.cost <= _budget_left


func _retire(index: int) -> void:
	var entry := _live[index]
	_forget(index)
	var node: Variant = entry["node"]
	if not is_instance_valid(node):
		return
	var scene := String(entry["scene"])
	# A decal is pooled only by the decal pool, which resets it; off, it is freed as before.
	var kept := (config.decal_pool and _keep_decal(node as Node, scene)) if bool(entry["decal"]) \
		else _keep(node as Node, scene)
	if not kept:
		(node as Node).queue_free()


## Drops the bookkeeping of live entry [param index] (live, this frame, ring, concurrency),
## and leaves its node.
func _forget(index: int) -> void:
	var entry := _live[index]
	_live.remove_at(index)
	_this_frame.erase(entry)
	var id: StringName = entry["id"]
	_concurrent[id] = maxi(0, int(_concurrent.get(id, 1)) - 1)
	_decals.erase(entry)


## Parks a retired decal in the decal pool when the manager still owns it outright and the
## pool has room. False: the caller frees it.
func _keep_decal(node: Node, scene: String) -> bool:
	if scene.is_empty() or config.pool_per_scene <= 0 or node.is_queued_for_deletion() \
			or node.get_parent() != _world:
		return false
	if not _poolable.has(scene):
		_poolable[scene] = not _has_script(node)
	if not _poolable[scene]:
		return false
	_decal_pool.max_idle = config.decal_pool_max_idle
	if not _decal_pool.keep(node, scene):
		return false
	_world.remove_child(node)
	return true


## The oldest effect that is not a decal, else the oldest decal. Decals used to be skipped
## outright, so with [member GSFxConfig.max_instances] of long-lived decals alive (both
## default to 256) every spawn was refused, a decal's own ring included.
func _retire_oldest() -> bool:
	for i in range(_live.size()):
		if not bool(_live[i]["decal"]):
			_retire(i)
			return true
	if _live.is_empty():
		return false
	_retire(0)
	return true


func _trim_decals() -> void:
	while _decals.size() > config.max_decals and _decals.size() > 0:
		var oldest: Dictionary = _decals[0]
		var idx := _live.find(oldest)
		if idx >= 0:
			_retire(idx)
		else:
			_decals.remove_at(0)


# --- Screen flashes ---------------------------------------------------------

## Asks for a full-screen flash, subject to the player's settings and a rate limit.
##
## [b]Both limits are enforced here rather than left to the caller.[/b] A caller that
## honours them is one caller; the next feature added by the next person is the one that
## does not, and the person it harms has no way to know which effect did it.
func flash(id: StringName) -> bool:
	var def := catalogue.find(id) if catalogue != null else null
	if def == null:
		return false

	if not config.allow_flashes:
		flashed.emit(id, def.flash_colour, 0.0, false)
		return false

	var now := Time.get_ticks_msec()
	# The published photosensitivity guidance is no more than three general flashes in any
	# one second. The window is a second and the cap is a setting, defaulting to three.
	for i in range(_flash_times.size() - 1, -1, -1):
		if now - _flash_times[i] > 1000:
			_flash_times.remove_at(i)
	if config.flashes_per_second > 0 and _flash_times.size() >= config.flashes_per_second:
		flashed.emit(id, def.flash_colour, 0.0, false)
		return false

	_flash_times.append(now)
	var peak := minf(def.flash_peak, config.flash_cap)
	flash_colour = def.flash_colour
	flash_colour.a = peak
	_flash_decay_ms = def.flash_decay_ms
	flashed.emit(id, def.flash_colour, peak, true)
	return true


# --- Housekeeping -----------------------------------------------------------

## Frees everything. Called on a map change, and by [method Node._exit_tree].
func clear() -> void:
	for i in range(_live.size() - 1, -1, -1):
		_retire(i)
	_live.clear()
	_decals.clear()
	_concurrent.clear()
	clear_pool()
	shake.reset()
	flash_colour.a = 0.0


func live_count() -> int:
	return _live.size()


func decal_count() -> int:
	return _decals.size()


func budget_left() -> int:
	return _budget_left


func describe() -> Dictionary:
	return {
		"quality": config.quality,
		"live": _live.size(),
		"decals": _decals.size(),
		"budget": _budget_left,
		"shake": shake.trauma(),
		"flashes_allowed": config.allow_flashes,
	}


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()
	out.append("gs-fx  quality %d" % config.quality)
	out.append("  %d live, %d decals (max %d)" % [_live.size(), _decals.size(), config.max_decals])
	out.append("  budget  %d of %d left this frame" % [_budget_left, config.frame_budget])
	out.append_array(shake.describe_lines())
	if not config.allow_flashes:
		out.append("  flashes off, by request")
	return out
