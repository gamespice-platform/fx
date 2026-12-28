class_name GSFxMeshPool
extends Node3D

## Reused MeshInstance3D nodes for impact marks and flashes, so none is built or freed mid-match. Place it yourself; no autoload.

## Most idle instances one pool keeps; a release past it frees the instance instead (-1: keep
## all). A pool otherwise stays at its busiest moment for the rest of the match, and a game with
## one pool per player (64 in a 16v16 with bots) holds over a thousand hidden meshes.
static var max_idle := -1

var _n: RefCounted = GSNativeHooks.make(&"GSSimFxMeshPool", "impact marks and flashes are not drawn")


## Builds [param count] hidden instances (default [member GSFxPoolConfig.prewarm_meshes]) of [param mesh] and draws them for [param frames] frames so the shader compiles under a loading cover.
# native-twin: GSSimFxMeshPool.prewarm
func prewarm(mesh: Mesh, material: Material = null, count: int = -1, frames: int = 2) -> void:
	if _n == null:
		return
	_n.call(&"prewarm", self, mesh, material, GSFxLightBudget.config.prewarm_meshes if count < 0 else count)  # perf-lint: allow dynamic_call the pool is native
	if is_inside_tree():
		for i in frames:
			await get_tree().process_frame
	_n.call(&"settle")  # perf-lint: allow dynamic_call the pool is native


## A visible instance showing [param mesh] at [param xform], reused when one is idle. Give it back with [method release].
# native-twin: GSSimFxMeshPool.acquire
func acquire(mesh: Mesh, xform: Transform3D, material: Material = null) -> MeshInstance3D:
	return _n.call(&"acquire", self, mesh, xform, material) if _n != null else null  # perf-lint: allow dynamic_call the pool is native


## Returns an instance for reuse (hidden, not freed).
# native-twin: GSSimFxMeshPool.release
func release(m: MeshInstance3D) -> void:
	if _n != null:
		_n.call(&"release", m, max_idle)  # perf-lint: allow dynamic_call the pool is native


## Instances built so far, in use or idle.
# native-twin: GSSimFxMeshPool.built
func built() -> int:
	return _n.call(&"built") if _n != null else 0  # perf-lint: allow dynamic_call the pool is native


## Idle instances ready for reuse.
# native-twin: GSSimFxMeshPool.idle
func idle() -> int:
	return _n.call(&"idle") if _n != null else 0  # perf-lint: allow dynamic_call the pool is native
