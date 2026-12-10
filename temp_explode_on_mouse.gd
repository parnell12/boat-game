extends Node2D

@export var explosion_scene: PackedScene

func _unhandled_input(event):
	if event is InputEventMouseButton \
	and event.button_index == MOUSE_BUTTON_LEFT \
	and event.pressed:

		var world_pos = get_global_mouse_position()

		var explosion = explosion_scene.instantiate()
		explosion.global_position = world_pos

		get_tree().current_scene.add_child(explosion)
