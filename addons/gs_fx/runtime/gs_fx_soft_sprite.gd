class_name GSFxSoftSprite
extends RefCounted
## A soft round particle sprite and the material that draws it: a particle quad with no texture is a hard square.

const SIZE := 64


## A white disc fading to nothing at the rim, bilinear filtered (never nearest, which is what shows as big pixels).
static func texture() -> Texture2D:
	return GSSimFxBody.soft_texture()


## A billboarded, unshaded material for a particle quad: [param colour] times the soft disc, additive for fire, alpha-blended for smoke.
static func material(colour: Color, additive: bool = true) -> StandardMaterial3D:
	return GSSimFxBody.soft_material(colour, additive)
