class_name BattleStartManager extends Node

@onready var strategicMap = get_tree().root.find_child("StrategicScreen",true,false) # to return back to the strat map later

#for calculating the types and positions of ships based on the fleet 
var _battle_instance: Node = null
var _battle_ready: bool = false
var _fleets: Array = []
var _preloaded_ships: Array = []
@export var battleStartUI:PackedScene
var startScreen

const battleScenePath = "res://BattleScene.tscn"

func _process(_delta):
	#var memory_usage = OS.get_static_memory_usage()
	#print(memory_usage)
	pass


func loadBattle(fleets: Array, _battleMap):
	print("started loading", Time.get_ticks_msec())
	startScreen = battleStartUI.instantiate()
	startScreen.setup(fleets)
	print("screen set up", Time.get_ticks_msec())
	startScreen.StartBattleButton.pressed.connect(startBattle)
	startScreen.autoResolveButton.pressed.connect(autoresolveBattle)
	get_tree().root.get_node("StrategicScreen").get_node("StratCamera/UILayer").add_child(startScreen)
	print("screen added", Time.get_ticks_msec())
	await get_tree().process_frame
	print("Loading battle in background...", Time.get_ticks_msec())
	_fleets = fleets
	
	var progress: Array[float] = [0.0]
	while true:
		var status = ResourceLoader.load_threaded_get_status(battleScenePath, progress)

		if status == ResourceLoader.THREAD_LOAD_LOADED:
			break

		elif status == ResourceLoader.THREAD_LOAD_FAILED:
			push_error("Failed to load battle scene: %s" % battleScenePath)
			return null

		# Yield briefly so the engine can continue running
		await get_tree().process_frame
		
	var battle_scene = ResourceLoader.load_threaded_get(battleScenePath)
	_battle_instance = battle_scene.instantiate()
	# Add battle scene to tree but keep it paused
	_battle_instance.process_mode = Node.PROCESS_MODE_DISABLED
	_battle_instance.set_process(false)
	_battle_instance.set_physics_process(false)
	
	# Preload fleets into the battle scene
	_preloaded_ships.clear()
	var i = 0
	for fleet in fleets:
		var fleetpos = i * 10000 * Vector2(1, 1)
		var positions = position_fleet(fleet.shipsIncluded, fleetpos, Vector2(1, 1))
		for ship in fleet.shipsIncluded:
			_battle_instance.add_child(ship)
			ship.position = positions[ship].position
			ship.rotation = positions[ship].rotation
			_preloaded_ships.append(ship)
		i += 1
	
	await get_tree().process_frame
	
	_battle_ready = true
	
	# At this point, everything is in the tree and initialized,
	# but processing is disabled until the player clicks.

func startBattle():
	if not _battle_ready:
		print("Battle not ready yet!")
		return
	get_tree().paused = false
	# Switch current scene
	strategicMap.queue_free()
	_battle_instance.process_mode = Node.PROCESS_MODE_PAUSABLE
	_battle_instance.set_process(true)
	_battle_instance.set_physics_process(true)
	get_tree().root.add_child(_battle_instance)
	get_tree().current_scene = _battle_instance
	await get_tree().process_frame
	_battle_instance.setup(_preloaded_ships)
	get_tree().paused = false
	# Enable processing now that the player has clicked

func autoresolveBattle():
	print("Here")
	startScreen.queue_free()
	print(Autoresolver.simulate_battle(_fleets).sim_fleets)
	
func fleeBattle():
	get_tree().paused = false
	pass
	#move the faster ship a distance away 

func position_fleet(fleet: Array, origin: Vector2, travel_dir: Vector2, spacing: float = 200.0) -> Dictionary:
	var positions := {}
	
	# Normalize travel direction and get angle
	var dir := travel_dir.normalized()
	var angle := dir.angle()-PI/2
	
	# Separate ships by type
	var carriers := []
	var battleships := []
	var cruisers := []
	var destroyers := []
	
	for ship in fleet:
		match ship.shipClass:
			"CV":
				carriers.append(ship)
			"BB":
				battleships.append(ship)
			"CA", "CL":
				cruisers.append(ship)
			"DD":
				destroyers.append(ship)
			_:
				cruisers.append(ship)
	
	# Helper to rotate local offsets into world space
	var place = func(ship: Node2D, local_offset: Vector2):
		var rotated := local_offset.rotated(angle)
		positions[ship] = {
			"position": origin + rotated,
			"rotation": angle
		}
	
	# Carriers in the center (line abreast)
	for i in carriers.size():
		var offset := Vector2((i - (carriers.size()-1)/2.0) * spacing, 0)
		place.call(carriers[i], offset)
	
	# Battleships behind carriers (relative to travel direction)
	for i in battleships.size():
		var offset := Vector2((i - (battleships.size()-1)/2.0) * spacing, spacing)
		place.call(battleships[i], offset)
	
	# Cruisers in a protective arc ahead
	for i in cruisers.size():
		var arc_angle := deg_to_rad(-45 + (90.0/(max(1, cruisers.size()-1))) * i)
		var offset := Vector2(cos(arc_angle), sin(arc_angle)) * (spacing * 2)
		# Arc is placed forward relative to travel direction
		offset.y -= spacing * 2
		place.call(cruisers[i], offset)
	
	# Destroyers in a circular screen
	for i in destroyers.size():
		var ring_angle := (TAU / destroyers.size()) * i
		var offset := Vector2(cos(ring_angle), sin(ring_angle)) * (spacing * 3)
		place.call(destroyers[i], offset)
	
	return positions

func _ready() -> void:
	if get_tree().root.find_child("FleetManager",true,false) == null:
		return
	ResourceLoader.load_threaded_request(battleScenePath)
	get_tree().root.find_child("tempbattlescene",true,false).pressed.connect(loadBattleTemp)

func loadBattleTemp():
	loadBattle(get_tree().root.find_child("FleetManager",true,false).fleets,null)
