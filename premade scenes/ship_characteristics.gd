extends Resource
class_name ShipCharacteristics

@export var body: ship_body_res
@export var gunTurrets: Array[gun_turret_res]
@export var aaguns: Array[aa_gun_resource]
@export var torpedoTubes: Array[torpedo_tube_res]
@export var startingPlanes: Array[squadron_res]
@export var depthChargeLaunchers: Array[depthcharge_launcher_res]

@export var name: String
@export var shipType: String
@export var team: int
