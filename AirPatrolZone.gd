extends Area2D
@export var zone_id: int = 0
@export var zone_name: String = "Zone"
@export var loiter_radius: float = 20.0
@export var allowed: bool = true
@export var outline_color: Color = Color(1, 1, 0, 1)
var centrepoint
var _highlighted := false  # true when programmatically selected, not just hovered
var _outline: Line2D

signal zone_clicked(zone_id)
signal zone_hovered(zone_id, entered)

func _ready():
	input_pickable = true
	add_to_group("air_patrol_zones")
	$Polygon2D.visible = false
	sync_highlight()
	_setup_outline()
	connect("input_event", Callable(self, "_on_input_event"))
	connect("mouse_entered", Callable(self, "_on_mouse_entered"))
	connect("mouse_exited", Callable(self, "_on_mouse_exited"))
	centrepoint = get_global_center()

func _setup_outline() -> void:
	var coll := $CollisionPolygon2D
	_outline = Line2D.new()
	_outline.points = coll.polygon
	_outline.closed = true
	_outline.width = 3.0
	_outline.default_color = outline_color
	_outline.position = coll.position
	_outline.rotation = coll.rotation
	_outline.scale = coll.scale
	_outline.z_index = coll.z_index + 2
	_outline.visible = false
	add_child(_outline)

func show_outline() -> void:
	_outline.visible = true

func hide_outline() -> void:
	_outline.visible = false

func show_highlight() -> void:
	_highlighted = true
	$Polygon2D.visible = true

func hide_highlight() -> void:
	_highlighted = false
	$Polygon2D.visible = false

func get_global_center() -> Vector2:
	var poly_node = self.get_child(0)
	var polygon_points = poly_node.polygon
	if polygon_points.size() == 0:
		return global_position
	var center = Vector2.ZERO
	for point in polygon_points:
		center += point
	center /= polygon_points.size()
	return poly_node.to_global(center)

func _on_input_event(_viewport, event, _shape_idx):
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		emit_signal("zone_clicked", zone_id)

func sync_highlight() -> void:
	var coll := $CollisionPolygon2D
	var highlight := $Polygon2D
	if not coll or not highlight:
		return
	highlight.polygon = coll.polygon.duplicate()
	highlight.position = coll.position
	highlight.rotation = coll.rotation
	highlight.scale = coll.scale
	highlight.z_index = coll.z_index + 1

func _on_mouse_entered():
	$Polygon2D.visible = true
	emit_signal("zone_hovered", zone_id, true)

func _on_mouse_exited():
	if not _highlighted:
		$Polygon2D.visible = false
	emit_signal("zone_hovered", zone_id, false)
