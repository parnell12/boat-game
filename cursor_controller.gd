# CursorController.gd
class_name CursorController
extends Node2D

enum CursorMode { DEFAULT, ATTACK_ENEMY, TARGET_PORT, TARGET_ALLY, FORCE_MOVE, DISABLED }

@export var cursor_sprite: Sprite2D
var mode: CursorMode = CursorMode.DEFAULT
var magnet_targets: Array = []
var magnet_radius := 100.0
var current_magnet_target = null

func set_mode(new_mode: CursorMode, targets := []):
	mode = new_mode
	magnet_targets = targets

	match mode:
		CursorMode.DEFAULT:
			Engine.time_scale = 1.0
			_show_system_cursor()
			cursor_sprite.hide()

		CursorMode.FORCE_MOVE:
			Engine.time_scale = 1.0
			_show_system_cursor()
			cursor_sprite.hide()

		CursorMode.ATTACK_ENEMY, CursorMode.TARGET_PORT, CursorMode.TARGET_ALLY:
			Engine.time_scale = 0.5
			_hide_system_cursor()
			cursor_sprite.show()

		CursorMode.DISABLED:
			Engine.time_scale = 1.0
			_show_system_cursor()
			cursor_sprite.hide()

func _process(_delta):
	if mode in [CursorMode.ATTACK_ENEMY, CursorMode.TARGET_PORT, CursorMode.TARGET_ALLY]:
		_update_magnet_cursor()

func _show_system_cursor():
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

func _hide_system_cursor():
	Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)

func _update_magnet_cursor():
	var mouse_pos = get_viewport().get_mouse_position()
	var best = null
	var best_dist = magnet_radius

	for t in magnet_targets:
		var screen_pos = get_viewport().get_canvas_transform() * t.global_position
		var d = screen_pos.distance_to(mouse_pos)
		if d < best_dist:
			best_dist = d
			best = t

	current_magnet_target = best
	cursor_sprite.set_candidate(best)
