extends Control

var ignoreList = [] # ships to ignore when deciding on macro actions - can still fire at them
@export var fleetCommander: NodePath
@export var shipCaptain: Node
@export var ship: Node2D
var threatMap
var plus20ThreatMap: Dictionary
var plus20Pos: Dictionary
var plus20OutgoingThreatMap: Dictionary

# Called when the node enters the scene tree for the first time.
func _ready() -> void:

	pass # Replace with function body.

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	threatMap = get_node(fleetCommander).threatMap
	plus20ThreatMap = get_node(fleetCommander).plus20ThreatMap
	
	plus20OutgoingThreatMap = produceOutgoingThreatMap(get_node(fleetCommander).enemyNodes)
	
	var bestTargetSquare = plus20OutgoingThreatMap.keys().pick_random()
	for centre in plus20OutgoingThreatMap.keys():
		if (centre-position).length_squared()>(2000*2000):
			continue
		else:
			if plus20OutgoingThreatMap[centre]-plus20ThreatMap[centre]>plus20OutgoingThreatMap[bestTargetSquare]-plus20ThreatMap[bestTargetSquare]:
				bestTargetSquare = centre
	ship.target = bestTargetSquare
	queue_redraw()

func produceOutgoingThreatMap(enemyShips) -> Dictionary:
	#start with a version of the map divided into squares
	#this version of the map only takes the region which actually has ships in it
	#for each ship, 
		#for each square
			#add its 'threat' to the 'threat' value
	var threat = compute_outgoing_threat(get_node(fleetCommander).posMap,enemyShips)
			
	return threat
	
func compute_outgoing_threat(grid_dict: Dictionary, enemyShips: Array) -> Dictionary:
	var result := {}
	
	# Loop over grid squares
	for centre in grid_dict.keys():
		if (centre-position).length_squared()>(400000000):
			continue
		else:
			#TODO replace with calculating preferred target
			var closestShip = enemyShips[0]
			for enemyShip in enemyShips:
				if (enemyShip.position-centre).length_squared() < (closestShip.position-centre).length_squared():
					closestShip = enemyShip
			result[centre] = plateau_then_falloff(shipCaptain.idealRange,ship.maxRange,(closestShip.position-centre).length())
	
	return result
	
func plateau_then_falloff(ideal_value: float, max_value: float, x: float) -> float:
	# Safety checks
	if max_value <= 0 or ideal_value <= 0 or ideal_value >= max_value:
		return 0.0
	
	if x <= ideal_value:
		return 1.0
	elif x < max_value:
		# Falloff: map x from [ideal_value, max_value] to [1.0, 0.0]
		return 1.0 - ((x - ideal_value) / (max_value - ideal_value))
	else:
		return 0.0
		
func draw_coloured_square(pos: Vector2, value: float) -> void:
	var side := 50.0
	var half := side / 2.0
	# Clamp value between -1 and 1 for colour mapping
	var t = clamp((value + 2.0) / 2.0, 0.0, 1.0)
	# Interpolate from green (-1) to red (1)
	var colour := Color(1, 0, 0).lerp(Color(0, 1, 0), t)
	# Draw square centred on pos
	draw_rect(
		Rect2(pos.x - half - global_position.x, pos.y - half - global_position.y, side, side),
		colour,
		true
	)

func _draw():
	'''
	rotation = -get_parent().rotation
	if plus20OutgoingThreatMap.keys().size()<1:
		return
	for centre in plus20OutgoingThreatMap.keys():
		#print(plus20OutgoingThreatMap[centre]-plus20ThreatMap[centre]) 
		draw_coloured_square(centre,plus20OutgoingThreatMap[centre] -plus20ThreatMap[centre]) 
	'''
