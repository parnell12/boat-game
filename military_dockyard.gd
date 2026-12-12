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


@export var flag_box: ScrollContainer
@export var flag_button_scene: PackedScene

signal fleet_flag_clicked(fleet)

var flag_list: HBoxContainer
var flag_buttons := {}   # fleet -> Button/TextureButton

func _enter_tree() -> void:
	add_to_group("dockyards")

func _ready():
	for i in range(numBerths):
		berths.append({ "occupied": false, "occupied_by": null, "reserved_by": null })

	if flag_box:
		flag_list = flag_box.get_node_or_null("FlagList")
		if flag_list == null:
			flag_list = HBoxContainer.new()
			flag_list.name = "FlagList"
			flag_box.add_child(flag_list)
		flag_box.visible = false

func _process(delta):
	for berth in berths:
		if berth.occupied:
			var ship = berth.occupied_by
			if not is_instance_valid(ship):
				empty_berth(berth, false)   # ship was lost
				continue
			ship.hp = min(ship.hp + 0.1 * delta, ship.maxHP)
			if ship.hp >= ship.maxHP:
				empty_berth(berth)
		
func empty_berth(berth, repair_complete = true):
	var ship = berth.occupied_by
	berth.occupied = false
	berth.occupied_by = null
	if queued_ships.size()>0:
		berth_ship(berth, queued_ships.pop_front())
	if repair_complete && (ship.fleet.inPort == self): #this means the berth is ejecting the fleet, rather than the ship trying to eject itself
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
	incoming_ships.erase(ship)

func eject_fleet(fleet):
	fleets_in_port.erase(fleet)
	_remove_flag_for_fleet(fleet)
	for berth in berths:
		if berth.occupied and berth.occupied_by.fleet == fleet:
			empty_berth(berth, false)
				
func admit_fleet(fleet):
	fleets_in_port.append(fleet)
	_add_flag_for_fleet(fleet)

# --- Flags ---

func _add_flag_for_fleet(fleet) -> void:
	if not flag_box or flag_buttons.has(fleet):
		return
	var btn: BaseButton
	if flag_button_scene:
		btn = flag_button_scene.instantiate()
	else:
		btn = Button.new()
	if btn is Button:
		btn.text = fleet.name
	btn.tooltip_text = fleet.name
	btn.pressed.connect(_on_flag_pressed.bind(fleet))
	flag_list.add_child(btn)
	flag_buttons[fleet] = btn
	flag_box.visible = true

func _remove_flag_for_fleet(fleet) -> void:
	if flag_buttons.has(fleet):
		flag_buttons[fleet].queue_free()
		flag_buttons.erase(fleet)
	if flag_box:
		flag_box.visible = fleets_in_port.size() > 0

func _on_flag_pressed(fleet) -> void:
	if not is_instance_valid(fleet) or not fleet in fleets_in_port:
		return
	fleet_flag_clicked.emit(fleet)
	fleet.set_selected(true)

# Called when a fleet's repair order is dropped or replaced.
func cancel_fleet(fleet) -> void:
	var fleet_ships = fleet.shipsIncluded
	for ship in fleet_ships:
		queued_ships.erase(ship)
		incoming_ships.erase(ship)
	for berth in berths:
		if berth["reserved_by"] in fleet_ships:
			berth["reserved_by"] = null
	# ships already berthed (including queued ships that got a berth
	# while the fleet was still travelling)
	for berth in berths:
		if berth.occupied and berth.occupied_by in fleet_ships:
			empty_berth(berth, false)
