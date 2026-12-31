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
var shake: GSFxShake = null:
	set(value):
		shake = value
		if _desk != null:
			_desk.set(&"shake", value._n if value != null else null)

## The current screen flash colour and strength. A game draws it; this does not.
##
## Same rule as the shake and as GameSpice Spectate's camera: one implementation serves a 3D
## game, a 2D one and a headless suite because it produces a number rather than a
## [ColorRect].
var flash_colour: Color:
	get:
		return _desk.get(&"flash_colour") if _desk != null else Color(0, 0, 0, 0)
	set(value):
		if _desk != null:
			_desk.set(&"flash_colour", value)

## Decals reused instead of instanced: moved in place from a full ring, or taken from the
## idle pool. Read by benches and the selftest.
var decals_reused: int:
	get:
		return _desk.get(&"decals_reused") if _desk != null else 0

var _world: Node = null
## The live list, budget, decal ring, pools, shake and flash limits.
var _desk: RefCounted = GSNativeHooks.make(&"GSSimFxDesk", "no effect is spawned")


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

	if _desk != null:
		_desk.call(&"setup", self, _world)  # perf-lint: allow dynamic_call the spawn desk is native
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
# native-twin: GSSimFxDesk.advance
func advance(delta: float) -> void:
	if _desk != null:
		_desk.call(&"advance", delta)  # perf-lint: allow dynamic_call the spawn desk is native


# --- Spawning ---------------------------------------------------------------

## Spawns an effect at a transform. Returns the node, or null when it was refused.
# native-twin: GSSimFxDesk.spawn
func spawn(id: StringName, at: Transform3D, scale_hint: float = 1.0) -> Node:
	return _desk.call(&"spawn", id, at, scale_hint) if _desk != null else null  # perf-lint: allow dynamic_call the spawn desk is native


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
# native-twin: GSSimFxDesk.spawn_2d
func spawn_2d(id: StringName, at: Vector2, rotation: float = 0.0) -> Node:
	return _desk.call(&"spawn_2d", id, at, rotation) if _desk != null else null  # perf-lint: allow dynamic_call the spawn desk is native


## A decal on the entry face and one on the exit face of every wall in [param penetrations] (the entries of GameSpice Combat's `GSShot.penetrations`). Returns how many were placed; none when [member GSFxConfig.penetration_decals] is off.
# native-twin: GSSimFxDesk.penetrations
func spawn_penetration_decals(penetrations: Array, id: StringName = &"bullet_hole") -> int:
	return _desk.call(&"penetrations", penetrations, id) if _desk != null else 0  # perf-lint: allow dynamic_call the spawn desk is native


## A bullet mark at each bounce point in [param ricochets] (GameSpice Combat's `GSShot.ricochets`). Returns how many were placed; none when [member GSFxConfig.penetration_decals] is off.
# native-twin: GSSimFxDesk.ricochets
func spawn_ricochet_decals(ricochets: Array, id: StringName = &"bullet_hole") -> int:
	return _desk.call(&"ricochets", ricochets, id) if _desk != null else 0  # perf-lint: allow dynamic_call the spawn desk is native


## Spawns a decal, which is a spawn with a ring behind it. Along the transform's -Z a surface must lie within [member decal_reach]: the decal is snapped onto it, follows it when it is a prop or a platform, and is refused as [code]&"no_surface"[/code] for open air (a miss's endpoint) or a character (it walks away).
# native-twin: GSSimFxDesk.spawn_on
func spawn_decal(id: StringName, at: Transform3D) -> Node:
	return _desk.call(&"spawn_on", id, at, true) if _desk != null else null  # perf-lint: allow dynamic_call the spawn desk is native


## Spawns any effect (an impact spark, a hit flash) at [param at] on the surface along its -Z, as [method spawn_decal] does for a decal but without refitting its orientation. Refused as [code]&"no_surface"[/code] for open air or a character; a RigidBody3D or AnimatableBody3D hit adopts the effect so it moves and dies with the body.
# native-twin: GSSimFxDesk.spawn_on
func spawn_on_surface(id: StringName, at: Transform3D) -> Node:
	return _desk.call(&"spawn_on", id, at, false) if _desk != null else null  # perf-lint: allow dynamic_call the spawn desk is native


