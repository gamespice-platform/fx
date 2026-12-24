class_name GSFxSparks
extends RefCounted
## Hot sparks: short bright streaks that fly, fall and die. A one-shot burst or a steady spitting emitter.

static var _mesh: BoxMesh = null


## A burst at [param at] in [param parent]'s space; frees itself.
static func burst(parent: Node, at: Vector3, colour: Color = Color(1.0, 0.72, 0.28), amount: int = 40) -> CPUParticles3D:
	var p := _make(amount, colour)
	p.one_shot = true
	p.explosiveness = 0.95
	p.position = at
	parent.add_child(p)
	p.finished.connect(p.queue_free)
	return p


## A steady spitting source (a box about to go off); move it, set `emitting`, and free it when done.
static func emitter(amount: int = 24, colour: Color = Color(1.0, 0.72, 0.28)) -> CPUParticles3D:
	var p := _make(amount, colour)
	p.explosiveness = 0.5
	p.randomness = 1.0
	return p


static func _make(amount: int, colour: Color) -> CPUParticles3D:
	if _mesh == null:
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.vertex_color_use_as_albedo = true
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_mesh = BoxMesh.new()
		_mesh.size = Vector3(0.012, 0.11, 0.012)
		_mesh.material = material
	var p := CPUParticles3D.new()
	p.amount = maxi(amount, 2)
	p.lifetime = 0.55
	p.lifetime_randomness = 0.6
	p.mesh = _mesh
	p.direction = Vector3.UP
	p.spread = 80.0
	p.initial_velocity_min = 2.0
	p.initial_velocity_max = 6.0
	p.gravity = Vector3(0.0, -12.0, 0.0)
	p.set_particle_flag(CPUParticles3D.PARTICLE_FLAG_ALIGN_Y_TO_VELOCITY, true)
	p.color = colour
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1.6, 1.5, 1.2, 1.0))
	ramp.set_color(1, Color(1.0, 0.35, 0.05, 0.0))
	p.color_ramp = ramp
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p
