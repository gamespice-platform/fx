extends RefCounted

## GameSpice FX's API level. The rule for bumping it is on [GSAddonApi].
##
## LEVEL rises by one for anything a game could call that did not exist before. OLDEST is
## raised to LEVEL when something a game could have called is removed or changes meaning,
## because every pack built before that no longer compiles against this addon.

# 1: everything before this file existed (an absent file reads as 1).
# 2: GSFxBeacon, the marker that says where somebody is.
# 3: GSFxBeacon.ping_enabled, for a game that plays the ping through its own catalogue.
# 4: GSFxBeacon.resize(), ring radius and column height applied to a beacon that exists.
# 5: GSFxWeather and GSFxWeatherDef, snow and rain inside volumes; GSFxConfig.weather_quality and weather_density.
# 6: GSFxDecals, GSFxDecalConfig and GSFxDecalSheet: pooled blood splatters and data-placed static decals.
# 7: GSFxBlood, splatter behind a hit or under a victim (rays, settings, server splat rate limit).
# 8: GSFxRenderConfig and GSFxRenderQuality: anisotropy, anti-aliasing, mip bias and sharpness on a viewport.
# 9: GSFxBreak and GSFxBreakConfig: break particles and a sound keyed by material.
# 10: GSFxPoolConfig, GSFxLightBudget, GSFxLightPool and GSFxMeshPool: pooled impact nodes and a dynamic-light cap.
# 11: GSFxManager.surface_at() and spawn_on_surface(): the surface query decals use, public, and impact effects that follow a moving body.
# 12: GSFxBlood.splat_burst(): a fan of blood rays for a thrown limb or gib.
# 13: GSFxDef.pooled, GSFxConfig.pool_per_scene, GSFxManager.clear_pool() and pooled_count(): scene pooling for fire-and-forget effects.
# 14: GSFxBreakConfig.pool and pool_max_idle, GSFxBreak.built, idle_count(), park_all() and clear_pool(): pooled break bursts.
# 15: GSFxConfig.decal_pool, decal_pool_max_idle and decal_prefill, GSFxDecalPool, GSFxManager.prefill(), decal_pool_idle() and decals_reused: pooled decals reset to the scene's own state.
# 16: GSMuzzleFlashConfig.light_color and light_range: a game sets a muzzle flash's light colour and reach.
# 17: GSMuzzleFlashConfig.flash_color, flash_edge_color, emission_scale, world_scale and first_person_scale; a flash's own colours now reach its materials.
# 18: GSMuzzleFlash.set_aimed() and aimed_alpha(), GSMuzzleFlashConfig.aimed_opacity and first_person_fade_near; first_person_fade now fades by distance from the camera (it drove a soft-particle fade that never did).
# 19: GSFxBreak.warm_items(): the particle meshes and materials (and sounds) a first burst would compile, for a loading-cover warm-up.
# 20: GSMuzzleFlash.warm_items(): the flash scenes' meshes and materials (particle process and draw passes) for a loading-cover warm-up.
# 21: GSFxFire, GSFxSurface, GSFxArcs, GSFxSparks, GSFxScreenStun, GSFxScreenTunnel and GSFxNoise: fire, pools, lightning, sparks and the stun and rush screens.
# 22: GSFxGraphics.texture_bias() and texture_blur, GSFxRenderConfig.texture_blur: how much the low and medium texture qualities blur.
# 23: GSFxTextureTiers: model textures by `texture_quality`, live, higher tiers fetched as packs on demand.
# 24: GSFxWeather.roof_mask, roof_layers, roof_cell, roof_rays_per_tick, rebake_roofs() and GSFxRoofMask: precipitation stops at roofs.
# 25: the roof mask is GameSpice Sim's GSSimRoofMask (no script twin); GSFxRoofMask is gone and
# GSFxWeather.roof_rays_per_tick is now roof_budget_usec.
# 26: GSFxTextureTiers.base_tiers, base_of() and busy(); tier textures load off the main thread.
# 27: GSFxTextureTiers.derived(): a runtime copy of a tiered texture follows the tier too.
# 28: GSFxGraphics.step_dynamic() and dynamic_target() are GameSpice Sim's (GSSimFxGraphics.step_dynamic, API 399).
# 29: Gone with the move into GameSpice Sim (needs 1129): GSFxGraphics.is_prop and make_anisotropic.
const LEVEL := 29
const OLDEST := 29
