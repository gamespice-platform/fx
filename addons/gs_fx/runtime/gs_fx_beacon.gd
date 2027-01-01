class_name GSFxBeacon
extends Node3D

## A marker that says WHERE somebody is: a ring at their feet that sends out a ripple once a
## period, a thin column above them drawn through everything, and a positional ping.
##
## [b]Seven games had their own copy of this[/b], three of them byte for byte, and every one
## for the same two jobs: an administrator's `beacon`, and a game rule that gives the last few
## players of a side away (the hiding games' "last one standing"). It is one node now, and a
## game sets the colour, the period and the column's height and moves it.
##
## [b]Drawn from one replicated flag on every client; nothing about the picture travels.[/b]
## The server decides who is marked and each client draws its own ripple, because two screens
## a quarter of a second apart in a ripple is not something anybody can see, and a phase on
## the wire would be a message a second per marked player for nothing.
##
## [b]The column is the half that matters.[/b] A ring alone says where somebody is only to
## somebody who can already see their feet; a column with no depth test says it from anywhere,
## through walls and floors. The ring keeps its depth test: a ring showing through a floor
## would put the player on top of it when they are under it.
##
## [b]No column on your own marker.[/b] Set [member local_view] for the marked player's own
## view: a first-person camera stands inside the column, and a no-depth-test cylinder seen from
## inside is a translucent smear over the whole screen. They still see the ring and hear the
## ping, which is how they know.
##
## [b]The ping is synthesised unless a stream is given[/b], so a game that ships no sound
## still has one. A tenth of a second of a falling sine on an [AudioStreamPlayer3D], so it
## comes from where the player is: the whole of a beacon's job is to say where, and a flat
## ping says only that somebody somewhere is marked.
##
## [b]Top level[/b], so it is placed where the player is DRAWN rather than inheriting the
## body's per-tick transform: a ring that stepped at the tick rate under a smoothly moving
## camera reads as the ring juddering. The game calls [method advance] once a frame and sets
## [code]global_position[/code] to where it drew the player.

## Seconds between ripples, and between pings.
@export_range(0.1, 10.0, 0.05) var period: float = 1.0

## How far a ripple spreads before it has faded, as a multiple of the ring.
@export_range(1.0, 10.0, 0.1) var ripple_scale: float = 3.5

## The marker's colour. Magenta by default: the one colour least likely to be any game's sky,
## floor or team.
@export var colour: Color = Color(0.98, 0.22, 0.86)

## The column's length, in metres. Tall enough to clear what stands between the marked player
## and the furthest place anybody watches from.
@export_range(0.0, 500.0, 0.5) var column_height: float = 30.0

## Where the column starts above the feet, so it marks the player rather than hiding them.
@export_range(0.0, 10.0, 0.05) var column_base: float = 2.2

## The ring's outer radius, in metres.
@export_range(0.1, 10.0, 0.05) var ring_radius: float = 0.8

## Metres the ping carries. Past this a ping is noise from nowhere.
@export_range(0.0, 2000.0, 1.0) var ping_range: float = 180.0

## Whether the marker pings at all. Off for a game that plays the ping through its own
## sound catalogue (listening for the [method advance] return), so it is not heard twice.
@export var ping_enabled: bool = true

## The ping, or null to synthesise one.
@export var ping_stream: AudioStream = null

## Volume of the ping, in decibels.
@export_range(-60.0, 12.0, 0.5) var ping_volume_db: float = 0.0

## The bus the ping plays on.
@export var ping_bus: StringName = &"Master"

const PING_HZ := 880.0
const PING_SEC := 0.12
const PING_MIX_RATE := 22050

## Whether this is the marked player's own view. Hides the column; see the class notes.
var local_view: bool = false:
	set(value):
		local_view = value
		if _column != null:
			_column.visible = not value

## Pings played since this marker was built. For a check: the rate is the promise.
var pings: int = 0

var _ring: MeshInstance3D = null
var _ripple: MeshInstance3D = null
var _column: MeshInstance3D = null
var _ripple_material: StandardMaterial3D = null
var _ring_material: StandardMaterial3D = null
var _column_material: StandardMaterial3D = null
var _voice: AudioStreamPlayer3D = null
static var _pulse: RefCounted = GSNativeHooks.make(&"GSSimFxBeacon", "markers do not pulse")

var _built: bool = false

## Seconds into the current period. Starts at the end of one, so the first advance pings:
## somebody turning a beacon on should hear it start, not a second later.
var _phase: float = -1.0


func _init() -> void:
	top_level = true


func _ready() -> void:
	build()


## Builds the meshes and the voice from the current settings. Called on entering the tree;
## call it again after changing [member colour]; for a size use [method resize], which does not rebuild.
func build() -> void:
	GSSimFxBeacon.build_marker(self)


## Moves the time on by [param delta], redraws, and pings when a new ripple starts. Returns
## whether it pinged.
# native-twin: GSSimFxBeacon.advance
# hot-script: hook asked by gs-sim only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func advance(delta: float) -> bool:
	return _pulse != null and _pulse.call(&"advance", self, delta)  # perf-lint: allow dynamic_call one marker a script moves


## Resizes a marker that already exists, keeping its phase, its pings and its materials.
##
## [method build] rebuilds everything, which restarts nothing visible but frees and re-adds
## the voice and the meshes: wrong for a marker that changes size while it is running (a
## beacon that follows a player from on foot into a vehicle and back, every time they
## board). This edits the meshes in place instead. A negative [param base] leaves
## [member column_base] alone.
func resize(radius: float, height: float, base: float = -1.0) -> void:
	ring_radius = clampf(radius, 0.1, 10.0)
	column_height = clampf(height, 0.0, 500.0)
	if base >= 0.0:
		column_base = base
	if not _built:
		return

	var ring_mesh := _ring.mesh as TorusMesh
	ring_mesh.inner_radius = ring_radius * 0.775
	ring_mesh.outer_radius = ring_radius
	var ripple_mesh := _ripple.mesh as TorusMesh
	ripple_mesh.inner_radius = ring_radius * 0.825
	ripple_mesh.outer_radius = ring_radius * 0.95
	(_column.mesh as CylinderMesh).height = maxf(column_height, 0.01)
	_column.position = Vector3(0.0, column_height * 0.5 + column_base, 0.0)
	_column.visible = not local_view and column_height > 0.0


## Whether the column is being drawn. For a check.
func column_shown() -> bool:
	return _column != null and _column.visible


## A short falling sine, as sixteen-bit PCM.
##
## Falling rather than flat, and an octave under the tone a hit marker would use, so it is
## heard as "there" rather than as "I hit something" when both happen at once.
static func synth_ping() -> AudioStreamWAV:
	return GSSimFxBeacon.synth_ping()


func describe() -> Dictionary:
	return {
		"period": period,
		"colour": colour.to_html(false),
		"column": column_shown(),
		"pings": pings,
	}
