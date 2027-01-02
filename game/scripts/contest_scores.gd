class_name ContestScores
extends RefCounted
## Pilots, rounds and scores of a contest. How a flight counts is up to the competition class.

var pilots: Array[String] = []
var rounds := 4
var results: Array[Dictionary] = []  # per round: pilot -> {"value": what was flown, "failure": why it scores zero, "penalty"}


func _init(pilot_names: Array[String], round_count: int) -> void:
	pilots = pilot_names
	rounds = round_count


func record(round_index: int, pilot: String, value: float, failure := "", penalty := 0) -> void:
	while results.size() <= round_index:
		results.append({})
	results[round_index][pilot] = {"value": value if failure == "" else 0.0, "failure": failure, "penalty": penalty}


func is_round_complete(round_index: int) -> bool:
	return round_index < results.size() and results[round_index].size() == pilots.size()


func complete_rounds() -> int:
	return range(results.size()).filter(is_round_complete).size()


func points(round_index: int, pilot: String) -> float:
	if round_index >= results.size() or not results[round_index].has(pilot):
		return 0.0
	var own: float = results[round_index][pilot].value
	if own <= 0.0:
		return 0.0
	var valid: Array = results[round_index].values().map(func(result: Dictionary) -> float: return result.value).filter(func(value: float) -> bool: return value > 0.0)
	return _points_for(own, valid)


## The best of the group gets 1000 points, the others in proportion.
func _points_for(own: float, valid: Array) -> float:
	return 1000.0 * own / valid.max()


func discards() -> int:
	return 0


## Sorted by total. The lowest rounds are discarded, penalties stay.
func standings() -> Array[Dictionary]:
	var table: Array[Dictionary] = []
	for pilot in pilots:
		var round_points: Array[float] = []
		var penalty := 0
		for index in results.size():
			if is_round_complete(index):
				round_points.append(points(index, pilot))
				penalty += int(results[index][pilot].penalty)
		var counted := round_points.duplicate()
		counted.sort()
		counted = counted.slice(discards())
		table.append({"pilot": pilot, "scores": round_points, "penalty": penalty, "total": counted.reduce(func(sum: float, score: float) -> float: return sum + score, 0.0) - penalty})
	table.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.total > b.total)
	return table
