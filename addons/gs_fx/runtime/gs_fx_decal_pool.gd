class_name GSFxDecalPool
extends RefCounted

## Idle decal instances per scene, for [GSFxManager]'s decal ring (a [member GSFxDef.pooled]
## DECAL with [member GSFxConfig.decal_pool] on).
##
## A bullet hole is the effect a firefight makes most of: one per impact, kept for minutes.
## Instancing and freeing one per shot is a scene instantiate, a tree enter and a queue_free
## every shot. The manager recycles the oldest hole of the same scene in place once its ring
## is full (no tree exit or enter at all) and parks expired ones here, out of the tree.
##
## [b]A reused decal must equal a fresh one.[/b] A caller may resize or tint the decal it was
## given (Fatal Contact sizes a hole per weapon; a penetration hole is never resized), so
## [method reset] puts every Decal and Node3D under the root back as the scene has them,
## read from one untouched prototype per scene.

## Most idle instances kept per scene. 0 = unlimited (the ring cap still bounds how many
## decals there can ever be).
var max_idle := 0
## Instances made by [method fill] since this pool was made.
var filled := 0

var _idle: Dictionary[String, Array] = {}
var _protos: Dictionary[String, Node] = {}


## An idle instance of [param scene], out of the tree, or null.
func take(scene: String) -> Node:
	if not _idle.has(scene):
		return null
	# Every list is made an Array[Node] by keep(), so the typed read is the same array.
	var list: Array[Node] = _idle[scene]
	while not list.is_empty():
		# Variant: a freed node in a typed Node variable is an error.
		var held: Variant = list.pop_back()
		if is_instance_valid(held):
			return held as Node
	return null


## Keeps [param node] (already out of the tree) for the next [method take] of [param scene].
## False when the pool for that scene is full: the caller frees it.
func keep(node: Node, scene: String) -> bool:
	if not _idle.has(scene):
		_make_list(scene)
	var list: Array[Node] = _idle[scene]
	if max_idle > 0 and list.size() >= max_idle:
		return false
	list.append(node)
	return true


func _make_list(scene: String) -> void:
	var fresh: Array[Node] = []
	_idle[scene] = fresh


## Instances [param count] of [param packed] into the idle list of [param scene], so the
## first holes of a round cost no instantiate. Stops at [member max_idle]. Returns how many
## were added.
func fill(scene: String, packed: PackedScene, count: int) -> int:
	var added := 0
	for _i in count:
		var node := packed.instantiate()
		if not keep(node, scene):
			node.free()
			break
		added += 1
	filled += added
	return added


## Puts [param node] back as a fresh instance of [param scene] would be: every Decal's size,
## colour, mix, fades and visibility, every Node3D's transform under the root and visibility.
## The root's own transform is the caller's (the manager places it).
func reset(node: Node, scene: String, packed: PackedScene) -> void:
	var proto: Node = _protos.get(scene)
	if proto == null:
		proto = packed.instantiate()
		_protos[scene] = proto
	if node is Node3D and proto is Node3D:
		(node as Node3D).visible = (proto as Node3D).visible
	_reset_children(node, proto)


static func _reset_children(node: Node, proto: Node) -> void:
	var n := mini(node.get_child_count(), proto.get_child_count())
	for i in n:
		var child := node.get_child(i)
		var model := proto.get_child(i)
		if child is Decal and model is Decal:
			var d := child as Decal
			var m := model as Decal
			d.size = m.size
			d.modulate = m.modulate
			d.albedo_mix = m.albedo_mix
			d.emission_energy = m.emission_energy
			d.upper_fade = m.upper_fade
			d.lower_fade = m.lower_fade
		if child is Node3D and model is Node3D:
			(child as Node3D).transform = (model as Node3D).transform
			(child as Node3D).visible = (model as Node3D).visible
		_reset_children(child, model)


## How many idle instances there are, of [param scene] or (empty) of every scene.
func idle_count(scene: String = "") -> int:
	if not scene.is_empty():
		return _idle[scene].size() if _idle.has(scene) else 0
	var total := 0
	for key: String in _idle:
		total += _idle[key].size()
	return total


## Frees every idle instance and prototype. [method GSFxManager.clear] calls it.
func clear() -> void:
	for key: String in _idle:
		var list: Array[Node] = _idle[key]
		for held: Variant in list:
			if is_instance_valid(held):
				(held as Node).free()
	_idle.clear()
	for key: String in _protos:
		var proto: Variant = _protos[key]
		if is_instance_valid(proto):
			(proto as Node).free()
	_protos.clear()
