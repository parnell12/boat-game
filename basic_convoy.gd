extends basic_fleet
class_name supplyFleet


var supplyCarried: int = 0
var supplyCapacity:int = 0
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

func set_destination() -> bool:
	if queued_at != null:
		return false
	if mission == null or mission.type == "idle":
		return false
	if (global_position - mission.port.global_position).length()<4:
		if mission.type == "deliver":
			if supplyCarried>0:
				#join the queue for a berth in the port -> port node will handle emptying
				mission.port.queued_ships.append_array(shipsIncluded)
				queued_at = mission.port
			else:
				#mission = null
				#TODO request new mission
				pass
		elif mission.type == "resupply":
			if supplyCarried<supplyCapacity:
				mission.port.queued_ships.append_array(shipsIncluded)
				queued_at = mission.port
			else: 
				#mission = null
				#TODO request new mission
				pass
	#TODO can rework below for efficiency - just call it when you get a mission 
	
	else:
		if navigation_agent.target_position != mission.port.global_position:
			set_movement_target(mission.port.global_position)
			return true
	return false

func addShip(ship: Node2D):
	shipsIncluded.append(ship)
	supplyCapacity += ship.supplyCapacity
	supplyCarried += ship.supplyCarried
	ship.fleet = self
	
func removeShip(ship: Node2D):
	shipsIncluded.erase(ship)
	supplyCapacity -= ship.supplyCapacity
	supplyCarried -= ship.supplyCarried
	
func estimate_power():
	return 1
