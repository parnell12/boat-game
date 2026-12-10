extends Node
class_name SupplyManager

# Configuration
const MIN_CONVOY_SIZE := 2
const MERGE_DISTANCE := 2.0
const SPLIT_THRESHOLD := 0.2
const HORIZON_SECONDS := 180.0                # lookahead horizon for optimizer
const SIM_STEP := 5.0                         # simulation timestep in seconds for optimizer
const URGENCY_WEIGHT := 1.0                   # multiplies port need when scoring unmet supply
const DISTANCE_SPEED_SCALE := 1.0             # pos units -> seconds scale

@export var team: int
@export var fleetManager: Node

# Public arrays
var fleets = []
var ports: Array = []
var time_acc: float = 0.0

func _ready() -> void:
	# collect ports that belong to this team (ports must expose owningTeam)
	for port in get_tree().get_nodes_in_group("supply ports"):
		if port.team == team:
			ports.append(port)

func _init(_fleets = [], _ports = []):
	fleets = _fleets.duplicate(true)
	ports = _ports.duplicate(true)

func on_fleet_added(fleet):
	if fleet and fleet.team == team and fleet is supplyFleet:
		fleets.append(fleet)

func on_fleet_removed(fleet):
	if fleet and fleet.team == team and fleet is supplyFleet:
		fleets.erase(fleet)

var tick = 0.0
func _process(delta) -> void:
	tick += delta
	
	if tick >= 5.0:
		update(tick)
		#debug_state()
		tick = 0.0

# Main update
func update(delta: float) -> void:
	time_acc += delta
	_attempt_merges_and_rebalances()
	_optimizer_assignments()
	#debug_state()

# --- Optimizer assignment ---
# Ports now have:
#  - supply (int)
#  - supply_per_tick (consumption per second)
#  - supply_generation_per_tick (generation per second; zero for consumers)
#  - berths (Array)
#  - transfer_rate (units per second per berth)
#  - convoys (bool)
#  - numBerths (int) optional
func _optimizer_assignments() -> void:
	# Build lists: supply generators and consumers
	var supply_ports := []
	var consume_ports := []
	for p in ports:
		var gen = 0.0
		if "supply_generation_per_tick" in p:
			gen = float(p.supply_generation_per_tick)
		if gen > 0.0:
			supply_ports.append(p)
		# treat any port with non-zero consumption as consumer
		if "supply_per_tick" in p and float(p.supply_per_tick) > 0.0:
			consume_ports.append(p)

	# Precompute travel times keyed by instance id (stable)
	var travel_time_cache := {}
	for f in fleets:
		if not f:
			continue
		var fid = str(f.get_instance_id())
		travel_time_cache[fid] = {}
		var fpos = f.position if "position" in f else f.global_position
		var fspeed = max(0.0001, float(f.speed))
		for p in ports:
			var d = fpos.distance_to(p.position)
			var travel_seconds = d / (fspeed * DISTANCE_SPEED_SCALE)
			travel_time_cache[fid][str(p.get_instance_id())] = travel_seconds

	# Decide an assignment order: cargo-carrying fleets first, then by distance
	var assign_order := fleets.duplicate()
	assign_order.sort_custom(self._sort_fleets_for_assignment)

	# tentative assignments keyed by fleet instance id -> { "type":..., "port":... }
	var tentative_assignments := {}

	for f in assign_order:
		if not f:
			continue
		var skip := ""
		if f.queued_at != null: skip = "queued_at"
		elif f.merge_cooldown > 0 or f.split_cooldown > 0: skip = "cooldown"
		elif f.pending_merge_ticks > 0 or f.pending_split_ticks > 0: skip = "pending ticks"
		if skip != "":
			if f.team == 1: print(f.name, " skipped: ", skip)
			continue

		var candidates := []
		var carrying = int(f.supplyCarried) if "supplyCarried" in f else 0
		if carrying > 0:
			for p in consume_ports:
				if p.convoys and f.shipsIncluded.size() < MIN_CONVOY_SIZE:
					continue
				candidates.append({"type":"deliver","port":p})
		else:
			for p in supply_ports:
				if p.convoys and f.shipsIncluded.size() < MIN_CONVOY_SIZE:
					continue
				candidates.append({"type":"resupply","port":p})
		candidates.append({"type":"idle","port":null})

		var best = null
		var best_score = INF
		for c in candidates:
			# temporarily add this candidate to tentative assignments so simulator sees it
			tentative_assignments[str(f.get_instance_id())] = c
			var score = _simulate_assignments_score(f, c, travel_time_cache, tentative_assignments)
			tentative_assignments.erase(str(f.get_instance_id()))
			if score < best_score:
				best_score = score
				best = c
		if f.team == 1:
			print(f.name, " carrying=", carrying, " candidates=", candidates.size(),
				" chose=", best.type, " port=", best.port.name if best.port else "none")
		# commit chosen mission into tentative_assignments and to the fleet
		if best != null:
			tentative_assignments[str(f.get_instance_id())] = best
			if best.type == "idle":
				f.mission = {"type":"idle","port":null}
			else:
				f.mission = {"type": best.type, "port": best.port}
			f.speed = f.speed

