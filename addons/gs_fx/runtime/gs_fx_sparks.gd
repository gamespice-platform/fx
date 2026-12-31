class_name GSFxSparks
extends RefCounted
## Hot sparks: short bright streaks that fly, fall and die. A one-shot burst or a steady spitting emitter.

## A burst at [param at] in [param parent]'s space; frees itself.
static func burst(parent: Node, at: Vector3, colour: Color = Color(1.0, 0.72, 0.28), amount: int = 40) -> CPUParticles3D:
	return GSSimFxSparks.burst(parent, at, colour, amount)


## A steady spitting source (a box about to go off); move it, set `emitting`, and free it when done.
static func emitter(amount: int = 24, colour: Color = Color(1.0, 0.72, 0.28)) -> CPUParticles3D:
	return GSSimFxSparks.emitter(amount, colour)
