extends Node2D


@export var fleetsToSpawn: Array[fleet_res]
@export var convoys: Array
@export var italyConvoys: Array

@export var fleetManager: Node2D

# Called when the node enters the scene tree for the first time.

func _ready() -> void:
	for fleet in fleetsToSpawn:
		var ships =[]
		var spawnedShip
		ships.append(spawn(fleet.flagship))
		for ship in fleet.otherships:
			spawnedShip = spawn(ship)
			ships.append(spawnedShip)
			spawnedShip.hp = spawnedShip.maxHP/2.0 # temp
		if ships[0].team == 0:
			fleetManager.createMilFleet(ships, fleet.startingPos)
		else:
			fleetManager.createMilFleet(ships, fleet.startingPos)
	for fleet in convoys:
		var newFleet: Array[Node2D] = []
		for ship in fleet: 
			var newShip= ship.instantiate()
			newShip.supplyCapacity = 1000
			newShip.supplyCarried = 1000
			newShip.team = 1
			newShip.strat_setup()
			newFleet.append(newShip)
		if newFleet[0].team == 0:
			fleetManager.createConvoy(newFleet, Vector2(-18,-90))
		else: 
			fleetManager.createConvoy(newFleet, Vector2(510,328))
	for fleet in italyConvoys:
		var newFleet: Array[Node2D] = []
		for ship in fleet: 
			var newShip= ship.instantiate()
			newShip.supplyCapacity = 1000
			newShip.supplyCarried = 1000
			newShip.team = 0
			newShip.strat_setup()
			newFleet.append(newShip)
		fleetManager.createConvoy(newFleet, Vector2(200,200))

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(_delta: float) -> void:
	pass


func spawn(ship :ShipCharacteristics) -> Node2D:
	var shipbody = ship.body
	var newShip = spawnBody(shipbody)


	var unique_dict_guns = {}
	for r in ship.gunTurrets:
		for gun in r.guns:
			unique_dict_guns[gun] = true
	var unique_guns = unique_dict_guns.keys()
	for guntype in unique_guns:
		var nextGunControl = firing_solution_computer.new()
		nextGunControl.setup(guntype, guntype.shell)
		newShip.firing_solution_computers.append(nextGunControl)
	var gunTurrets = []
	for gunTurret in ship.gunTurrets:
		var newGun = spawnGun(gunTurret)
		newShip.add_child(newGun)
		newShip.guns.append(newGun)
		newGun.position += gunTurret.position
		gunTurrets.append(newGun)
		for control in newShip.firing_solution_computers:
			if control.gun_type == gunTurret.guns[0]:
				control.controlled_guns.append(newGun)


	var aaGuns = []
	var positions: Array = []
	if ship.aaguns.size()>1:
		var spacing = ship.body.length / (ship.aaguns.size() - 1)
		var start = Vector2(0,0) - Vector2(0,1) * (ship.body.length / 2.0)
		for i in range(ship.aaguns.size()):
			var pos = start + Vector2(0,1) * (i * spacing)
			positions.append(pos)
	else:
		positions = [Vector2(0,0)]
	for i in range(ship.aaguns.size()):
		var newAaGun = spawnAaGun(ship.aaguns[i])
		newAaGun.position += positions[i]
		aaGuns.append(newAaGun)
		newShip.add_child(newAaGun)
	for tube in ship.torpedoTubes:
		var newTube = spawnTorpedoTube(tube)
		newShip.add_child(newTube)
		newTube.rotation += deg_to_rad(tube.angle_deg)
		newTube.position += tube.position
	var flight_deck = newShip.get_node_or_null("FlightDeck")
	if flight_deck:
		var planeArrays: = []
		for squadron in ship.startingPlanes:
			planeArrays.append(squadron.planes.duplicate(true))
		flight_deck.squadron_plane_resources = planeArrays.duplicate()
	newShip.name= ship.name
	newShip.team = ship.team
	newShip.shipClass = ship.shipType
	#TODO setup_observation is currently just a default - add radars/sonars to the resource and use them here
	newShip.setup_observation()
	return newShip


func spawnBody(shipbody: ship_body_res) -> Node2D:
	var newShip = shipbody.template.instantiate()
	newShip.maxSpeed = shipbody.maxSpeed
	newShip.maxPower = shipbody.maxPower
	newShip.hull_drag_forward = shipbody.hull_drag_forward
	newShip.hull_drag_side = shipbody.hull_drag_side
	newShip.rudder_effectiveness = shipbody.rudder_effectiveness
	newShip.align_strength = shipbody.align_strength
	newShip.angular_damping_coeff = shipbody.angular_damping_coeff
	newShip.length = shipbody.length
	return newShip

func spawnGun(gunTurret: gun_turret_res) -> Node2D:
	var turret = gunTurret.template.instantiate()
	turret.max_rotation_deg = gunTurret.max_rotation
	turret.min_rotation_deg = gunTurret.min_rotation
	turret.rotationChangeSpeed = gunTurret.rotationChangeSpeed
	for gun in gunTurret.guns:
		var newGun = gun.template.instantiate()
		newGun.gun_name = gun.resource_path.get_file().trim_suffix('.tres')
		newGun.maxElevation = gun.maxElevation
		newGun.muzzleVelocity = gun.muzzleVeloity
		newGun.elevationChangeSpeed = gun.elevationSpeed
		newGun.loadTime = gun.loadTime
		newGun.shellScene = gun.shell.template
		newGun.powervalue = gun.powervalue
		newGun.shellRes = gun.shell
		turret.guns.append(newGun)
		turret.add_child(newGun)
	return turret

func spawnAaGun(gun: aa_gun_resource) -> Node2D:
	var newGun = gun.template.instantiate()
	newGun.max_range = gun.max_range
	newGun.min_damage = gun.damage
	newGun.max_damage = gun.damage
	newGun.fire_rate = gun.rate_of_fire
	newGun.base_accuracy = gun.accuracy
	newGun.med_accuracy_range  = gun.effective_range
	newGun.high_accuracy_range = gun.effective_range/2
	return newGun

func spawnTorpedoTube(tube: torpedo_tube_res) -> Node2D:
	var newTube = tube.template.instantiate()
	return newTube