# Simulation that returns a score (lower better)
# Replace only the _simulate_assignments_score function and the debug print lines shown below.

# Analytic score: primary objective = maximize min(time_to_zero across consumer ports)
# Lower score is better: score = -min_time_to_zero + small tie-breakers
const SERVICE_STEP_MULTIPLIER = 1.0  # how many SIM_STEPs of service to assume at arrival (1.0 = one step)

# Analytic score: primary objective = maximize min(time_to_zero across consumer ports)
# Lower score is better: score = -min_time_to_zero + small tie-breakers
	# Helper to read port properties safely
func _port_props(p):
	var supply = float(int(p.supply)) if "supply" in p else 0.0
	var use = float(p.supply_per_tick) if "supply_per_tick" in p else 0.0
	var gen = float(p.supply_generation_per_tick) if "supply_generation_per_tick" in p else 0.0
	var berth_count = float(p.berths.size()) if "berths" in p else (float(p.numBerths) if "numBerths" in p else 1.0)
	var transfer_rate = float(p.transfer_rate) if "transfer_rate" in p else 1.0
	return {"supply":supply, "use":use, "gen":gen, "berth_count":berth_count, "transfer_rate":transfer_rate}

func _sort_fleets_for_assignment(a, b) -> int:
	# prioritize fleets carrying cargo, then by number of ships (larger first)
	var ac = int(a.supplyCarried) if "supplyCarried" in a else 0
	var bc = int(b.supplyCarried) if "supplyCarried" in b else 0
	if ac > 0 and bc == 0:
		return -1
	if bc > 0 and ac == 0:
		return 1
	# tie-break: more ships first
	var asz = a.shipsIncluded.size()
	var bsz = b.shipsIncluded.size()
	if asz > bsz:
		return -1
	if asz < bsz:
		return 1
	return 0

