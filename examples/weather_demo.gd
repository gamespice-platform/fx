extends Node3D

## Snow in one box and rain in another, with a floor and posts so the edges can be seen. Run it
## under a display; headless it draws nothing, which is the point of [method GSFxWeather.can_render].
##
## [codeblock]
## godot --path . res://examples/weather_demo.tscn
## xvfb-run -a godot --path . res://examples/weather_demo.tscn -- --shot /tmp/weather.png
## [/codeblock]
##
## [code]--roof outdoor|indoor rain|snow[/code] before [code]--shot[/code] instead draws one weather
## everywhere, with the camera beside or under a shelter that has collision.
##
## Keys: Q cycles the quality (off, low, high), W/S move the camera forward and back.

var _snow := GSFxWeather.new()
var _rain := GSFxWeather.new()
var _cam := Camera3D.new()
var _shot_path := ""
var _frames := 0
var _roof_view := ""
var _roof_kind := "rain"


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	var args := OS.get_cmdline_user_args()
	var shot := args.find("--shot")
	if shot >= 0 and shot + 1 < args.size():
		_shot_path = args[shot + 1]
	if args.size() >= 3 and args[0] == "--roof":
		_roof_view = args[1]
		_roof_kind = args[2]

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.16, 0.2, 0.3)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.7, 0.7, 0.75)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(80, 60)
	floor_mesh.mesh = plane
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.3, 0.33, 0.3)
	floor_mesh.material_override = fm
	add_child(floor_mesh)

	# A post at each volume corner, so the box the weather should stay in can be read.
	for box in [AABB(Vector3(-22, 0, -8), Vector3(16, 10, 16)), AABB(Vector3(6, 0, -8), Vector3(16, 10, 16))]:
		for cx in [box.position.x, box.end.x]:
			for cz in [box.position.z, box.end.z]:
				_post(Vector3(cx, 5, cz), Color(0.9, 0.5, 0.2))
	# A pillar outside both, to see against.
	_post(Vector3(0, 5, -4), Color(0.4, 0.8, 0.9))

	add_child(_snow)
	add_child(_rain)
	if _roof_view != "":
		_build_shelter()
		return
	var r1 := _snow.apply({"kind": "snow", "density": 1.5, "wind": [0.6, 0, 0], "volumes": [{"min": [-22, 0, -8], "max": [-6, 10, 8]}]})
	var r2 := _rain.apply({"kind": "rain", "colour": [0.75, 0.85, 1.0, 0.6], "volumes": [{"min": [6, 0, -8], "max": [22, 10, 8]}]})
	if not (r1.ok and r2.ok):
		push_error("weather demo: bad document")

	_cam.position = Vector3(0, 3, 7)
	_cam.fov = 85.0
	add_child(_cam)
	_cam.look_at(Vector3(0, 3.5, -8))
	_cam.make_current()
	print(_snow.describe())
	print(_rain.describe())


## A walled room open towards +z, or the same seen from outside, under rain or snow everywhere.
func _build_shelter() -> void:
	_block(Vector3(12, 0.3, 12), Vector3(0, 4, -2))
	_block(Vector3(12, 4, 0.3), Vector3(0, 2, -8))
	_block(Vector3(0.3, 4, 12), Vector3(-6, 2, -2))
	_block(Vector3(0.3, 4, 12), Vector3(6, 2, -2))
	_block(Vector3(80, 1, 60), Vector3(0, -0.5, 0))
	var weather := _rain if _roof_kind == "rain" else _snow
	weather.roof_rays_per_tick = 0
	if not weather.apply({"kind": _roof_kind, "density": 1.5, "colour": [0.78, 0.84, 0.95, 0.7]}).ok:
		push_error("weather demo: bad document")
	_cam.fov = 85.0
	_cam.position = Vector3(0, 1.7, 1) if _roof_view == "indoor" else Vector3(5, 2.5, 17)
	add_child(_cam)
	# Indoors, look out of the open side.
	_cam.look_at(Vector3(0, 2.0, 30) if _roof_view == "indoor" else Vector3(0, 2.5, -2))
	_cam.make_current()


func _block(size: Vector3, at: Vector3) -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var cube := BoxMesh.new()
	cube.size = size
	mesh.mesh = cube
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.32, 0.3, 0.27) if size.y < 2.0 else Color(0.45, 0.36, 0.28)
	mesh.material_override = mat
	body.add_child(mesh)
	body.position = at
	add_child(body)


func _post(at: Vector3, colour: Color) -> void:
	var m := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = Vector3(0.3, 10, 0.3)
	m.mesh = b
	var mat := StandardMaterial3D.new()
	mat.albedo_color = colour
	m.material_override = mat
	m.position = at
	add_child(m)


func _process(delta: float) -> void:
	_snow.advance(delta, _cam.global_position)
	_rain.advance(delta, _cam.global_position)
	_frames += 1
	if _shot_path != "" and _frames == 120:
		var img := get_viewport().get_texture().get_image()
		img.save_png(_shot_path)
		print("saved ", _shot_path)
		get_tree().quit()


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed:
		return
	if k.keycode == KEY_Q:
		var q := ((int(_snow.quality) + 2) % 3) as GSFxWeather.Quality
		_snow.quality = q
		_rain.quality = q
	elif k.keycode == KEY_W:
		_cam.position.z -= 2.0
	elif k.keycode == KEY_S:
		_cam.position.z += 2.0
