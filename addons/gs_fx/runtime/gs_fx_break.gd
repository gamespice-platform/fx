class_name GSFxBreak
extends Node

## Splinters, shards, sparks or chunks, and a crack, where a prop breaks, keyed by its material. A game adds one node and calls [method burst] from its break signal; nothing here touches the simulation.
## CPUParticles3D everywhere: bursts are a few dozen one-shot particles, and GPU particles would cost a browser a shader compile.
## Burst roots and their emitters are pooled ([member GSFxBreakConfig.pool]): re-armed by restarting, parked hidden when done.

const MATERIALS: PackedStringArray = ["glass", "wood", "metal", "stone", "plastic"]

var config := GSFxBreakConfig.new()
## Why the last [method burst] returned null, empty after one that spawned.
var last_refusal: String:
	get:
		return _n.last_refusal
## Bursts drawn since this node entered the tree.
var spawned: int:
	get:
		return _n.spawned
## Burst roots built since this node entered the tree; with [member GSFxBreakConfig.pool] on it stops
## at the busiest moment (at most [member GSFxBreakConfig.max_live]).
var built: int:
	get:
		return _n.built

## The bursts, their pool, meshes and sounds, all in GameSpice Sim.
var _n := GSSimFxBreak.new()


func _ready() -> void:
	apply_config(config)


func apply_config(cfg: GSFxBreakConfig) -> void:
	config = cfg
	_n.seed(cfg.seed_value)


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
	return GSSimFxBreak.canonical(name)


func live_count() -> int:
	return _n.live_count()


## A burst of [param material] at [param at], thrown along [param normal] (the broken face's outward
## direction), [param size] about the prop's width in metres. Returns its root, or null with
## [member last_refusal] set. The root ends itself after its lifetime: parked hidden for the next burst
## when [member GSFxBreakConfig.pool] is on, freed when it is off. Do not hold it past its lifetime.
func burst(material: String, at: Vector3, normal: Vector3 = Vector3.UP, size: float = 1.0) -> Node3D:
	return _n.burst(self, config, material, at, normal, size)


## What a first [method burst] of each of [param kinds] would compile and load, made now so a game warms it under its loading cover
## (GSGameScenePrewarm.start, GSLoadGate.warm_up): each kind's particle mesh with its material and the dust quad, returned for drawing;
## the crack sounds are loaded and kept when [member GSFxBreakConfig.sounds] is on. The first wood burst otherwise held a frame
## 76 ms in buses-from-hell.
func warm_items(kinds: PackedStringArray = MATERIALS) -> Array[Resource]:
	return _n.warm_items(kinds, config.sounds)


## Bursts parked for reuse.
func idle_count() -> int:
	return _n.idle_count()


## Ends every live burst now (a map change, a test): parked for reuse, or freed with pooling off.
func park_all() -> void:
	_n.park_all(config)


## Frees the parked bursts; the next ones are built again.
func clear_pool() -> void:
	_n.clear_pool()


func describe() -> Dictionary:
	return {"enabled": config.enabled, "scale": config.effective_scale(), "live": live_count(), "spawned": spawned,
		"pool": config.pool, "idle": idle_count(), "built": built}