func _simulate_assignments_score(fleet, candidate: Dictionary, travel_time_cache: Dictionary, tentative_assignments: Dictionary) -> float:
	# Precompute travel time to candidate port
	var fid = str(fleet.get_instance_id())
	var travel_seconds = 9999.0
	if candidate.port != null:
		var pid_cand = str(candidate.port.get_instance_id())
		if travel_time_cache.has(fid) and travel_time_cache[fid].has(pid_cand):
			travel_seconds = travel_time_cache[fid][pid_cand]
	# Build port props map
	var port_map := {}
	for p in ports:
		port_map[str(p.get_instance_id())] = _port_props(p)

	# Compute fleet capacity/cargo
	var sim_fleet_cargo = float(int(fleet.supplyCarried)) if "supplyCarried" in fleet else 0.0
	var sim_fleet_capacity = float(int(fleet.supplyCapacity)) if "supplyCapacity" in fleet else sim_fleet_cargo
		# Apply tentative assignments effects (other fleets' arrival/service)
	for tfid in tentative_assignments.keys():
		# skip the fleet being evaluated because candidate already represents it
		if tfid == str(fleet.get_instance_id()):
			continue
		var ta = tentative_assignments[tfid]
		if ta == null or ta.port == null:
			continue
		# find the fleet node for tfid to get cargo/capacity and speed
		var other_fleet = _find_fleet_by_id(tfid)
		if other_fleet == null:
			continue
		# compute travel time for that fleet to its assigned port
		var travel_s = 9999.0
		if travel_time_cache.has(tfid) and travel_time_cache[tfid].has(str(ta.port.get_instance_id())):
			travel_s = travel_time_cache[tfid][str(ta.port.get_instance_id())]

		# compute service amount (one SIM_STEP worth, consistent with your analytic model)
		var pprops = port_map[str(ta.port.get_instance_id())]
		var service_per_step = pprops["berth_count"] * pprops["transfer_rate"] * SIM_STEP * SERVICE_STEP_MULTIPLIER

		# apply effect at arrival: if deliver -> add unload; if resupply -> subtract taken
		if ta.type == "deliver":
			var unload = min(service_per_step, float(int(other_fleet.supplyCarried)) )
			pprops["supply"] += unload
		elif ta.type == "resupply":
			var space = max(0.0, float(int(other_fleet.supplyCapacity)) - float(int(other_fleet.supplyCarried)))
			var can_take = min(service_per_step, max(0.0, pprops["supply"]))
			var taken = min(can_take, space)
			pprops["supply"] = max(0.0, pprops["supply"] - taken)
		# Note: this is a 1-step approximation; you can refine by considering arrival order and multiple steps
	# For each consumer port compute time_to_zero (analytically)
	var min_time_to_zero = 100000
	for pid in port_map.keys():
		var pd = port_map[pid]
		# only consider consumer ports
		if pd["use"] <= 0.0:
			continue

		# baseline time to zero if nothing else happens: supply / use
		# but we must account for generation and consumption up to arrival if this is the candidate port
		var supply_now = pd["supply"]
		var time_to_zero = HORIZON_SECONDS

		# If this is the candidate port, compute supply at arrival and apply transfer
		if candidate.port != null and pid == str(candidate.port.get_instance_id()):
			# supply at arrival: supply + gen * travel - use * travel
			var supply_at_arrival = supply_now + pd["gen"] * travel_seconds - pd["use"] * travel_seconds

			# If supply_at_arrival already <= 0, time_to_zero is travel_seconds or earlier.
			if supply_at_arrival <= 0.0:
				# port already hit zero before or at arrival; approximate time it hit zero:
				# solve supply + gen*t - use*t = 0 -> t = supply / (use - gen) if use > gen
				var net_use = pd["use"] - pd["gen"]
				if net_use > 0.0:
					var t_hit = supply_now / net_use
					t_hit = clamp(t_hit, 0.0, travel_seconds)
					time_to_zero = t_hit
				else:
					# generation offsets consumption; treat very very long
					time_to_zero = 10000000
			else:
				# compute service amount available this arrival step
				var service_per_step = pd["berth_count"] * pd["transfer_rate"] * SIM_STEP * SERVICE_STEP_MULTIPLIER

				# compute supply_after for every candidate.type so it's always defined
				var supply_after = supply_at_arrival
				if candidate.type == "resupply":
					# fleet takes from port: limited by port supply_at_arrival and fleet space
					var space = max(0.0, sim_fleet_capacity - sim_fleet_cargo)
					var can_take = min(service_per_step, max(0.0, supply_at_arrival))
					var taken = min(can_take, space)
					supply_after = max(0.0, supply_at_arrival - taken)
				elif candidate.type == "deliver":
					# fleet unloads into port: limited by fleet cargo and service rate
					var unload = min(service_per_step, sim_fleet_cargo)
					supply_after = max(0.0, supply_at_arrival + unload)
				else:
					supply_after = max(0.0, supply_at_arrival)

				# future time to zero = supply_after / use (if use>0), plus arrival offset
				if pd["use"] > 0.0:
					time_to_zero = travel_seconds + (supply_after / pd["use"])
				else:
					time_to_zero = 1000000
		else:
			# Not the candidate port: simple analytic time to zero considering generation
			# Solve supply + gen*t - use*t = 0 -> t = supply / (use - gen) if use > gen
			var net_use = pd["use"] - pd["gen"]
			if net_use <= 0.0:
				# generation >= consumption -> survives horizon
				time_to_zero = HORIZON_SECONDS
			else:
				time_to_zero = pd["supply"] / net_use
				# clamp to horizon
		# clamp and update global minimum (only consumer ports considered)
		min_time_to_zero = min(min_time_to_zero, time_to_zero)

	# Primary objective: maximize min_time_to_zero -> we return negative so lower is better
	var score = -min_time_to_zero

	# Tie-breakers (small): travel time, lowest supply
	# small scaling so tie-breakers don't override primary objective
	score += travel_seconds * 0.0005
	if candidate.port:
		score += candidate.port.supply/1000
	else:
		score += 100000
	return score

