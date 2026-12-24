class_name GSFxNoise
extends RefCounted
## One small tiling value noise for the procedural effect shaders: built once on first use, never a NoiseTexture2D (a main-thread stall).

const SIZE := 128
static var _texture: ImageTexture = null


static func texture() -> ImageTexture:
	if _texture == null:
		var rng := RandomNumberGenerator.new()
		rng.seed = 7
		var data := PackedByteArray()
		data.resize(SIZE * SIZE)
		var sum := PackedFloat32Array()
		sum.resize(SIZE * SIZE)
		var weight := 0.55
		for cells: int in [8, 16, 32]:
			var grid := PackedFloat32Array()
			grid.resize(cells * cells)
			for i in grid.size():
				grid[i] = rng.randf()
			for y in SIZE:
				var fy := float(y * cells) / SIZE
				var y0 := int(fy)
				var ty := smoothstep(0.0, 1.0, fy - y0)
				for x in SIZE:
					var fx := float(x * cells) / SIZE
					var x0 := int(fx)
					var tx := smoothstep(0.0, 1.0, fx - x0)
					var top := lerpf(grid[y0 * cells + x0], grid[y0 * cells + (x0 + 1) % cells], tx)
					var row := ((y0 + 1) % cells) * cells
					var bottom := lerpf(grid[row + x0], grid[row + (x0 + 1) % cells], tx)
					sum[y * SIZE + x] += lerpf(top, bottom, ty) * weight
			weight *= 0.55
		for i in sum.size():
			data[i] = clampi(int(sum[i] * 255.0), 0, 255)
		var image := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_L8, data)
		image.generate_mipmaps()
		_texture = ImageTexture.create_from_image(image)
	return _texture
