extends CanvasLayer

@export var Player: Node2D

@export var liveSelectedUI: Control


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	Player.New_Ship_Selected.connect(activateUI)
	#Player.New_Ship_Selected.connect(liveSelectedUI._on_new_ship)
	PlayableArea.reset(get_relevant_ui_elements())
	print("viewport", get_viewport().get_visible_rect())
	print("playable", PlayableArea.playable_rect)
	pass # Replace with function body.

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	pass

func activateUI(ships:Array):
	liveSelectedUI.show()
	pass
	
func get_relevant_ui_elements(recursive: bool = true, include_invisible: bool = false, group_name: String = "") -> Array:
	var out := []
	_collect_controls(self, out, recursive, include_invisible, group_name)
	return out

func _collect_controls(node: Node, out: Array, recursive: bool, include_invisible: bool, group_name: String) -> void:
	for child in node.get_children():
		if child is Control:
			var ctrl := child as Control
			if (include_invisible or ctrl.visible) and (group_name == "" or ctrl.is_in_group(group_name)):
				out.append(ctrl)
		if recursive and child.get_child_count() > 0:
			_collect_controls(child, out, recursive, include_invisible, group_name)