# --- Fleet movement helpers ---

func _choose_best_consume_port_for_fleet(fleet) -> Merchant_Port:
	var best = null
	var bestd = 1e9
	for p in ports:
		# skip generators (supply_gen > 0)
		var gen = float(p.supply_generation_per_tick) if "supply_generation_per_tick" in p else 0.0
		if gen > 0.0:
			continue
		if p.convoys and fleet.shipsIncluded.size() < MIN_CONVOY_SIZE:
			continue
		var score = float(p.supply) / (1.0 + float(p.supply_per_tick))
		var dpos = fleet.position if "position" in fleet else fleet.global_position
		var d = dpos.distance_to(p.position) + score * 50.0
		if d < bestd:
			bestd = d
			best = p
	return best

# --- Merge and rebalance (safe) ---
func _attempt_merges_and_rebalances() -> void:
	# Cooldown decay
	for fleet in fleets:
		if not fleet:
			continue
		fleet.merge_cooldown = max(0.0, fleet.merge_cooldown - tick)
		fleet.split_cooldown = max(0.0, fleet.split_cooldown - tick)

	# collect merges to perform after scanning
	var merges_to_do := []
	var snapshot := fleets.duplicate()

	for i in range(snapshot.size()):
		var a = snapshot[i]
		if not a: continue

		for j in range(i + 1, snapshot.size()):
			var b = snapshot[j]
			if not b: continue

			# Must be close
			if a.position.distance_to(b.position) > MERGE_DISTANCE:
				a.pending_merge_ticks = 0
				b.pending_merge_ticks = 0
				continue

			# Must be merge-compatible
			if not _fleets_can_merge(a, b):
				a.pending_merge_ticks = 0
				b.pending_merge_ticks = 0
				continue

			# Must not be on cooldown
			if a.split_cooldown > 0 or b.split_cooldown > 0:
				continue

			# Increment pending merge ticks
			a.pending_merge_ticks += 1
			b.pending_merge_ticks += 1

			# Require 3 consecutive ticks before merging
			if a.pending_merge_ticks >= 3 and b.pending_merge_ticks >= 3:
				merges_to_do.append({"from": b, "to": a})
				a.pending_merge_ticks = 0
				b.pending_merge_ticks = 0

	# apply merges (avoid mutating fleets while scanning)
	for m in merges_to_do:
		if m.from in fleets and m.to in fleets:
			fleetManager.merge_fleets(m.from, m.to)
			m.to.merge_cooldown = 10.0   # 10 seconds cooldown

	# Rebalance / split logic
	# collect splits to avoid mutating fleets array while iterating
	var splits := []
	var snapshot2 := fleets.duplicate()

	for fleet in snapshot2:
		if not fleet or fleet.mission == null:
			continue

		# Skip if recently merged
		if fleet.merge_cooldown > 0:
			continue

		var cap = int(fleet.supplyCapacity)
		if cap <= 0:
			continue

		var fill_frac = float(fleet.supplyCarried) / float(cap)
		var is_delivery = fleet.mission.type == "deliver"
		var is_underfilled = fill_frac < SPLIT_THRESHOLD and fleet.shipsIncluded.size() > 10 and is_delivery

		var target_port =  fleet.mission.port if is_delivery else  null

		var berth_limit = 1
		if target_port:
			if "numBerths" in target_port:
				berth_limit = max(1, target_port.numBerths)
			elif "berths" in target_port:
				berth_limit = max(1, target_port.berths.size())

		var is_oversized = fleet.shipsIncluded.size() > berth_limit * 2

		if is_underfilled or is_oversized:
			if _should_split_fleet(fleet, is_underfilled, is_oversized, target_port):
				fleet.pending_split_ticks += 1
				if fleet.pending_split_ticks >= 3:
					splits.append({"fleet": fleet, "is_underfilled": is_underfilled})
					fleet.pending_split_ticks = 0
			else:
				fleet.pending_split_ticks = 0
		else:
			fleet.pending_split_ticks = 0

	for s in splits:
		var fleet = s.fleet
		if not fleet or fleet.shipsIncluded.size() <= 1:
			continue

		# Choose ships to split
		var sorted_ships = fleet.shipsIncluded.duplicate()
		sorted_ships.sort_custom(self._sort_by_supply_capacity)

		var ships_to_take = min(5, fleet.shipsIncluded.size() - 1)
		var picked = sorted_ships.slice(0, ships_to_take)

		for ship in picked:
			fleet.removeShip(ship)

		var new_fleet = fleetManager.createConvoy(picked, fleet.position)

		# Cooldown
		fleet.split_cooldown = 10.0
		new_fleet.split_cooldown = 10.0

		# Assign mission for underfilled split
		if s.is_underfilled:
			var supply_port = _find_best_supply_port_for_fleet(new_fleet)
			if supply_port:
				new_fleet.mission = {"type": "resupply", "port": supply_port}
		else:
			new_fleet.mission = null

