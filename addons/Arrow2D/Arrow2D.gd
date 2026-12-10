@tool
extends Node2D

@export var target: Vector2  : set = set_target

var cached_target
var cached_pos

@export var width: int = 4 : set =  set_width

@export var start_offset :float = 0 : set =  set_start_offset
@export var end_offset :float = 0 : set =  set_end_offset
@export var side_offset  :float = 0 : set =  set_side_offset
@export var max_length:float = 0 : set =  set_max_length
@export var min_length :float = 0 : set =  set_min_length

@export var color: Color  : set = set_color

@export var editor_only: bool = false

func _ready():
	if is_visible():
		set_process(true)
	visible = false

func _draw():
	if not is_visible():
		return

	if target == null:
		return
	
	rotation = - get_parent().rotation
		
	if color == null:
		color = Color(1,1,1,1)
	
	var points = PackedVector2Array()
	var colors = PackedColorArray()
	
	var arrowvec: Vector2
	
	if max_length == 0:
		arrowvec = target - global_position
	else:
		arrowvec = (target - global_position).limit_length(max_length)
		
	var arrow_length = arrowvec.length()	
	if min_length != 0 and arrow_length < min_length and arrow_length != 0:
		arrowvec = arrowvec * (min_length / arrow_length)
		
	var sidedir = Vector2(arrowvec.y, -arrowvec.x).normalized()
	var sidevec = sidedir * width * 0.5
	var pointvec = arrowvec.normalized() * width
	
	var startoffset = arrowvec.normalized() * start_offset
	var endoffset = -arrowvec.normalized() * end_offset
	var sideoffset = sidedir * side_offset
	
	points.append(sideoffset + startoffset + sidevec)
	colors.append(color)
	points.append(sideoffset + endoffset + sidevec + arrowvec - pointvec)
	colors.append(color)
	points.append(sideoffset + endoffset + 2*sidevec + arrowvec - pointvec)
	colors.append(color)
	points.append(sideoffset + endoffset + arrowvec)
	colors.append(color)
	points.append(sideoffset + endoffset - 2*sidevec + arrowvec - pointvec)
	colors.append(color)
	points.append(sideoffset + endoffset - sidevec + arrowvec - pointvec)
	colors.append(color)
	points.append(sideoffset + startoffset - sidevec)
	colors.append(color)
	
	self.draw_polygon(points, colors)

func set_target(p_target):
	if p_target != cached_target:
		target = p_target
		cached_target = target
		queue_redraw()

func set_width(p_width):
	width = p_width
	queue_redraw()

func _process(delta):
	if global_position != cached_pos:
		cached_pos = global_position
		queue_redraw()

func is_visible():
	return not editor_only or get_tree().is_editor_hint()

func set_start_offset(value):
	start_offset = value
	queue_redraw()
	
func set_start_position(value):
	position = value
	queue_redraw()

func set_end_offset(value):
	end_offset = value
	queue_redraw()

func set_side_offset(value):
	side_offset = value
	queue_redraw()

func set_color(value):
	color = value
	queue_redraw()

func set_max_length(value):
	max_length = value
	queue_redraw()

func set_min_length(value):
	min_length = value
	queue_redraw()
