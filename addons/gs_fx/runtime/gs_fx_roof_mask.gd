class_name GSFxRoofMask
extends RefCounted

## The height of the highest static collision over each cell of a square around the camera, which
## [GSFxWeather] hands to its shader so that nothing falls under a roof.
##
## One downward ray per cell, a budget of them per physics tick. Cells sit on a world lattice, so
## moving the window keeps every cell the old and new square share and casts only the new ones.
## Nothing runs between bakes. Moving bodies (characters, rigid bodies) are not roofs.

## Cells along one side.
const CELLS := 256

## The window moves once the camera is this fraction of its side from the middle.
const DRIFT := 0.25

## Rays start this far above the camera.
const REACH := 60.0

## The height of a cell with nothing in it.
const OPEN := -1.0e9

## How many moving bodies one ray looks past.
const SKIPS := 4

var cell: float = 0.5
var layers: int = 1

var _heights := PackedFloat32Array()
var _first := Vector2i.ZERO
var _todo := PackedInt32Array()
var _next := 0
var _top := 0.0
var _ready_once := false
var _query := PhysicsRayQueryParameters3D.new()
var _centre := Vector2(INF, INF)


func _init(cell_size: float = 0.5, collision_layers: int = 1) -> void:
	cell = cell_size
	layers = collision_layers


## Metres along one side of the square.
func span() -> float:
	return CELLS * cell


## The world x and z of the square's low corner.
func origin() -> Vector2:
	return Vector2(_first) * cell


## Whether [param viewer] has left the middle of the square, with no bake already running.
func stale(viewer: Vector3) -> bool:
	return _next >= _todo.size() and Vector2(viewer.x, viewer.z).distance_to(_centre) > span() * DRIFT


## Whether the last [method start] still has rays to cast.
func baking() -> bool:
	return _next < _todo.size()


## Moves the square over [param viewer] and lists the cells that need a ray, nearest rows first.
func start(viewer: Vector3) -> void:
	var first := Vector2i(floori(viewer.x / cell), floori(viewer.z / cell)) - Vector2i(CELLS / 2, CELLS / 2)
	var moved := first - _first
	var old := _heights
	_heights = PackedFloat32Array()
	_heights.resize(CELLS * CELLS)
	_heights.fill(OPEN)
	_todo = PackedInt32Array()
	_next = 0
	_top = viewer.y + REACH
	_centre = Vector2(viewer.x, viewer.z)
	for n in CELLS:
		# Middle row, then one either side, outwards.
		var z := CELLS / 2 + (-((n + 1) / 2) if n % 2 == 1 else n / 2)
		for x in CELLS:
			var ox := x + moved.x
			var oz := z + moved.y
			if _ready_once and ox >= 0 and oz >= 0 and ox < CELLS and oz < CELLS:
				_heights[z * CELLS + x] = old[oz * CELLS + ox]
			else:
				_todo.append(z * CELLS + x)
	_first = first
	_ready_once = true


## Casts up to [param budget] rays (0: all that are left). True once the square is complete.
func step(space: PhysicsDirectSpaceState3D, budget: int) -> bool:
	var end := _todo.size() if budget <= 0 else mini(_next + budget, _todo.size())
	_query.collision_mask = layers
	for i in range(_next, end):
		var at := _todo[i]
		var x := (_first.x + at % CELLS + 0.5) * cell
		var z := (_first.y + at / CELLS + 0.5) * cell
		_heights[at] = _cast(space, x, z)
	_next = end
	return _next >= _todo.size()


## The roof height over the world point [param x], [param z]; [constant OPEN] with nothing there.
func height_at(x: float, z: float) -> float:
	var at := Vector2i(floori(x / cell), floori(z / cell)) - _first
	if _heights.is_empty() or at.x < 0 or at.y < 0 or at.x >= CELLS or at.y >= CELLS:
		return OPEN
	return _heights[at.y * CELLS + at.x]


## The heights as a one-channel float image, x along its width and z down it.
func image() -> Image:
	return Image.create_from_data(CELLS, CELLS, false, Image.FORMAT_RF, _heights.to_byte_array())


func _cast(space: PhysicsDirectSpaceState3D, x: float, z: float) -> float:
	_query.from = Vector3(x, _top, z)
	_query.to = Vector3(x, _top - REACH * 4.0, z)
	var skip: Array[RID] = []  # perf-lint: allow alloc only while a bake runs
	for _n in SKIPS:
		_query.exclude = skip
		var hit := space.intersect_ray(_query)
		if hit.is_empty():
			break
		var body: Object = hit["collider"]
		if body is CharacterBody3D or body is RigidBody3D:
			skip.append(hit["rid"])
			continue
		return (hit["position"] as Vector3).y
	return OPEN
