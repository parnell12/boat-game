extends Node


@export var FleetManager:Node2D
@export var DetectionManager:Node
var acceptable_threat_level = 0.4

# --- world scale ---
# 1 px = 2 km. All distance constants below are in px unless noted.
const KM_PER_PX := 2.0

# --- tweakable ---
# FIX: MAX_ENGAGE_DISTANCE, STRATEGIC_MERGE_DISTANCE, MAX_CHASE_DISTANCE were
# already consistent with px=2km (e.g. start_battle's 25px/50km trigger).
# MERGE_DISTANCE and ESCORT_RANGE were off by ~2 orders of magnitude
# (8000px = 16,000km "escort range" effectively meant "any distance").
# Values below are a reasonable starting point — retune by playtesting.
const MAX_ENGAGE_DISTANCE := 15.0          # px (~30km) — reinforcement gather radius
const INTERCEPT_LEAD_TIME := 60.0          # seconds to project positions for intercept
const ESCORT_RANGE := 150.0                # FIX: was 8000 — px (~300km) escort proximity
const MIN_FORCE_RATIO_TO_ATTACK := 1.2     # our effective power / enemy effective power to attack
const MIN_FORCE_RATIO_TO_DISENGAGE := 0.8  # below this we break off
const SUPPLY_THREAT_PRIORITY := 1.5        # multiplier to weight supply target value
const MERGE_DISTANCE := 40.0               # FIX: was 2000 — px (~80km) fleets must close to before merging
const MAX_FLEET_SIZE := 12                 # max ships in a fleet before splitting
const LOG_AI := false                       # enable debug printing
const MAX_CHASE_DISTANCE := 200            # px (~400km)
var TRY_ESCORT_STRENGTH = 6

# --- Fuel behavior tuning ---
const FUEL_COST_PER_DISTANCE := 0.05       # multiplied by fleet.fuel_consumption * distance(px) to estimate a trip's cost — CALIBRATE against your actual per-frame drain in mil_fleet._process
const FUEL_RESERVE_MARGIN := 200.0         # extra fuel buffer required beyond the round-trip estimate before committing to a sortie
const LOW_FUEL_RECALL_THRESHOLD := 1000.0  # team_fuel level at which offensive fleets get recalled to port
const CRITICAL_FUEL_THRESHOLD := 300.0     # below this, only escort/patrol-near-home is allowed, no new offensive orders at all

# --- Combat caution tuning ---
# 1.0 = no extra caution. Higher = AI demands a bigger power advantage before engaging.
# These stack multiplicatively with MIN_FORCE_RATIO_TO_ATTACK.
@export var CAPITAL_SHIP_CAUTION_MULTIPLIER := 1.3   # extra caution when enemy contact includes a BB/CV
@export var NIGHT_CAUTION_MULTIPLIER := 1.1          # extra caution at night — keep LOW/near-1.0 by default so the AI doesn't dodge the player's night advantage
@export var ENABLE_NIGHT_CAUTION := true             # master toggle; set false to make the AI time-of-day-blind entirely

# --- Day/night hook ---
# Optional reference to whatever tracks time-of-day in your game (autoload, scene node,
# whatever). Must expose a method `is_night() -> bool`. If unset, the AI treats it as
# always day and NIGHT_CAUTION_MULTIPLIER never applies.
@export var DayNightManager: Node

#temp
const MIN_ESCORTS_PER_CAPITAL = 3
const IDEAL_TASK_FORCE_SIZE = 5
const SMALL_ENEMY_SIZE = 5
const LARGE_ENEMY_SIZE = 10
const SPLIT_THRESHOLD = 5
const MERGE_THRESHOLD = 10
const STRATEGIC_MERGE_DISTANCE = 50

# --- State inputs (set by external simulation each tick or when updated) ---
# FIX: malformed type annotation `Array =[]:` — was a parse error.
var seen_enemy_fleets: Array = []: # list of currently active Fleet observations (contacted, accurate)
	set(value):
		seen_enemy_fleets = value
		for fleet in value:
			recent_enemy_fleets[fleet.fleet_id] = fleet

var recent_enemy_fleets: Dictionary = {}   # list of recent datas on enemy fleets
var friendly_fleets: Array[Node2D] = []        # list of Fleets
var myPorts = []
var my_convoys = []

var timer = 0
var team =0
var team_fuel = 10000.0
var team_fuel_regen = 5.0

