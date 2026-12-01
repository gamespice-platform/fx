@tool
class_name GSMuzzleFlashConfig
extends GSConfig

## Muzzle flash settings, layered like every [GSConfig] (`GS_MUZZLE_*`, `--muzzle-*`).

## 0 off, 1 hard-edged and no light (cheapest, web and mobile), 2 dithered with a light, 3 smooth with a light.
@export_range(0, 3, 1) var quality: int = 3

## Light energy multiplier; 0 drops the flash light on every tier.
@export_range(0.0, 2.0, 0.05) var light_scale: float = 1.0

## Flash light colour; alpha 0 keeps the art's own (some variants are pink-white, which reads as a pink pool on a gun).
@export var light_color: Color = Color(0, 0, 0, 0)

## Flash light range in metres; 0 keeps the art's own.
@export_range(0.0, 20.0, 0.1) var light_range: float = 0.0

## The flash's hot core colour; alpha 0 keeps the scene's own. Either way it is written onto the flash's materials, because the art's scene sets its colours while instancing, before its particles exist, and variant 1's shared materials are pink and teal.
@export var flash_color: Color = Color(0, 0, 0, 0)

## The flash's outer (edge) colour; alpha 0 keeps the scene's own.
@export var flash_edge_color: Color = Color(0, 0, 0, 0)

## Multiplies the art's emission (2 on the flames, 4 on the glow): under 1 keeps a flash near the camera from blooming into a white cloud.
@export_range(0.0, 4.0, 0.05) var emission_scale: float = 1.0

## Size of a flash on someone else's gun (a bot's, another player's, a dropped prop's) against the art's own; the art is authored about a metre and a half long.
@export_range(0.05, 4.0, 0.05) var world_scale: float = 1.0

## Size of a flash on the first-person gun against the art's own.
@export_range(0.05, 4.0, 0.05) var first_person_scale: float = 1.0

## A first-person flash fades in over this many metres past [member first_person_fade_near], by its distance from the camera, so a
## mesh never fills the view; 0 turns the fade off. (Before API 18 this drove the art's proximity fade, a soft-particle fade
## against the depth behind the flash, which never faded a flash by its distance from the camera.)
@export_range(0.0, 3.0, 0.05) var first_person_fade: float = 0.6

## Metres from the camera inside which a first-person flash draws nothing.
@export_range(0.0, 2.0, 0.01) var first_person_fade_near: float = 0.1

## A first-person flash's opacity while aiming down sights (see [method GSMuzzleFlash.set_aimed]): a full flash in front of an
## optic floods its lens (zz_m4 judge). 1 keeps it whole.
@export_range(0.0, 1.0, 0.05) var aimed_opacity: float = 0.45

## Seconds a flash shows, however long the art runs: a muzzle flash is a frame or three, and the art's own 0.2 s read as stuck on automatic fire.
@export_range(0.02, 0.2, 0.005) var lifetime: float = 0.05

## Largest flash allowed: 1 very small, 2 small, 3 medium, 4 big.
@export_range(1, 4, 1) var max_size: int = 4


func env_prefix() -> String:
	return "GS_MUZZLE_"


func cli_prefix() -> String:
	return "--muzzle-"

## Instances kept per flash that is not on the first-person gun (a bot's or another player's). One is enough: a shot restarts the flash, and 32 bots at 3 each was 96 particle nodes. The first-person gun keeps 3.
@export_range(1, 3, 1) var world_pool: int = 1

## A flash on someone else's gun is not drawn when the camera is farther than this many metres; 0 never culls.
@export_range(0.0, 500.0, 1.0) var max_distance: float = 120.0

## A flash on someone else's gun carries no light when the camera is farther than this many metres (it still draws); 0 never drops the light.
@export_range(0.0, 200.0, 1.0) var light_distance: float = 30.0
