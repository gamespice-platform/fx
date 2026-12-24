extends Node3D

## Every fire, pool, lightning and spark effect on one floor, with the stun or tunnel screen on request. Needs a display.
## tools/screenshot.sh <png> effects [--stun|--tunnel]

var _shot := ""
var _frames := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--shot" and i + 1 < args.size():
			_shot = args[i + 1]
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.2, 0.23, 0.3)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.5, 0.5, 0.55)
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(40, 40)
	floor_mesh.mesh = plane
	add_child(floor_mesh)
	var camera := Camera3D.new()
	camera.position = Vector3(0, 3.6, 9)
	add_child(camera)
	camera.look_at(Vector3(0, 0.8, 0))

	_put(GSFxFire.area(1.8), Vector3(-5.5, 0, 0))
	_put(GSFxFire.line(Vector3(-6, 0, -5), Vector3(6, 0, -5)), Vector3(-6, 0, -5))
	_put(GSFxFire.engulf(), Vector3(-2.2, 0, 1))
	_put(_body(), Vector3(-2.2, 0.9, 1))
	_put(GSFxSurface.lava(1.8), Vector3(1, 0, 1))
	_put(GSFxSurface.acid(1.6), Vector3(5, 0, 1))
	_put(GSFxArcs.ball(0.9), Vector3(3, 2.0, -1.5))
	_put(_body(), Vector3(0.2, 0.9, -1.5))
	_put(GSFxArcs.shock(), Vector3(0.2, 0, -1.5))
	_put(GSFxFire.trail(0.5), Vector3(-1, 3.2, -2))
	var sparks := GSFxSparks.emitter()
	_put(sparks, Vector3(5.5, 1.0, -2))

	if args.has("--stun"):
		var stun := GSFxScreenStun.new()
		add_child(stun)
		stun.stun(1.0, 20.0)
	if args.has("--tunnel"):
		var tunnel := GSFxScreenTunnel.new()
		add_child(tunnel)
		tunnel.set_rush(1.0, 0.2)


func _put(node: Node3D, at: Vector3) -> void:
	node.position = at
	add_child(node)


func _body() -> MeshInstance3D:
	var body := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.35
	capsule.height = 1.8
	body.mesh = capsule
	return body


func _process(_delta: float) -> void:
	_frames += 1
	if _frames != 150 or _shot.is_empty():
		return
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(_shot)
	get_tree().quit()
