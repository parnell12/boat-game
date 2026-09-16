extends Ship
class_name basicSupplyShip


var supplyCarried: int:
	get: return supplyCarried
	set(value): 
		if fleet != null:
			fleet.supplyCarried += value-supplyCarried
		supplyCarried = value
var supplyCapacity: int : 
	get: return supplyCapacity
	set(value): 
		if fleet != null:
			fleet.supplyCapcity += value-supplyCapacity
		supplyCapacity = value
# Called when the node enters the scene tree for the first time.

func strat_setup():
	maxSpeed = 6
	shipClass = "Supply"
