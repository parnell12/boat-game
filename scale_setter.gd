# Autoload, runs once at startup
extends Node

func _ready() -> void:
	var display_scale := DisplayServer.screen_get_scale()  # 1.0, 1.5, 2.0, etc.
	get_window().content_scale_factor = display_scale
