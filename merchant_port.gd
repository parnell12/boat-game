extends Node2D
class_name Merchant_Port

@export var detection_capabilities := {
	"visual": 3.0,
	"radar": 0.0,
	"sonar": 0.0,
	"aerial": 0.0
}

enum {FREE, CONVOYS, NONE}
var shippingState = FREE
@export var team:int 	
#supply
#supply goes down each day by supply per day. supply is increase by merchant ships
#there are four supply states, which impact things. these are based on number of days supply available  
@export var supply: int 
@export var supply_per_tick: int
@export var supply_generation_per_tick: int
var transfer_rate: int =100

@export var numBerths:int
var berths: Array[Dictionary] #template:
var queued_ships = []

var convoys = false # true if convoys are required to or from this port
# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	$Sprite2D.material = $Sprite2D.material.duplicate()
	for berth in range(numBerths):
		berths.append({"ship": null, "occupied":false})
	await get_tree().process_frame
	var detectionManager = $"%DetectionManager"
	detectionManager.add_port(self)

func _enter_tree() -> void:
	add_to_group("supply ports")
# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(_delta: float) -> void:
	for berth in berths:
		if berth.occupied and (berth.ship == null or berth.ship.fleet == null or berth.ship.fleet.mission == null):
			print("Port corrupt: berth=", berth, " ship=", berth.ship, " ship.fleet=", berth.ship.fleet, " mission=", berth.ship.fleet.mission)
		if !berth.occupied:
			if queued_ships.size()>0:
				berth_ship(queued_ships[0], berth)
				queued_ships.pop_front()
		else:
			print(name, " berth ", berth.ship.name, " mission=", berth.ship.fleet.mission.type,
	" port_supply=", supply, " ship=", berth.ship.supplyCarried, "/", berth.ship.supplyCapacity)
			if berth.ship.fleet.mission.type == "resupply":
				supply -= transfer_rate
				berth.ship.supplyCarried = min(berth.ship.supplyCarried+transfer_rate, berth.ship.supplyCapacity)				
				if berth.ship.supplyCarried==berth.ship.supplyCapacity:
					empty_berth(berth)
			elif berth.ship.fleet.mission.type == "deliver":
				supply += transfer_rate
				berth.ship.supplyCarried = max(berth.ship.supplyCarried-transfer_rate,0)
				if berth.ship.supplyCarried==0:
					empty_berth(berth)
	supply-=supply_per_tick
	supply+=supply_generation_per_tick
	update_supply_visual()

func berth_ship(ship, berth):
	print("berth ", ship)
	berth.occupied = true
	berth.ship = ship
	
func empty_berth(berth):
	var ship = berth.ship
	print("emit ", ship)
	berth.occupied = false
	berth.ship = null
	for fleet_ship in ship.fleet.shipsIncluded:
		if (fleet_ship in berths.map(func(element): return element.ship) or fleet_ship in queued_ships):
			return
	ship.fleet.queued_at = null
	ship.fleet.mission = null
	
func update_supply_visual():
	var sprite := $Sprite2D
	var mat = sprite.material
	var debug_label := $DebugLabel

	var net := supply_generation_per_tick - supply_per_tick
	var max_time := 2000.0  # designer-tunable

	var ratio := 1.0
	var ticks_until_empty := INF

	if net < 0.0:
		ticks_until_empty = supply / -net
		ratio = clamp(ticks_until_empty / max_time, 0.0, 1.0)
	else:
		ratio = 1.0

	# Colour: green = plenty of time, red = nearly empty
	var color := Color.GREEN.lerp(Color.RED, 1.0 - ratio)
	mat.set("shader_parameter/full_color", color)
	mat.set("shader_parameter/fill_amount", ratio)

	# --- DEBUG LABEL ---
	debug_label.text = (
		"""Supply: %.1f\n
		Gen/tick: %.2f\n
		Use/tick: %.2f\n
		Net: %.2f\n
		Ticks until empty: %s"""
		) % [
		supply,
		supply_generation_per_tick,
		supply_per_tick,
		net,
		( str("%.1f" % ticks_until_empty) if net < 0.0 else "∞")
	]

func set_team(new_team: int) -> void:
	team = new_team
	WorldState.set_fact("port.%s.team" % name, new_team)
