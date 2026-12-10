# front_base.gd
extends Node2D
class_name front_base

signal control_changed(front: front_base)
signal eliminated(front: front_base)
signal linked_up(front: front_base, absorbed_by: front_base)

@export_range(0.0, 1.0, 0.001)
var progress: float = 0.5
@export var update_interval: float = 5.0

var applicable_ports: Array = []
var _timer: Timer

func _ready() -> void:
	_setup_timer()
	_collect_applicable_ports()
	_update_all()

func _setup_timer() -> void:
	_timer = Timer.new()
	_timer.wait_time = update_interval
	_timer.autostart = true
	add_child(_timer)
	_timer.timeout.connect(_on_timer_timeout)

func _on_timer_timeout() -> void:
	_apply_influence_to_progress()
	_update_all()

# --- Overridden by subclasses ---
func _update_all() -> void:
	pass

func get_control_polygon(team: int) -> PackedVector2Array:
	return PackedVector2Array()

func _collect_applicable_ports() -> void:
	pass

# Shared, fixed version of the old port-influence bug: this now
# accumulates over time instead of overwriting `progress` with a
# throwaway local, so it actually affects the front.
const PORT_INFLUENCE_FALLOFF := 0.008
const PORT_SCALE_TO_PROGRESS := 0.001

func _apply_influence_to_progress() -> void:
	var origin = _get_influence_origin()
	if origin == null:
		return
	var net_influence := 0.0
	for src in applicable_ports:
		if src == null or not is_instance_valid(src):
			continue
		var supply = src.supply_per_tick
		var direction = 1 if src.team == 0 else -1
		var dist = max(1.0, src.global_position.distance_to(origin))
		net_influence += direction * supply / (1.0 + dist * PORT_INFLUENCE_FALLOFF)
	progress = clamp(progress + net_influence * PORT_SCALE_TO_PROGRESS * _timer.wait_time, 0.0, 1.0)
	var band := int(floor(progress * 10.0))
	WorldState.set_fact("front.%s.progress_band" % name, band)

func _get_influence_origin() -> Variant:
	return null
