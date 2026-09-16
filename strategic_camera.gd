extends Camera2D

@export var background: Sprite2D
@export var max_zoom := 3.5   # tweak: how far the user can zoom IN

var dragging := false
var drag_anchor := Vector2.ZERO
var min_zoom := 0.1  # computed at runtime, this is just a fallback

func _ready():
	get_viewport().size_changed.connect(_update_limits)
	_update_limits()

func _update_limits():
	if background == null or background.texture == null:
		return

	var tex_size = background.texture.get_size() * background.scale
	var half_size = tex_size / 2.0
	var origin = background.global_position

	limit_left = int(origin.x - half_size.x)
	limit_top = int(origin.y - half_size.y)
	limit_right = int(origin.x + half_size.x)
	limit_bottom = int(origin.y + half_size.y)

	# Min zoom = the point where the visible viewport area exactly
	# fills the background. Can't zoom out past this or you'd see
	# empty space beyond the sprite on at least one axis.
	var viewport_size = get_viewport_rect().size
	var min_zoom_x = viewport_size.x / tex_size.x
	var min_zoom_y = viewport_size.y / tex_size.y
	min_zoom = max(min_zoom_x, min_zoom_y)

	# Re-clamp current zoom in case the new min is now stricter
	zoom.x = clamp(zoom.x, min_zoom, max_zoom)
	zoom.y = clamp(zoom.y, min_zoom, max_zoom)
	_resync_position()

func _unhandled_input(event):
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_MIDDLE:
			dragging = event.pressed
			if dragging:
				drag_anchor = get_global_mouse_position()
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_to_cursor(1.1)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_to_cursor(0.9)

	if event is InputEventMouseMotion and dragging:
		var now = get_global_mouse_position()
		var delta = drag_anchor - now
		position += delta
		_resync_position()

func zoom_to_cursor(factor):
	var before = get_global_mouse_position()
	var new_zoom = zoom * factor
	new_zoom.x = clamp(new_zoom.x, min_zoom, max_zoom)
	new_zoom.y = clamp(new_zoom.y, min_zoom, max_zoom)
	zoom = new_zoom
	force_update_scroll()          # <- apply zoom + limit clamping now
	var after = get_global_mouse_position()
	position += before - after
	_resync_position()         # <- apply the position correction too


func _resync_position():
	# Godot's limit_* clamping only affects the rendered transform, not
	# the `position` property itself — without this, position can drift
	# away from what's actually on screen once clamping kicks in.
	force_update_scroll()
	position = get_screen_center_position()