# enemyai.gd
var story_reserved_fleets: Dictionary = {}   # fleet -> event_id

func reserve_fleet(fleet: mil_fleet, event_id: String) -> void:
	story_reserved_fleets[fleet] = event_id

func release_fleet(fleet: mil_fleet) -> void:
	story_reserved_fleets.erase(fleet)

func _available_fleets() -> Array:
	if story_reserved_fleets.is_empty():
		return friendly_fleets
	return friendly_fleets.filter(func(f): return not story_reserved_fleets.has(f))

func _ready():
	for port in get_tree().get_nodes_in_group("dockyards"): # only military dockyards
		if port.team ==team:
			myPorts.append(port)

func _process(delta):
	if timer<recommended_think_interval():
		timer+=delta
		return
	else:
		seen_enemy_fleets = DetectionManager.intel_data[team].values()

		timer= 0
		think(delta)

# --- Signals ---
signal order_issued(fleet_id: String, order: Dictionary)
signal engagement_started(our_fleet_id: String, enemy_fleet_id: String)


func update_friendly_fleets(list_of_fleets: Array) -> void:
	if LOG_AI: print("Update friendly fleets: ", list_of_fleets.size())
	friendly_fleets = list_of_fleets.duplicate(true)

# --- Main tick: call once per AI decision update ---
func think(_delta: float) -> void:
	var old_data = []
	for id in recent_enemy_fleets.keys():
		var fleet = recent_enemy_fleets[id]
		if Time.get_ticks_msec() / 1000.0 - fleet.last_seen >30:
			old_data.append(id)
	for fleet in old_data:
		recent_enemy_fleets.erase(fleet)

	var can_go_offensive = _handle_fuel_state()   # NEW — fuel check runs first, always

	_handle_disengagements()
	_assign_escorts_to_supplies()                 # escort always allowed — never fuel-gated
	_manage_fleet_structure()
	if can_go_offensive:                          # NEW — skip offense entirely when critical
		_handle_seen_enemy_contacts()
		_plan_interdiction()
	_handle_idle_fleets()

	for fleet in friendly_fleets:
		if not fleet is supplyFleet and fleet.current_order:
			print(fleet, fleet.current_order.type)
# --- Core behaviours ---

# FIX: new — nothing previously used MIN_FORCE_RATIO_TO_DISENGAGE.
func _handle_disengagements() -> void:
	for f in friendly_fleets:
		if f is supplyFleet:
			continue
		if not f.current_order or f.current_order.type != FleetOrder.OrderType.ENGAGE:
			continue
		var enemy = f.current_order.attackTarget
		if enemy == null or not is_instance_valid(enemy):
			continue
		var enemy_power = max(enemy.power, 0.01)
		var our_power = f.estimate_power()
		if our_power / enemy_power < _required_disengage_ratio(enemy):   # CHANGED — situational
			if LOG_AI: print("Disengaging ", f.name, " — outmatched, breaking off")
			issue_shadow_order(f, enemy)
			
func _assign_escorts_to_supplies() -> void:
	for supply in friendly_fleets:
		if not supply is supplyFleet:
			continue

		# --- Step 0: Check if ANY fleet is already escorting this convoy ---
		var already_escorting := false
		for f in friendly_fleets:
			if f is mil_fleet and f.current_order and f.current_order.type == FleetOrder.OrderType.ESCORT:
				if f.current_order.target == supply:
					already_escorting = true
					break

		if already_escorting:
			if LOG_AI: print("Supply ", supply.name, " already has an escort assigned.")
			continue

		# ============================================================
		# PASS 1: Find a suitable escort fleet (small, idle, close)
		# ============================================================
		var escort_candidate : mil_fleet = null
		var best_score := 1e30
		var max_size := int(TRY_ESCORT_STRENGTH * 1.5)

		for f in friendly_fleets:
			if f == supply: continue
			if not f is mil_fleet: continue

			# Skip fleets already escorting anything
			if f.current_order and f.current_order.type == FleetOrder.OrderType.ESCORT:
				continue

			# Skip fleets in merge/engage
			if f.current_order and (f.current_order.type == FleetOrder.OrderType.MERGE or
									f.current_order.type == FleetOrder.OrderType.ENGAGE):
				continue

			# Skip fleets too large to be escorts
			if f.shipsIncluded.size() > max_size:
				continue

			var dist := supply.position.distance_to(f.position)
			if dist < best_score:
				best_score = dist
				escort_candidate = f

		# If a suitable escort exists, assign it
		if escort_candidate and best_score <= ESCORT_RANGE * 2:
			issue_escort_order(escort_candidate, [supply])
			if LOG_AI: print("Assign escort fleet ", escort_candidate.name, " to supply ", supply.name)
			continue

		# ============================================================
		# PASS 2: No suitable escort → find a donor fleet
		# ============================================================
		var donor : mil_fleet = null
		var donor_best_dist := 1e30

		for f in friendly_fleets:
			if f == supply: continue
			if not f is mil_fleet: continue

			if f.current_order and (f.current_order.type == FleetOrder.OrderType.MERGE or
									f.current_order.type == FleetOrder.OrderType.ENGAGE):
				continue

			if f.current_order and f.current_order.type == FleetOrder.OrderType.ESCORT:
				continue

			var dist := supply.position.distance_to(f.position)
			if dist < donor_best_dist:
				donor_best_dist = dist
				donor = f

		if donor == null:
			if LOG_AI: print("No donor fleet available for escort creation.")
			continue

		# ============================================================
		# PASS 3: Create escort detachment from donor
		# ============================================================
		var escort_fleet := _create_escort_detachment(donor, supply.position)
		if escort_fleet:
			issue_escort_order(escort_fleet, [supply])
			if LOG_AI: print("Created escort detachment ", escort_fleet.name, " for supply ", supply.name)

