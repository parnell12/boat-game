# OrderFactory.gd
class_name OrderFactory

static func move(pos: Vector2) -> FleetOrder:
	var o := FleetOrder.new()
	o.type = FleetOrder.OrderType.MOVE
	o.position = pos
	return o

#follow a defined route
static func patrol(center: Vector2, route: Array[Vector2] = []) -> FleetOrder:
	var o := FleetOrder.new()
	o.type = FleetOrder.OrderType.PATROL
	o.position = center
	o.extra_data["Patrol Route"] = route.duplicate()
	return o

#move at random in a region
static func roam(center: Vector2, area: Array[Vector2]) -> FleetOrder:
	var o := FleetOrder.new()
	o.type = FleetOrder.OrderType.ROAM
	o.position = center
	o.extra_data["Roam Area"] = area.duplicate()
	return o

#join up with another fleet
static func merge(target, function, distance) -> FleetOrder:
	var o := FleetOrder.new()
	o.type = FleetOrder.OrderType.MERGE
	o.target = target
	if distance == null:
		distance = 5
	o.extra_data = {"mergeFunction": function, "mergeDistance":distance}
	return o

#escort a friend
static func escort(target) -> FleetOrder:
	var o := FleetOrder.new()
	o.type = FleetOrder.OrderType.ESCORT
	o.target = target
	return o

#return to a port for repair
static func repair(potential_ports: Array) -> FleetOrder:
	var o := FleetOrder.new()
	o.type = FleetOrder.OrderType.REPAIR
	o.extra_data["potential_dockyards"] = potential_ports.duplicate()
	return o

#move to an enemy fleet and attack it
static func engage(target) -> FleetOrder:
	var o := FleetOrder.new()
	o.type = FleetOrder.OrderType.ENGAGE
	o.attackTarget = target
	return o

#stay stil
static func hold() -> FleetOrder:
	var o := FleetOrder.new()
	o.type = FleetOrder.OrderType.HOLD
	return o

#move to an enemy fleet (but do not attack automatically)
static func intercept(target):
	var o := FleetOrder.new()
	o.type = FleetOrder.OrderType.INTERCEPT
	o.attackTarget = target
	return o

#stay out of their attack range
static func shadow(target):
	var o := FleetOrder.new()
	o.type = FleetOrder.OrderType.SHADOW
	o.attackTarget = target
	return o

#cannot be overwritten - force return to nearest port
static func returnForRefuelling():
	pass