#helper for merging 
func _fleets_can_merge(a, b) -> bool:
	if a.mission == null or b.mission == null:
		return false

	if a.mission.type != b.mission.type:
		return false

	if a.mission.type in ["deliver", "resupply"]:
		return a.mission.port == b.mission.port

	if a.mission.type == "waiting_for_convoy":
		return true

	if a.mission.type == "idle":
		return true

	return false

#helper for pointless splits
func _should_split_fleet(fleet, is_underfilled: bool, is_oversized: bool, target_port) -> bool:
	# 1. If no target port, splitting is pointless
	if target_port == null:
		return false

	# 2. If fleet is underfilled but there is no supply port available, don't split
	if is_underfilled:
		var supply_port = _find_best_supply_port_for_fleet(fleet)
		if supply_port == null:
			return false

	# 3. If oversized but berth_limit is high enough, don't split
	var berth_limit = 1
	if "numBerths" in target_port:
		berth_limit = max(1, target_port.numBerths)
	elif "berths" in target_port:
		berth_limit = max(1, target_port.berths.size())

	if is_oversized:
		# If the fleet is only slightly oversized, splitting won't help
		if fleet.shipsIncluded.size() <= berth_limit * 2 + 2:
			return false

	# 4. If the optimiser would assign the same mission to the child fleet, don't split
	# (Cheap heuristic: if parent is delivering and child would also deliver to same port)
	if is_underfilled == false and is_oversized == true:
		# child fleet would have no cargo → optimiser would assign deliver to same port
		return false

	# 5. If fleet is already in cooldown, don't split
	if fleet.merge_cooldown > 0 or fleet.split_cooldown > 0:
		return false

	return true


# helper for sorting
func _sort_by_supply_capacity(a, b) -> int:
	var ac = int(a.supplyCapacity) if "supplyCapacity" in a else 0
	var bc = int(b.supplyCapacity) if "supplyCapacity" in b else 0
	if ac < bc:
		return -1
	if ac > bc:
		return 1
	return 0

# Finders and heuristics
func _find_fleet_by_id(fid: String):
	for f in fleets:
		if str(f.get_instance_id()) == fid:
			return f
	return null

func _find_best_supply_port_for_fleet(fleet) -> Node:
	var best = null
	var best_score = -INF
	for p in ports:
		var gen = float(p.supply_generation_per_tick) if "supply_generation_per_tick" in p else 0.0
		if gen <= 0.0:
			continue
		if p.convoys and fleet.shipsIncluded.size() < MIN_CONVOY_SIZE:
			continue
		# prefer higher generation and higher current supply
		var score = gen * 2.0 + float(p.supply)
		if score > best_score:
			best_score = score
			best = p
	return best

# Debugging
func debug_state() -> void:
	if team ==0:
		return
	print("=== Supply Manager State ===")
	for p in ports:
		var berths_str = ""
		if "berths" in p:
			for b in p.berths:
				berths_str += "[occ:" + str(b.occupied) + " ship:" + str(b.ship) + "] "
		print("Port ", p.name, ": supply=", p.supply, " use=", p.supply_per_tick, " gen=", p.supply_generation_per_tick, " convoys=", p.convoys, " berths=", berths_str)
	for f in fleets:
		print("Fleet ", f.name, ": pos=", f.position, " ships=", f.shipsIncluded.size(), " cargo=", f.supplyCarried, " cap=", f.supplyCapacity, " mission=", f.mission)
