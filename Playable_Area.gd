extends Node

var playable_rect : Rect2 = Rect2()
var ui_nodes = []

func _ready():
	_recalculate()
	get_viewport().connect("size_changed", Callable(self, "_recalculate"))

func _recalculate():
	print("recalculate")
	var vp_rect = get_viewport().get_visible_rect() # full visible viewport
	var r = vp_rect
	var eps := 2.0
	# candidate margins (how much to shrink from each side)
	var left_margin := 0.0
	var right_margin := 0.0
	var top_margin := 0.0
	var bottom_margin := 0.0
	
	for ctrl in ui_nodes:
		if ctrl and ctrl is Control:
			print("mouse filter ", ctrl.mouse_filter)
			if ctrl.mouse_filter == 2: #if ignoring mouse
				print(ctrl)
				continue
			var g = ctrl.get_global_rect()
			# clip g to viewport so huge offscreen controls don't break logic
			g = _rect_intersection(g, vp_rect)
			if g.size == Vector2.ZERO:
				continue

			# detect left-edge panel: control touches or crosses viewport left edge
			if abs(g.position.x - vp_rect.position.x) <= eps:
				# consider it a left panel only if it spans a decent vertical portion
				if g.size.y >= vp_rect.size.y * 0.25:
					left_margin = max(left_margin, g.position.x + g.size.x - vp_rect.position.x)
			# detect right-edge panel
			if abs((g.position.x + g.size.x) - (vp_rect.position.x + vp_rect.size.x)) <= eps:
				if g.size.y >= vp_rect.size.y * 0.25:
					right_margin = max(right_margin, (vp_rect.position.x + vp_rect.size.x) - g.position.x)
			# detect top-edge panel
			if abs(g.position.y - vp_rect.position.y) <= eps:
				if g.size.x >= vp_rect.size.x * 0.25:
					top_margin = max(top_margin, g.position.y + g.size.y - vp_rect.position.y)
			# detect bottom-edge panel
			if abs((g.position.y + g.size.y) - (vp_rect.position.y + vp_rect.size.y)) <= eps:
				if g.size.x >= vp_rect.size.x * 0.25:
					bottom_margin = max(bottom_margin, (vp_rect.position.y + vp_rect.size.y) - g.position.y)

	# apply margins (clamp to avoid negative sizes)
	r.position.x += left_margin
	r.size.x = max(0.0, r.size.x - left_margin - right_margin)
	r.position.y += top_margin
	r.size.y = max(0.0, r.size.y - top_margin - bottom_margin)

	playable_rect = r

# helper: intersection of two Rect2s
func _rect_intersection(a: Rect2, b: Rect2) -> Rect2:
	var left = max(a.position.x, b.position.x)
	var top = max(a.position.y, b.position.y)
	var right = min(a.position.x + a.size.x, b.position.x + b.size.x)
	var bottom = min(a.position.y + a.size.y, b.position.y + b.size.y)
	if right <= left or bottom <= top:
		return Rect2()
	return Rect2(Vector2(left, top), Vector2(right - left, bottom - top))



func reset(UI_nodes):
	ui_nodes = UI_nodes
	_recalculate()
	 