func _create_escort_detachment(donor: mil_fleet, spawn_pos: Vector2) -> mil_fleet:
	# NOTE: FleetManager.createMilFleet() already removes the chosen ships
	# from `donor` internally, so no manual cleanup is needed here.
	var desired = TRY_ESCORT_STRENGTH
	var chosen : Array = []

	var dds := []
	var cls := []
	var capitals := []

	for s in donor.shipsIncluded:
		match s.shipClass:
			"DD":
				dds.append(s)
			"CL":
				cls.append(s)
			_:
				capitals.append(s)

	for s in dds:
		if chosen.size() >= min(desired, 10):
			break
		chosen.append(s)

	if chosen.size() < desired:
		for s in cls:
			if chosen.size() >= desired:
				break
			chosen.append(s)

	var light_count := chosen.size()

	if light_count > 10:
		var extra_light := light_count - 10
		var capitals_needed := int(extra_light / 4)
		var max_capitals_allowed = desired - chosen.size()
		capitals_needed = min(capitals_needed, max_capitals_allowed)

		for i in range(capitals_needed):
			if capitals.is_empty():
				break
			chosen.append(capitals.pop_front())

	if chosen.size() < desired:
		for s in capitals:
			if chosen.size() >= desired:
				break
			chosen.append(s)

	if chosen.is_empty():
		if LOG_AI: print("No ships available for escort detachment from ", donor.name)
		return null

	var escort_fleet = FleetManager.createMilFleet(chosen, spawn_pos)
	return escort_fleet

func _manage_fleet_structure() -> void:
	_adjust_fleet_concentration()

func _adjust_fleet_concentration() -> void:
	var enemy_count = recent_enemy_fleets.size()
	var avg_enemy_power = 0
	for ef in recent_enemy_fleets.values():
		avg_enemy_power += ef.power
	if enemy_count > 0:
		avg_enemy_power /= enemy_count

	if enemy_count > SPLIT_THRESHOLD and avg_enemy_power < SMALL_ENEMY_SIZE:
		for fleet in friendly_fleets.duplicate(true):
			if fleet.shipsIncluded.size() > IDEAL_TASK_FORCE_SIZE:
				_split_fleet(fleet)

	elif enemy_count <= MERGE_THRESHOLD and avg_enemy_power > LARGE_ENEMY_SIZE:
		for i in range(friendly_fleets.size()):
			var a = friendly_fleets[i]
			if a is supplyFleet or !a.current_order or a.current_order.type == FleetOrder.OrderType.MERGE:
				continue
			for j in range(i + 1, friendly_fleets.size()):
				var b = friendly_fleets[j]
				if b is supplyFleet or !b.current_order or b.current_order.type == FleetOrder.OrderType.MERGE:
					continue
				if a.position.distance_to(b.position) < STRATEGIC_MERGE_DISTANCE:
					# FIX: previously built a FleetOrder and threw it away —
					# the merge never actually got dispatched.
					issue_merge_order(b, a)
					if LOG_AI: print("Ordering ", b.name, " to merge into ", a.name)
					break # b is committed to a merge now, stop matching it against others

