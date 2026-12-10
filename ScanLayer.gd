class_name ScanLayer
extends Node2D

@export var reveal_material: ShaderMaterial

var radius: float
var start_time: float
var duration: float

var sprite: Sprite2D

func _ready():

	sprite = Sprite2D.new()
	var tex := ImageTexture.create_from_image(Image.create(int(radius*2), int(radius*2), false, Image.FORMAT_RGBA8))
	sprite.texture = tex
	sprite.offset = Vector2(radius, radius)  # center it
	sprite.material = reveal_material.duplicate()
	add_child(sprite)

	sprite.material.set_shader_parameter("u_radius", radius)

func update_visual():
	var now = Time.get_ticks_msec() / 1000.0
	var age = now - start_time
	var alpha = clamp(1.0 - age / duration, 0.0, 1.0)
	sprite.material.set_shader_parameter("u_alpha", alpha)
