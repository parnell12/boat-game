@tool
extends ItemList

var guns: Array = []

var highlight = false

func _can_drop_data(position, data) -> bool:
	if typeof(data) == TYPE_DICTIONARY and data.has("type") and data["type"] == "files":
		# Only allow .tres files
		for f in data["files"]:
			if f.ends_with(".tres"):
				return true
	highlight = false
	queue_redraw()
	return false
	
func _drop_data(position: Vector2, data) -> void:
	for f in data["files"]:
		var res = load(f)
		if res is Gun_resource:
			add_item(f.get_file())
			guns.append(res)
	
func _draw():
	if highlight:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.2, 0.6, 1.0, 0.2))
