class_name GSFxNoise
extends RefCounted
## One small tiling value noise for the procedural effect shaders: built once on first use, never a NoiseTexture2D (a main-thread stall).

const SIZE := 128
static var _texture: ImageTexture = null


static func texture() -> ImageTexture:
	if _texture == null:
		_texture = GSSimFxBody.noise()
	return _texture
