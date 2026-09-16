extends TextureRect


# Called when the node enters the scene tree for the first time.
func close() -> void:
	queue_free()
	