func _handle_seen_enemy_contacts() -> void:
	for enemy in seen_enemy_fleets:
		if ThreatZoneManager.is_point_dangerous(enemy.position,acceptable_threat_level):
			continue
		for f in friendly_fleets:
			if f is supplyFleet:
				continue
			if f.current_order and (f.current_order.type == FleetOrder.OrderType.ESCORT or
									f.current_order.type == FleetOrder.OrderType.MERGE):
				continue
			var dist = f.position.distance_to(enemy.position)
			if dist > MAX_CHASE_DISTANCE:
				continue
			if not _can_afford_sortie(f, enemy.position):          # NEW — fuel gate
				if LOG_AI: print(f.name, " can't afford to chase ", enemy, " — insufficient fuel")
				continue
			var our_power =  f.estimate_power()
			var enemy_power = max(enemy.power, 0.01)
			var required_ratio = _required_attack_ratio(enemy)     # CHANGED — situational
			if our_power / enemy_power >= required_ratio:
				issue_engage_order(f, enemy)
			elif _has_nearby_reinforcements(f, enemy):
				var allies := _gather_reinforcements(f, enemy)
				for ally in allies:
					issue_intercept_order(ally, enemy)
				issue_intercept_order(f, enemy)
				if LOG_AI: print("Concentrating forces to attack enemy ")
			else:
				if _fleet_has_torpedo_actors(f):
					issue_engage_order(f, enemy)
				else:
					issue_shadow_order(f, enemy)
					if LOG_AI: print("Shadowing enemy ", " with fleet ", f.name)

func _plan_interdiction() -> void:
	for enemy in seen_enemy_fleets:
		if ThreatZoneManager.is_point_dangerous(enemy.position,acceptable_threat_level):
			continue
		if not enemy.is_supply:
			continue
		var predicted_pos := _predict_position(enemy, INTERCEPT_LEAD_TIME)
		var strike := _select_fast_strike_group(predicted_pos)
		if strike and _can_afford_sortie(strike, predicted_pos):   # NEW — fuel gate
			issue_intercept_order(strike, enemy)
			if LOG_AI: print("Dispatching strike group ", strike.name, " to intercept known supply ", enemy)

func _handle_idle_fleets() -> void:
	for f in friendly_fleets:
		if f is supplyFleet:
			continue
		if f.current_order == null:
			var patrol_point := _choose_patrol_point_for_fleet(f)
			issue_patrol_order(f,patrol_point)
			if LOG_AI: print("Patrol assigned to fleet ", f.name)

func _average_ship_speed(fleet: Node2D) -> float:
	if fleet.shipsIncluded.size()==0:
		return fleet.speed
	var s := 0.0
	for ship in fleet.shipsIncluded:
		s += ship.maxSpeed
	return s / fleet.shipsIncluded.size()

func _has_nearby_reinforcements(fleet: Node2D, enemy) -> bool:
	for f in friendly_fleets:
		if f == fleet: continue
		if f.position.distance_to(enemy.position) < MAX_ENGAGE_DISTANCE:
			if not f is supplyFleet:
				return true
	return false

func _gather_reinforcements(fleet: Node2D, enemy) -> Array:
	var allies := []
	for f in friendly_fleets:
		if f == fleet: continue
		if f.position.distance_to(enemy.position) < MAX_ENGAGE_DISTANCE and not f is supplyFleet:
			allies.append(f)
		if allies.size() >= 3:
			break
	return allies

func _fleet_has_torpedo_actors(fleet: Node2D) -> bool:
	for ship in fleet.shipsIncluded:
		if ship.torpedo_weight > 0.5:
			return true
	return false

func _predict_position(fleet, lead_time: float) -> Vector2:
	# FIX: was typed as RefCounted, which the actual intel-contact object
	# (from DetectionManager.intel_data) may not be — dropped the type hint
	# to avoid a static-typing mismatch error. Re-add the real contact type
	# if you have one (e.g. EnemyContact) instead of leaving it untyped.
	return fleet.position + (fleet.speed*fleet.heading * lead_time)

