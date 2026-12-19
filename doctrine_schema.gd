class_name DoctrineSchema
extends RefCounted
## Plain-data contracts shared by the fleet layer (admiral) and the ship layer (captain).
## Nothing here touches the scene tree, so the same dictionaries can be produced from
## live Ship nodes (tactical mode) or Sim_Ship objects (autoresolver).
##
##   DIRECTIVE  fleet -> ship            "what you are for"      (slow: ~2 s, or on events)
##   VIEW       adapter -> ShipDoctrine  "what you can see"      (built each think)
##   ACTION     ShipDoctrine -> adapter  "what to do right now"  (fast: ~0.5 s)
##
## All positions/speeds are in world units (metres, m/s in tactical mode).
## Dictionaries are used so either side can add keys without breaking the other.

# --- Directive roles -------------------------------------------------------
const ROLE_IDLE := "idle"       # hold current position
const ROLE_MOVE := "move"       # go to anchor (point, or anchor_ref if set)
const ROLE_HOLD := "hold"       # go to anchor and stay there
const ROLE_ESCORT := "escort"   # keep station on anchor_ref at `offset`
const ROLE_PATROL := "patrol"   # loop through `path`
const ROLE_RUN := "run"         # steam along `direction` (escape / disengage)
const ROLE_SCOUT := "scout"     # go to anchor, no slowing on arrival
const ROLE_STRIKE := "strike"   # go to anchor aggressively (attack behaviours come in step 4)

# --- Rules of engagement (used by attack behaviours in step 4) -----------
const ROE_FREE := "weapons_free"
const ROE_RETURN := "return_fire"
const ROE_HOLD := "hold_fire"

# --- Speed modes -------------------------------------------------------------
const SPEED_SLOW := "slow"
const SPEED_CRUISE := "cruise"
const SPEED_FLANK := "flank"
const SPEED_MATCH := "match_anchor"   # same speed as the anchor (falls back to cruise)

# --- Action kinds ------------------------------------------------------------
const KIND_MOVE_POINT := "move_point"
const KIND_MOVE_DIRECTION := "move_direction"
const KIND_HOLD := "hold"


## Build a directive. Pass only the fields you care about in `overrides`.
##
## anchor_pos  Vector2   fixed point (used when no anchor_ref is resolved into the view)
## anchor_ref  Object    live thing to follow (friendly ship). Resolved by the adapter each think.
## offset      Vector2   station relative to anchor: x = ahead of it, y = to its starboard side
## direction   Vector2   used by ROLE_RUN
## path        Array     Vector2 waypoints used by ROLE_PATROL
## leash       float     how far the ship may stray from its anchor/station (see ShipDoctrine.leash_factor)
## autonomy    float     0 = follow exactly, 1 = free to improvise (used by attack behaviours in step 4)
## target_ref  Object    optional specific contact to engage (step 4)
static func directive(role: String, overrides: Dictionary = {}) -> Dictionary:
	var d := {
		"role": role,
		"anchor_pos": Vector2.ZERO,
		"anchor_ref": null,
		"offset": Vector2.ZERO,
		"direction": Vector2.ZERO,
		"path": [],
		"leash": 500.0,
		"speed_mode": SPEED_CRUISE,
		"roe": ROE_FREE,
		"autonomy": 0.5,
		"target_ref": null,
		"issued_at": 0.0,
	}
	d.merge(overrides, true)
	d["role"] = role
	return d


## Own-state block of a view. Fill what you have, defaults cover the rest.
##   pos, vel, heading (unit Vector2), speed (scalar), max_speed,
##   hp_frac (0..1), fuel (0..1), length, ship_class,
##   gun_range (0 = unarmed/unknown), gun_arcs [{min, max, weight}] in radians relative to the bow
##   (empty = no firing restrictions known)
static func make_self_state(overrides: Dictionary = {}) -> Dictionary:
	var s := {
		"pos": Vector2.ZERO,
		"vel": Vector2.ZERO,
		"heading": Vector2.RIGHT,
		"speed": 0.0,
		"max_speed": 10.0,
		"hp_frac": 1.0,
		"fuel": 1.0,
		"length": 100.0,
		"ship_class": "DD",
		"gun_range": 0.0,
		"gun_arcs": [],
	}
	s.merge(overrides, true)
	return s


## Build a view. The adapter then fills in the lists it can:
##   anchor    {pos, vel, speed, heading}   resolved from directive.anchor_ref, or {} if none
##   threats   [{pos, vel, kind}]           inbound torpedoes etc.
##   contacts  [{ref, pos, assumed_class}]  what this ship/fleet believes about enemies
##   friends   [{ref, pos, vel}]            nearby friendlies (unused until step 4)
##   engage_target {ref, pos, vel}          optional: the enemy this ship is actually shooting at;
##                                          broadside alignment prefers it over the nearest contact
##   memory    Dictionary                   the ship's own persistent mind state; ShipDoctrine
##                                          reads/writes last_behaviour, behaviour_since, waypoint_index
static func make_view(self_state: Dictionary, now: float, memory: Dictionary) -> Dictionary:
	return {
		"self": self_state,
		"anchor": {},
		"threats": [],
		"contacts": [],
		"friends": [],
		"engage_target": {},
		"memory": memory,
		"now": now,
	}


## Build an action. Fields:
##   kind               KIND_*
##   behaviour          which behaviour produced it ("follow", "evade", ...)
##   target_pos         for KIND_MOVE_POINT
##   direction          unit Vector2 for KIND_MOVE_DIRECTION
##   speed              desired speed, m/s
##   score              utility score that won the decision
##   reason             short human-readable string for the debug overlay
##   reports            [{type, ...}] messages for the fleet layer (sent only when behaviour changes)
##   behaviour_changed  set by ShipDoctrine.decide
static func action(kind: String, behaviour: String, fields: Dictionary = {}) -> Dictionary:
	var a := {
		"kind": kind,
		"behaviour": behaviour,
		"target_pos": Vector2.ZERO,
		"direction": Vector2.ZERO,
		"speed": 0.0,
		"score": 0.0,
		"reason": "",
		"reports": [],
		"behaviour_changed": false,
	}
	a.merge(fields, true)
	return a
