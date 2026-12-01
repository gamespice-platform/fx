extends "res://examples/selftest/placement_tests.gd"
## The decal pool section: a reused decal equals a fresh one, and the idle cap holds.


func _test_decal_pool() -> void:
	_section("A pooled decal is reused in place or from the idle pool, and equals a fresh one")

	var cfg := GSFxConfig.new()
	cfg.frame_budget = 0
	cfg.max_decals = 2
	var m := _manager(cfg)
	m.decal_surface_mask = 0
	var d := _def(&"hole")
	d.kind = GSFxDef.Kind.DECAL
	d.scene_path = "res://fixtures/hole.tscn"
	d.lifetime_ms = 600000
	d.pooled = true
	m.catalogue.add(d)

	var fresh := (load("res://fixtures/hole.tscn") as PackedScene).instantiate()
	var fresh_size := (fresh.get_node(^"Decal") as Decal).size
	var fresh_basis := (fresh.get_node(^"Decal") as Node3D).transform.basis

	var first := m.spawn_decal(&"hole", Transform3D.IDENTITY)
	m.spawn_decal(&"hole", Transform3D.IDENTITY)
	# What Fatal Contact does to a direct hit's hole, and never to a penetration hole.
	var stale := first.get_node(^"Decal") as Decal
	stale.size = Vector3(5, 5, 5)
	stale.modulate = Color.RED
	(stale as Node3D).rotation = Vector3(0, 1, 0)
	var moved := Transform3D(Basis.IDENTITY, Vector3(4, 0, 0))
	var third := m.spawn_decal(&"hole", moved)
	_check(third == first and m.decals_reused == 1, "with the ring full the oldest hole is moved, not freed and instanced")
	_check(third.is_inside_tree() and m.decal_count() == 2 and m.live_count() == 2, "still in the world, and the ring still holds exactly its capacity")
	_check((third as Node3D).global_position.is_equal_approx(moved.origin), "at the new place")
	var reset := third.get_node(^"Decal") as Decal
	_check(reset.size.is_equal_approx(fresh_size) and reset.modulate == Color.WHITE, "with the scene's own size and colour, not the last caller's")
	_check(reset.transform.basis.is_equal_approx(fresh_basis), "and the scene's own child transform: equal to a fresh one")

	m.clear()
	_check(m.decal_pool_idle() == 0 and m.live_count() == 0, "clear (a map change) frees the idle decals too")

	_check(m.prefill(&"hole", 5) == 2 and m.decal_pool_idle() == 2, "prefill tops up to the ring's capacity, no further")
	m.clear()
	m.config.max_decals = 64
	m.config.decal_pool_max_idle = 3
	_check(m.prefill(&"hole", 10) == 3 and m.decal_pool_idle("res://fixtures/hole.tscn") == 3, "and never past decal_pool_max_idle")
	var from_idle := m.spawn_decal(&"hole", moved)
	_check(m.decal_pool_idle() == 2 and m.decals_reused == 2 and from_idle.is_inside_tree(), "a spawn takes an idle one before instancing")

	var spawned_nodes: Array[Node] = []
	for _i in range(6):
		spawned_nodes.append(m.spawn_decal(&"hole", Transform3D.IDENTITY))
	m.config.max_decals = 0
	m.advance(0.016)
	_check(m.decal_count() == 0 and m.decal_pool_idle() == 3, "retired decals are parked up to the idle cap")
	var freed := 0
	for node: Node in spawned_nodes:
		if node.is_queued_for_deletion():
			freed += 1
	_check(freed == 4, "and the rest freed: the cap is respected")

	m.clear()
	m.config.max_decals = 64
	m.config.decal_pool_max_idle = 0
	_check(m.prefill(&"hole", 40) == 40 and m.decal_pool_idle() == 40, "decal_pool_max_idle 0 is unlimited")
	_check(m.prefill(&"hole", 40) == 0, "and prefill tops up, never doubles")

	m.clear()
	m.config.decal_pool = false
	m.config.max_decals = 1
	var old_a := m.spawn_decal(&"hole", Transform3D.IDENTITY)
	var old_b := m.spawn_decal(&"hole", Transform3D.IDENTITY)
	_check(old_b != old_a and old_a.is_queued_for_deletion() and m.decal_pool_idle() == 0, "decal_pool off is the old path: freed and instanced afresh")
	_check(m.prefill(&"hole") == 0, "and prefill does nothing")

	m.clear()
	fresh.free()
	m.queue_free()
