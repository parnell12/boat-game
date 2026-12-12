extends Node2D

signal fleetCreated(Node2D)
signal fleetRemoved(Node2D)
signal fleetAltered(Node2D)

var fleets: Array[Node2D]
@export var milFleetTemplate: PackedScene
@export var aiMilFleetTemplate: PackedScene
@export var convoyTemplate: PackedScene

@export var potentialBattle: PackedScene

@export var player: Node
@export var AI: Node

var nation_naming = {
	1: {
		"light": "Flotilla",
		"heavy": "Squadron"
	},
	0: {
		"light": "Squadriglia",
		"heavy": "Gruppo"
	}
}
var team_designation_counters = {}   # team_id -> next index
var team_designation_pools = {}      # team_id -> Array of freed designations


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	pass # Replace with function body.


func transferShip(fromFleet: Node2D, toFleet:Node2D, ship:Ship) -> bool:
	fromFleet.removeShip(ship)
	toFleet.addShip(ship)
	if toFleet is mil_fleet:
		update_fleet_name(fromFleet)
		update_fleet_name(toFleet)
		fromFleet.fuel_consumption = calculate_fuel_consumption(fromFleet)
		toFleet.fuel_consumption = calculate_fuel_consumption(toFleet)
	return true
	
func createMilFleet(ships: Array, fleetPos: Vector2 ) ->mil_fleet:
	var newFleet
	if ships[0].team == 1:
		newFleet = milFleetTemplate.instantiate()
	else:
		newFleet = aiMilFleetTemplate.instantiate()
	for ship in ships:
		newFleet.addShip(ship)
		for fleet in fleets:
			if ship in fleet.shipsIncluded:
				fleet.shipsIncluded.erase(ship)
				if fleet.shipsIncluded.size() == 0:
					disbandFleet(fleet)
				break

	fleets.append(newFleet)
	newFleet.position = fleetPos
	newFleet.fleetSelected.connect(player.onFleetSelected)
	newFleet.engagingTarget.connect(start_battle)
	newFleet.team = ships[0].team
	newFleet.designation = assign_designation(ships[0].team)
	update_fleet_name(newFleet)
	newFleet.fuel_consumption = calculate_fuel_consumption(newFleet)
	var do_nothing_order = OrderFactory.hold()
	OrderDispatcher.dispatch(newFleet, do_nothing_order)
	add_child(newFleet)
	if newFleet.team == 0:
		newFleet.controller = AI
	else:
		newFleet.controller = player
	fleetCreated.emit(newFleet)
	return newFleet
	
func createConvoy(ships: Array, fleetPos:Vector2) -> supplyFleet:
	var newFleet = convoyTemplate.instantiate()
	for ship in ships:
		newFleet.addShip(ship)
		for fleet in fleets:
			if fleet.shipsIncluded.has(ship):
				fleet.removeShip(ship)
	fleets.append(newFleet)
	add_child(newFleet)
	newFleet.team = ships[0].team
	newFleet.position =fleetPos
	fleetCreated.emit(newFleet)
	return newFleet
	
func disbandFleet(fleet:Node2D):
	if fleet.shipsIncluded.size() == 0:
		if fleet is mil_fleet:
			fleet.set_selected(false)
			if fleet.team in team_designation_pools:
				team_designation_pools[fleet.team].append(fleet.designation)
		fleets.erase(fleet)
		fleet.queue_free()
		fleetRemoved.emit(fleet)


#battleManagement
	#potential conflicts can be either ambushes (enemy hasn't detected) or not
	#if the potential conflict is not an ambush:
		#slower fleets cannot refuse an engagement with faster fleets
		#the engager will have faster fleets in front if the enemy is refusing the engagement
	#the conflict object knows as follows: list of fleets (fleets), which team can engage (engager, int, -1 for both)
		#whether or not it is an ambush (ambusher, int, -1 for no, else the ambushing team), 
		#whether it has a linked ongoing conflict (every ongoing conflict has a linked potential conflict with any others waiting around the outskirts
var potentialConflicts = [] 
var ongoingConflicts = [] 

func merge_fleets(from_fleet, to_fleet):
	while from_fleet.shipsIncluded.size()>0:
		transferShip(from_fleet, to_fleet, from_fleet.shipsIncluded[0])
	disbandFleet(from_fleet)
	if to_fleet is mil_fleet:
		update_fleet_name(to_fleet)
	
func start_battle(initiating_fleet, target_fleet):
	if initiating_fleet is String:
		initiating_fleet = instance_from_id(int(initiating_fleet))
	if target_fleet is String:
		target_fleet = instance_from_id(int(target_fleet))
	var battle_fleets = []
	for fleet in fleets:
		if (fleet.global_position-initiating_fleet.global_position).length()<25 or (fleet.global_position-target_fleet.global_position).length()<25:
			battle_fleets.append(fleet) 
	var scene_manager = get_tree().get_root().get_node("scene_manager")
	if scene_manager:
		# Call load_battle and pass relevant data if needed
		scene_manager.loadBattle(fleets, "standard")
	else:
		push_warning("SceneManager node not found in tree!")


#naming 

func get_designation_from_index(i: int) -> String:
	var letter_index = i % 26
	var cycle = i / 26
	var letter = char("A".unicode_at(0) + letter_index)
	if cycle == 0:
		return letter
	return "%s%d" % [letter, cycle]

func get_fleet_type_base(fleet) -> String:
	for ship in fleet.shipsIncluded:
		if ship.shipClass != "DD" and ship.shipClass != "CL":
			return "heavy"
	return "light"
	
func get_team_fleet_type(fleet) -> String:
	var base = get_fleet_type_base(fleet)

	if fleet.team in nation_naming:
		return nation_naming[fleet.team][base]

	# fallback if nation not defined
	return base.capitalize()

		
func update_fleet_name(fleet):
	var type_name = get_team_fleet_type(fleet)
	fleet.name = "%s %s" % [type_name, fleet.designation]

func assign_designation(team: int) -> String:
	# Ensure team structures exist
	if not team in team_designation_counters:
		team_designation_counters[team] = 0
	if not team in team_designation_pools:
		team_designation_pools[team] = []

	# Reuse from pool if available
	if team_designation_pools[team].size() > 0:
		return team_designation_pools[team].pop_back()

	# Otherwise generate a new one
	var idx = team_designation_counters[team]
	team_designation_counters[team] += 1
	return get_designation_from_index(idx)

func calculate_fuel_consumption(fleet) -> float:
	var SHIP_FUEL_DATA = {
	"BB": { "eff": 4.0 },
	"CV": { "eff": 3.5 },
	"CA": { "eff": 2.0 },
	"CL": { "eff": 1.5 },
	"DD": { "eff": 1.0 },
	"SS": { "eff": 0.8}
	}
	var consumption = 0.0
	for ship in fleet.shipsIncluded:
		consumption += SHIP_FUEL_DATA[ship.shipClass]["eff"]
	return consumption
