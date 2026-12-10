extends Node2D
class_name FogOfWar

@export var world_size: Vector2 = Vector2(2000, 2000)
@export var world_origin: Vector2 = Vector2.ZERO
@export var reveal_mask_viewport: SubViewport
@export var fog_sprite: Sprite2D

func _ready():
	# Scale the fog sprite so it covers the entire world
	fog_sprite.position = world_origin
	fog_sprite.scale = world_size
	var size = fog_sprite.texture.get_size() * fog_sprite.scale
	var origin = fog_sprite.global_position - size * 0.5

	# Assign the reveal mask texture to the fog shader
	var mat := fog_sprite.material
	mat.set_shader_parameter("reveal_mask", reveal_mask_viewport.get_texture())
	mat.set_shader_parameter("world_origin", origin)
	mat.set_shader_parameter("world_size", size)
