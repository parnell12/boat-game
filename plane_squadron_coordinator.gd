extends Node
class_name plane_squadron_coordinator
#all planes are part of a squadron
signal state_changed

var states_stack = []
var planes: Array = [] 
var ground_targets: Array = []
var air_targets: Array = []
var move_target: Vector2

@onready var states_map = {
	'attack_run': $States/AttackRunState,
	'escort': $States/EscortingState,
	'CAP': $States/CAPState,
	'move': $States/MoveToState,
	'return': $States/ReturnToCarrierState
}

var current_state = null

func _ready():
	states_stack.push_front($States/CAPState)
	current_state = states_stack[0]
	_change_state('CAP')

func on_plane_destroyed(p):
	planes.erase(p)
	
func plane_reported_complete(mission: String, p:plane):
	current_state.plane_reported_complete(self, mission,p)

func _physics_process(delta: float) -> void:
	var state_name = current_state.update(self, delta)
	if state_name:
		_change_state(state_name) 

func _change_state(state_name):
	current_state.exit(self)
	print(state_name)
	if state_name == 'previous':
		states_stack.pop_front()
	elif state_name == 'move':
		states_stack.push_front(states_map[state_name])
	else:
		var new_state = states_map[state_name]
		states_stack[0] = new_state
	
	current_state = states_stack[0]
	
	if state_name != 'previous':
		current_state.enter(self)
	state_changed.emit(states_stack)  
	
func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		var selectedPlanes = planes.filter(func(element): return element.selected)
		if selectedPlanes.size()>0:
			var mouse_pos := get_viewport().get_camera_2d().get_global_mouse_position()
			var bodies_in_radius: Array = get_rigidbodies_in_radius(mouse_pos, 500.0)
			print("RigidBodies found:", bodies_in_radius)
			ground_targets = bodies_in_radius
			if bodies_in_radius.size()>0:
				_change_state('attack_run')
			else:
				move_target = mouse_pos
				_change_state('move')

func get_rigidbodies_in_radius(center: Vector2, radius: float) -> Array:
	var space_state = get_tree().root.world_2d.direct_space_state
	
	# Define a circular shape
	var circle_shape := CircleShape2D.new()
	circle_shape.radius = radius
		
	# Configure the query
	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = circle_shape
	query.collision_mask = 0xFFFFFFFF
	query.transform = Transform2D(0, center)
  # position the circle at the query center
	query.collide_with_bodies = true
	
	# Perform the query
	var results = space_state.intersect_shape(query, 100)  # up to 100 results
	var rigidbodies: Array = []
	
	for result in results:
		var collider = result.collider
		if collider is RigidBody2D:
			rigidbodies.append(collider)
	
	return rigidbodies
