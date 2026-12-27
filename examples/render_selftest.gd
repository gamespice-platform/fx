extends Node

## Headless checks for [GSFxRenderQuality]: platform picks, snapping, and what lands on a viewport.

const SECTIONS := 4
const CHECKS := 24

var _passed := 0
var _failed := 0
var _section_count := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_config()
	_viewport()
	_store()
	_texture_quality()
	print("")
	print("%d sections, %d passed, %d failed" % [_section_count, _passed, _failed])
	if _section_count != SECTIONS or _passed + _failed != CHECKS:
		print("ERROR: %d sections and %d checks ran, %d and %d expected" % [_section_count, _passed + _failed, SECTIONS, CHECKS])
		get_tree().quit(1)
		return
	get_tree().quit(1 if _failed > 0 else 0)


func _config() -> void:
	_section("Config picks and snaps")
	var c := GSFxRenderConfig.new()
	_check(c.effective_anisotropy() == (16 if GSPlatform.is_desktop() else 4), "auto anisotropy follows the platform")
	_check(c.effective_aa() == (GSFxRenderConfig.Aa.MSAA_4X if GSPlatform.is_desktop() else GSFxRenderConfig.Aa.FXAA), "auto aa follows the platform")
	c.anisotropy = 7
	_check(c.effective_anisotropy() == 4, "7 snaps down to 4")
	c.anisotropy = 16
	_check(c.effective_anisotropy() == 16, "16 stays")
	c.anisotropy = 1
	_check(c.effective_anisotropy() == 0, "1 is off")
	c.anisotropy = 0
	_check(c.effective_anisotropy() == 0, "0 is off")
	c.aa = GSFxRenderConfig.Aa.TAA
	_check(c.effective_aa() == GSFxRenderConfig.Aa.TAA, "an explicit aa is kept")


func _viewport() -> void:
	_section("It lands on the viewport")
	var q := GSFxRenderQuality.new()
	add_child(q)
	var c := GSFxRenderConfig.new()
	c.anisotropy = 8
	c.aa = GSFxRenderConfig.Aa.MSAA_2X
	c.mip_bias = -0.5
	q.apply_config(c)
	var vp := get_viewport()
	_check(vp.anisotropic_filtering_level == Viewport.ANISOTROPY_8X, "8x")
	_check(vp.msaa_3d == Viewport.MSAA_2X, "msaa 2x")
	_check(is_equal_approx(vp.texture_mipmap_bias, -0.5), "mip bias")
	c.aa = GSFxRenderConfig.Aa.TAA_FXAA
	q.apply()
	var ssaa_ok := not GSFxRenderQuality._has_screen_space_aa() or (vp.use_taa and vp.screen_space_aa == Viewport.SCREEN_SPACE_AA_FXAA)
	_check(ssaa_ok and vp.msaa_3d == Viewport.MSAA_DISABLED, "taa+fxaa clears msaa (screen-space parts only where the renderer has them)")
	c.render_scale = 0.7
	q.apply()
	_check(vp.scaling_3d_mode == (Viewport.SCALING_3D_MODE_FSR if GSFxRenderQuality._has_fsr() else Viewport.SCALING_3D_MODE_BILINEAR), "scale under 1 uses FSR where the renderer has it")
	c.render_scale = 1.0
	q.apply()
	_check(vp.scaling_3d_mode == Viewport.SCALING_3D_MODE_BILINEAR, "scale 1 is native")
	_check(q.describe().contains("aniso 8x"), "describe")


func _store() -> void:
	_section("A settings store drives it")
	var s := _Store.new()
	s.values = {&"aniso": 2, &"aa": GSFxRenderConfig.Aa.FXAA}
	var q := GSFxRenderQuality.new()
	add_child(q)
	q.follow(s)
	_check(get_viewport().anisotropic_filtering_level == Viewport.ANISOTROPY_2X, "read at follow")
	s.values[&"aniso"] = 16
	s.changed.emit(&"aniso", 16, &"user")
	_check(get_viewport().anisotropic_filtering_level == Viewport.ANISOTROPY_16X, "follows a change")
	s.values[&"aniso"] = 0
	s.changed.emit(&"gore", true, &"user")
	_check(get_viewport().anisotropic_filtering_level == Viewport.ANISOTROPY_16X, "ignores other keys")


func _texture_quality() -> void:
	_section("Texture quality keeps a held gun sharp")
	var s := _Store.new()
	s.values = {&"texture_quality": 0}
	var q := GSFxRenderQuality.new()
	add_child(q)
	q.follow(s)
	var vp := get_viewport()
	_check(is_equal_approx(vp.texture_mipmap_bias, GSFxGraphics.TEXTURE_BIAS[0]), "low adds the table's bias")
	# The bias is the whole view's, guns included: over half a mip a rifle on low visibly loses its detail (gun_look_probe, Fatal Contact).
	_check(GSFxGraphics.texture_bias(0) <= 0.5 and GSFxGraphics.texture_bias(1) <= 0.25, "low and medium blur by half a mip at most")
	_check(is_zero_approx(GSFxGraphics.texture_bias(2)) and GSFxGraphics.texture_bias(3) < 0.0, "high is neutral and ultra sharper")
	_check(GSFxGraphics.texture_bias(4) < 0.0 and GSFxGraphics.texture_bias(4) > GSFxGraphics.texture_bias(3), "very high (4) sits between high and ultra")
	var c := GSFxRenderConfig.new()
	c.texture_blur = 3.0
	q.apply_config(c)
	_check(is_equal_approx(vp.texture_mipmap_bias, 1.5), "an operator's texture_blur scales it")
	c.texture_blur = 0.0
	q.apply()
	_check(is_zero_approx(vp.texture_mipmap_bias), "0 blurs nothing")
	_check(GSFxGraphics.texture_bias(3) < 0.0, "and leaves ultra's sharpening alone")
	GSFxGraphics.texture_blur = 1.0
	q.queue_free()


class _Store extends RefCounted:
	signal changed(key: StringName, value: Variant, why: StringName)
	var values := {}

	func get_value(key: StringName) -> Variant:
		return values.get(key)

	func get_int(key: StringName, d: int) -> int:
		return int(values.get(key, d))

	func get_float(key: StringName, d: float) -> float:
		return float(values.get(key, d))


func _section(title: String) -> void:
	_section_count += 1
	print("-- %s" % title)


func _check(ok: bool, what: String) -> void:
	if ok:
		_passed += 1
	else:
		_failed += 1
		print("FAIL: %s" % what)
