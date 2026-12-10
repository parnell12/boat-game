# world_state.gd (autoload)
extends Node

signal fact_changed(key: String, value)

var _facts: Dictionary = {}

func set_fact(key: String, value) -> void:
	if _facts.get(key) == value:
		return                      # no change, no signal, no re-evaluation
	_facts[key] = value
	fact_changed.emit(key, value)

func get_fact(key: String, default = null):
	return _facts.get(key, default)