func _select_fast_strike_group(target_pos: Vector2) -> Node2D:
	var best = null
	var best_score := 1e30
	for f in friendly_fleets:
		if f is supplyFleet: continue
		# FIX: don't hijack escorting/merging/engaging fleets for a raid.
		if f.current_order and f.current_order.type in [
			FleetOrder.OrderType.ESCORT,
			FleetOrder.OrderType.MERGE,
			FleetOrder.OrderType.ENGAGE]:
			continue
		var avg_speed := _average_ship_speed(f)
		var time_to = target_pos.distance_to(f.position) / max(avg_speed, 0.1)
		var score = time_to + f.shipsIncluded.size() * 0.2
		if score < best_score:
			best_score = score
			best = f
	return best

func _choose_patrol_point_for_fleet(fleet: Node2D) -> Vector2:
	if recent_enemy_fleets.size() > 0:
		var best = null
		var best_val := -1.0
		for e in recent_enemy_fleets.values():
			var val = e.power
			if e.get("is_supply"):
				val *= SUPPLY_THREAT_PRIORITY
			if val > best_val:
				best_val = val
				best = e
		if best:
			return best.last_confirmed_position
	return fleet.position + Vector2(0, 0)

func _split_fleet(fleet: Node2D) -> void:
	# NOTE: FleetManager.createMilFleet() removes the transferred ships from
	# `fleet` internally, so no manual cleanup needed here.
	var half = fleet.shipsIncluded.size() / 2
	var new_ships = fleet.shipsIncluded.slice(half, fleet.shipsIncluded.size())
	if LOG_AI: print("Created fleet ", " size=", new_ships.size())
	var new_fleet = FleetManager.createMilFleet(new_ships, fleet.position )
	if LOG_AI: print("Split fleet ", fleet.name, " created ", new_fleet.name)

func transfer_ship(ship: Node2D, from_fleet_id: String, to_fleet_id: String) -> bool:
	var from_f := _find_fleet_by_id(from_fleet_id)
	var to_f := _find_fleet_by_id(to_fleet_id)
	if from_f == null or to_f == null: # FIX: was calling .name on a possibly-null result
		if LOG_AI: print("transfer_ship failed: fleet not found (from=", from_fleet_id, " to=", to_fleet_id, ")")
		return false
	if LOG_AI: print("Transferred ship ", ship.name, " from ", from_f.name, " to ", to_f.name)
	return FleetManager.transferShip(from_f, to_f, ship)

func _find_fleet_by_id(id: String) -> Node2D:
	for f in friendly_fleets:
		if f.name == id:
			return f
	return null

func debug_print_fleets() -> void:
	for f in friendly_fleets:
		# FIX: `f.orders` doesn't exist elsewhere in the codebase — the
		# actual field is `current_order`.
		print("--- Fleet ", f, " pos=", f.position, " ships=", f.shipsIncluded.size(), " order=", f.current_order)

func recommended_think_interval() -> float:
	return 5.0

func add_fleet(fleet):
	if fleet.team == team:
		friendly_fleets.append(fleet)

# enemyai.gd
func remove_fleet(fleet):
	if fleet.team == team:
		friendly_fleets.erase(fleet)
		story_reserved_fleets.erase(fleet)

func issue_move_order(fleet: mil_fleet, pos: Vector2, delayed := false):
	OrderDispatcher.dispatch(fleet, OrderFactory.move(pos), delayed)

func issue_patrol_order(fleet: mil_fleet, center: Vector2, route: Array[Vector2] = [], delayed := false):
	OrderDispatcher.dispatch(fleet, OrderFactory.patrol(center, route), delayed)

func issue_roam_order(fleet: mil_fleet, center: Vector2, area: Array[Vector2], delayed := false):
	OrderDispatcher.dispatch(fleet, OrderFactory.roam(center, area), delayed)

func issue_merge_order(fleet: mil_fleet, target, delayed := false):
	# FIX: use FleetManager's correct, tested merge_fleets (which disbands
	# the donor) instead of the local, incomplete _merge_fleets.
	OrderDispatcher.dispatch(fleet, OrderFactory.merge(target, FleetManager.merge_fleets, MERGE_DISTANCE), delayed)

func issue_repair_order(fleet: mil_fleet, potential_ports := [], delayed := false):
	if potential_ports.is_empty():
		potential_ports = myPorts
	OrderDispatcher.dispatch(fleet, OrderFactory.repair(potential_ports), delayed)

func issue_escort_order(fleet: mil_fleet, potential_targets := [], delayed := false):
	if potential_targets.is_empty():
		potential_targets = my_convoys
	var target = potential_targets.pick_random()
	OrderDispatcher.dispatch(fleet, OrderFactory.escort(target), delayed)