## The first surface a decal or impact effect may sit on along [param at]'s -Z within [member decal_reach] either side, as an intersect_ray result (position, normal, collider), or empty. Characters and ragdoll bones never qualify.
# native-twin: GSSimFxDesk.surface_at
func surface_at(at: Transform3D) -> Dictionary:
	return _desk.call(&"surface_at", at) if _desk != null else {}  # perf-lint: allow dynamic_call the spawn desk is native


## Adds this effect's shake, scaled by how far away it was.
# native-twin: GSSimFxDesk.shake_at
func shake_at(id: StringName, position: Vector3, falloff: float = 30.0) -> void:
	if _desk != null:
		_desk.call(&"shake_at", id, position, falloff)  # perf-lint: allow dynamic_call the spawn desk is native


## Instances [param count] decals of [param id] ahead into the idle decal pool, under a
## loading cover, so the first hits of a round cost no instantiate (-1 =
## [member GSFxConfig.decal_prefill]). Only a [member GSFxDef.pooled] DECAL with
## [member GSFxConfig.decal_pool] on; tops up to the count, never past
## [member GSFxConfig.decal_pool_max_idle]. Returns how many were made.
# native-twin: GSSimFxDesk.prefill
func prefill(id: StringName, count: int = -1) -> int:
	return _desk.call(&"prefill", id, count) if _desk != null else 0  # perf-lint: allow dynamic_call the spawn desk is native


## Idle pooled decals, of [param scene] or (empty) of every scene.
# native-twin: GSSimFxDesk.decal_pool_idle
func decal_pool_idle(scene: String = "") -> int:
	return _desk.call(&"decal_pool_idle", scene) if _desk != null else 0  # perf-lint: allow dynamic_call the spawn desk is native


## Frees every kept instance. [method clear] calls it, so a map change starts empty.
# native-twin: GSSimFxDesk.clear_pool
func clear_pool() -> void:
	if _desk != null:
		_desk.call(&"clear_pool")  # perf-lint: allow dynamic_call the spawn desk is native


# native-twin: GSSimFxDesk.pooled_count
func pooled_count() -> int:
	return _desk.call(&"pooled_count") if _desk != null else 0  # perf-lint: allow dynamic_call the spawn desk is native


# --- Screen flashes ---------------------------------------------------------

## Asks for a full-screen flash, subject to the player's settings and a rate limit.
##
## [b]Both limits are enforced here rather than left to the caller.[/b] A caller that
## honours them is one caller; the next feature added by the next person is the one that
## does not, and the person it harms has no way to know which effect did it.
# native-twin: GSSimFxDesk.flash
func flash(id: StringName) -> bool:
	return _desk != null and _desk.call(&"flash", id)  # perf-lint: allow dynamic_call the spawn desk is native


# --- Housekeeping -----------------------------------------------------------

## Frees everything. Called on a map change, and by [method Node._exit_tree].
# native-twin: GSSimFxDesk.clear
func clear() -> void:
	if _desk != null:
		_desk.call(&"clear")  # perf-lint: allow dynamic_call the spawn desk is native


# native-twin: GSSimFxDesk.live_count
func live_count() -> int:
	return _desk.call(&"live_count") if _desk != null else 0  # perf-lint: allow dynamic_call the spawn desk is native


# native-twin: GSSimFxDesk.decal_count
func decal_count() -> int:
	return _desk.call(&"decal_count") if _desk != null else 0  # perf-lint: allow dynamic_call the spawn desk is native


# native-twin: GSSimFxDesk.budget_left
func budget_left() -> int:
	return _desk.call(&"budget_left") if _desk != null else 0  # perf-lint: allow dynamic_call the spawn desk is native


func describe() -> Dictionary:
	return {
		"quality": config.quality,
		"live": live_count(),
		"decals": decal_count(),
		"budget": budget_left(),
		"shake": shake.trauma(),
		"flashes_allowed": config.allow_flashes,
	}


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()
	out.append("gs-fx  quality %d" % config.quality)
	out.append("  %d live, %d decals (max %d)" % [live_count(), decal_count(), config.max_decals])
	out.append("  budget  %d of %d left this frame" % [budget_left(), config.frame_budget])
	out.append_array(shake.describe_lines())
	if not config.allow_flashes:
		out.append("  flashes off, by request")
	return out
