class_name aa_gun
extends Node2D

@export var max_range: float
@export var min_damage: float
@export var max_damage: float
@export var fire_rate: float = 0.75
@export var base_accuracy: float

var med_accuracy_range := 500.0
var high_accuracy_range := 1000.0

var target: Node2D = null
var _time_since_last_shot := 0.0
var _shell_pool: Array = []
var _active_shells: Array = []

func _process(delta: float) -> void:
	if target == null:
		return

	_time_since_last_shot += delta
	if _time_since_last_shot < fire_rate:
		return

	var self_pos := global_position
	var target_pos := target.global_position
	var dist := self_pos.distance_to(target_pos)

	if dist > max_range:
		return

	var hit_chance := _calculate_hit_chance(dist)
	if randf() <= hit_chance:
		_fire_at_target(self_pos, target_pos)
	else:
		_fire_near_target(self_pos, target_pos)

	_time_since_last_shot = 0.0


func _calculate_hit_chance(dist: float) -> float:
	var accuracy := base_accuracy
	if dist <= high_accuracy_range:
		pass
	elif dist <= med_accuracy_range:
		var t := (dist - high_accuracy_range) / (med_accuracy_range - high_accuracy_range)
		accuracy *= lerp(1.0, 0.5, t)
	else:
		var t := (dist - med_accuracy_range) / (max_range - med_accuracy_range)
		accuracy *= lerp(0.5, 0.15, t)

	if "velocity" in target:
		accuracy *= clamp(1.0 - (target.velocity.length() * 0.005), 0.3, 1.0)
	if "altitude" in target:
		accuracy *= clamp(1.0 - (target.altitude / 3000.0), 0.5, 1.0)
	if "erraticness" in target:
		accuracy *= clamp(1.0 - target.erraticness * 0.5, 0.5, 1.0)

	return clamp(accuracy, 0.0, 1.0)

func _recycle_shell(shell: Node2D) -> void:
	shell.visible = false
	_shell_pool.append(shell)
	_active_shells.erase(shell)
	shell.in_pool = true


func _spawn_shell(self_pos: Vector2, lock: bool, target_pos: Vector2, target_obj: Node2D = null) -> void:
	var shell := ShellPool.get_shell()
	shell.position = self_pos
	shell.lock = lock
	shell.target = target_pos
	shell.visible = true
	if target_obj != null:
		shell.target_object = target_obj



func _fire_at_target(self_pos: Vector2, target_pos: Vector2) -> void:
	_spawn_shell(self_pos, true, target_pos, target)


func _fire_near_target(self_pos: Vector2, target_pos: Vector2) -> void:
	var offset := Vector2(randfn(0, 50), randfn(0, 50))
	var predicted := target_pos
	if "velocity" in target:
		predicted += target.velocity * 1.5
	_spawn_shell(self_pos, false, predicted + offset)
