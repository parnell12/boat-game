extends Node2D

func _ready():
	print("here")
	for child in get_children():
		if child is GPUParticles2D:
			child.restart()
	$AudioStreamPlayer2D.play()
	await get_tree().create_timer(3).timeout
	queue_free()
