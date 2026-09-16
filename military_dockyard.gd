extends Node2D
class_name dockyard

#how it works:
#when fleets want to repair they reserve berths as needed. 
#when berths empty (when ship is at full hp) they check for anything in the queue and bring it inside the berth.
#when berths empty they also check if the fleet is done repariring all ships and if so, they tell the fleet it's done

var battlechunk # todo this will be to spawn the dockyard on the map
@export var team:int :
	get: return get_parent().team

@export var numBerths:int
var berths = [
]

var queued_ships = []
var incoming_ships = []
var fleets_in_port = []

func _enter_tree() -> void:
	add_to_group("dockyards")

func _ready():
	for i in range(numBerths):
		berths.append({ "occupied": false, "occupied_by": null, "reserved_by": null })

func _process(_delta: float) -> void:			
	for berth in berths:
		if berth.occupied:
			berth.occupied_by.hp+=0.1
			if berth.occupied_by.hp == berth.occupied_by.maxHP:
				empty_berth(berth)
		
func empty_berth(berth, repair_complete = true):
	var ship = berth.occupied_by
	berth.occupied = false
	berth.occupied_by = null
	if queued_ships.size()>0:
		berth_ship( berth,queued_ships[0])
	if repair_complete: #this means the berth is ejecting the fleet, rather than the ship trying to eject itself
		for fleet_ship in ship.fleet.shipsIncluded:
			if (fleet_ship in berths.map(func(element): return element.occupied_by) or fleet_ship in queued_ships):
				return
		ship.fleet.on_repair_complete()
	
func get_free_berth_index() -> int:
	for i in berths.size():
		if berths[i]["occupied"] == false and berths[i]["reserved_by"] == null:
			return i
	return -1

func reserve_berth(ship) -> int:
	for i in berths.size():
		var b = berths[i]
		if b["occupied"] == false and b["reserved_by"] == null:
			b["reserved_by"] = ship
			incoming_ships.append(ship)
			return i
	return -1

func berth_ship(berth, ship):
	berth["reserved_by"] = null
	berth["occupied"] = true
	berth["occupied_by"] = ship
	incoming_ships.erase(self)

func eject_fleet(fleet):
	fleets_in_port.erase(fleet)
	for berth in berths:
		if berth.occupied and berth.occupied_by.fleet == fleet:
			empty_berth(berth, false)
				
func admit_fleet(fleet):
	fleets_in_port.append(fleet)
