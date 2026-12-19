class_name MissionStats
extends RefCounted
## Kill/time bookkeeping for one mission (host authoritative).
##
## Produces the `stats` dictionary required by the shared contract:
##   {"kills": int, "time_seconds": float, "waves_cleared": int,
##    "players": {peer_id: {"kills": int, "armor": float}}}
## plus a few optional extras the result screen may ignore safely.

var roster: Array = []          # peer ids known at mission start
var kills_by_peer: Dictionary = {}
var kills_by_type: Dictionary = {}
var total_kills: int = 0
var started_at: float = 0.0     # mission elapsed seconds, set by the director
var waves_cleared: int = 0
var damage_dealt: float = 0.0


func register_players(peer_ids: Array) -> void:
	for raw in peer_ids:
		var pid := int(raw)
		if roster.has(pid):
			continue
		roster.append(pid)
		kills_by_peer[pid] = 0


func register_kill(source_peer_id: int, enemy_type: String = "") -> void:
	total_kills += 1
	var pid := int(source_peer_id)
	if pid != 0:
		if not roster.has(pid):
			roster.append(pid)
		kills_by_peer[pid] = int(kills_by_peer.get(pid, 0)) + 1
	if enemy_type != "":
		kills_by_type[enemy_type] = int(kills_by_type.get(enemy_type, 0)) + 1


func register_damage(amount: float) -> void:
	if amount > 0.0:
		damage_dealt += amount


func kills_for(peer_id: int) -> int:
	return int(kills_by_peer.get(int(peer_id), 0))


## armor_lookup: Dictionary peer_id -> float (current remaining armor).
## Missing entries are reported as 0.0 as the contract requires.
func build(armor_lookup: Dictionary = {}) -> Dictionary:
	var players: Dictionary = {}
	for pid in roster:
		var armor := 0.0
		if armor_lookup.has(pid):
			armor = maxf(0.0, float(armor_lookup[pid]))
		players[pid] = {
			"kills": kills_for(pid),
			"armor": armor,
		}
	return {
		"kills": total_kills,
		"time_seconds": snappedf(maxf(started_at, 0.0), 0.01),
		"waves_cleared": waves_cleared,
		"players": players,
		"kills_by_type": kills_by_type.duplicate(),
		"damage_dealt": snappedf(damage_dealt, 0.1),
	}
