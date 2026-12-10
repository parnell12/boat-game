extends basic_fleet
class_name supplyFleet


# supplyFleet
var supplyCarried: int:
	get:
		var total := 0
		for s in shipsIncluded:
			total += s.supplyCarried
		return total

var supplyCapacity: int:
	get:
		var total := 0
		for s in shipsIncluded:
			total += s.supplyCapacity
		return total
	
var merge_cooldown := 0.0
var split_cooldown := 0.0
var pending_merge_ticks := 0
var pending_split_ticks := 0
var mission = null : 
	get: return mission
	set(value): 
		mission = value 
	  # includes a 'type' and a 'port'
var queued_at = null # 

func process(delta):
	pass
	#print(name ,supplyCarried)

const ARRIVAL_RADIUS := 4.0

func set_destination() -> bool:
	if queued_at != null:
		return false
	if mission == null or mission.type == "idle":
		return false

	var port = mission.port
	if navigation_agent.target_position != port.global_position:
		set_movement_target(port.global_position)
		return true

	var arrived = global_position.distance_to(port.global_position) < ARRIVAL_RADIUS \
		or navigation_agent.is_navigation_finished()
	if not arrived:
		return false

	if mission.type == "deliver" and supplyCarried > 0:
		port.queued_ships.append_array(shipsIncluded)
		queued_at = port
	elif mission.type == "resupply" and supplyCarried < supplyCapacity:
		port.queued_ships.append_array(shipsIncluded)
		queued_at = port
	return false


func addShip(ship: Node2D):
	shipsIncluded.append(ship)
	ship.fleet = self

func removeShip(ship: Node2D):
	shipsIncluded.erase(ship)
	
func estimate_power():
	return 1
