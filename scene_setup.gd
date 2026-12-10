# in the main scene's script
extends Node
@export var fleet_manager: Node2D
@export var ai: Node
@export var detection_manager: Node
@export var ship_spawner: Node2D

func _ready() -> void:
	StoryEventManager.setup(fleet_manager, ai, detection_manager, ship_spawner)
	StoryEventManager.register_event("res://events/SpawnTest.tres")
