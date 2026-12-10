extends Control
class_name TechTreeCanvas

## Draws the connector lines between a tech node and its prerequisites.
## The controller (tech_tree_ui.gd) rebuilds `nodes` and `node_screen_pos`
## whenever the visible tree changes, then calls queue_redraw().

var nodes: Array[TechNode] = []
var node_screen_pos: Dictionary = {}   # tech_id -> Vector2 (center of its button, in this control's local space)
var unlocked_lookup: Dictionary = {}   # tech_id -> true, used to color completed links differently

const LINE_LOCKED_COLOR := Color(0.4, 0.4, 0.4, 0.6)
const LINE_UNLOCKED_COLOR := Color(0.3, 0.9, 0.4, 0.9)
const LINE_WIDTH := 2.0

func _draw() -> void:
	for node in nodes:
		if not node_screen_pos.has(node.id):
			continue
		var to_pos: Vector2 = node_screen_pos[node.id]
		for prereq_id in node.prerequisites:
			if not node_screen_pos.has(prereq_id):
				continue
			var from_pos: Vector2 = node_screen_pos[prereq_id]
			var both_unlocked = unlocked_lookup.has(prereq_id) and unlocked_lookup.has(node.id)
			var color = LINE_UNLOCKED_COLOR if both_unlocked else LINE_LOCKED_COLOR
			draw_line(from_pos, to_pos, color, LINE_WIDTH)