func issue_engage_order(fleet: mil_fleet, target, delayed := false):
	OrderDispatcher.dispatch(fleet, OrderFactory.engage(target), delayed)
	engagement_started.emit(fleet.name, str(target.get("fleet_id")) if target.get("fleet_id") else target.name)

func issue_intercept_order(fleet: mil_fleet, target, delayed := false):
	OrderDispatcher.dispatch(fleet, OrderFactory.intercept(target), delayed)

func issue_shadow_order(fleet: mil_fleet, target, delayed := false):
	OrderDispatcher.dispatch(fleet, OrderFactory.shadow(target), delayed)
	
func _estimate_fuel_cost(fleet: mil_fleet, target_pos: Vector2) -> float:
	var distance = fleet.position.distance_to(target_pos)
	return distance * fleet.fuel_consumption * FUEL_COST_PER_DISTANCE

func _nearest_port_distance(from_pos: Vector2) -> float:
	if myPorts.is_empty():
		return 0.0
	var best := 1e30
	for port in myPorts:
		var d = from_pos.distance_to(port.position)
		if d < best:
			best = d
	return best

# Can we afford to go there AND get back home with a safety margin?
func _can_afford_sortie(fleet: mil_fleet, target_pos: Vector2) -> bool:
	var out_cost = _estimate_fuel_cost(fleet, target_pos)
	var home_dist = _nearest_port_distance(target_pos)
	var return_cost = home_dist * fleet.fuel_consumption * FUEL_COST_PER_DISTANCE
	return team_fuel >= (out_cost + return_cost + FUEL_RESERVE_MARGIN)

# Called first in think(). Recalls offensive fleets home when fuel runs low,
# and reports whether new offensive commitments are allowed this tick.
func _handle_fuel_state() -> bool:
	if team_fuel <= LOW_FUEL_RECALL_THRESHOLD:
		for f in friendly_fleets:
			if f is supplyFleet:
				continue
			if f.current_order and f.current_order.type in [
				FleetOrder.OrderType.ENGAGE,
				FleetOrder.OrderType.INTERCEPT,
				FleetOrder.OrderType.SHADOW]:
				if LOG_AI: print(f.name, " recalled to port — fuel low (", team_fuel, ")")
				issue_repair_order(f)

	return team_fuel > CRITICAL_FUEL_THRESHOLD  # false = "don't issue new offensive orders this tick"
	
func _enemy_has_capital_ships(enemy) -> bool:
	# enemy is an IntelContact — use ship_intel.max as "any realistic chance they have one",
	# since capital ships are the highest-consequence thing to be wrong about.
	if not enemy.get("ship_intel"):
		return false
	return enemy.ship_intel["max"].get("BB", 0) > 0 or enemy.ship_intel["max"].get("CV", 0) > 0

func _is_night() -> bool:
	if ENABLE_NIGHT_CAUTION and DayNightManager and DayNightManager.has_method("is_night"):
		return DayNightManager.is_night()
	return false

# The force ratio actually required to attack this specific enemy right now —
# baseline MIN_FORCE_RATIO_TO_ATTACK, scaled up by situational caution.
func _required_attack_ratio(enemy) -> float:
	var required = MIN_FORCE_RATIO_TO_ATTACK
	if _enemy_has_capital_ships(enemy):
		required *= CAPITAL_SHIP_CAUTION_MULTIPLIER
	if _is_night():
		required *= NIGHT_CAUTION_MULTIPLIER
	return required

# Same situational caution applied to the break-off threshold — an AI that's
# more reluctant to start a fight should also be quicker to leave one.
func _required_disengage_ratio(enemy) -> float:
	var required = MIN_FORCE_RATIO_TO_DISENGAGE
	if _enemy_has_capital_ships(enemy):
		required *= CAPITAL_SHIP_CAUTION_MULTIPLIER
	if _is_night():
		required *= NIGHT_CAUTION_MULTIPLIER
	return required	

# enemyai.gd
func request_fleet_for_story(event_id: String, predicate: Callable, score_fn: Callable = Callable()) -> mil_fleet:
	var candidates = _available_fleets().filter(func(f):
		return f is mil_fleet and predicate.call(f))
	if candidates.is_empty():
		return null

	var chosen = candidates[0]
	if score_fn.is_valid():
		var best_score := INF
		for f in candidates:
			var s = score_fn.call(f)
			if s < best_score:
				best_score = s
				chosen = f

	reserve_fleet(chosen, event_id)
	return chosen
