class_name GSFxSweep
extends RefCounted

## Finds GameSpice Sim's sweep of this addon's per-frame lists (GSSimFxSweep). Found by name, so an install without it keeps
## the script loops.

const CLASS := &"GSSimFxSweep"

## Off: what is made from here on runs the script loops (the parity suite).
static var native := true


## The sweep for [param owner], or null. Only the [param stock] script gets one: a subclass may have its own idea of a step.
static func of(owner: Object, stock: Script) -> Object:
	if native and owner.get_script() == stock and ClassDB.class_exists(CLASS):
		return ClassDB.instantiate(CLASS)
	return null
