class_name DurationScores
extends ContestScores
## F5J: flight seconds, landing points and start height make the score of a flight; more is better.

var competition: CompetitionClass


func _init(pilot_names: Array[String], round_count: int, competition_class: CompetitionClass) -> void:
	super(pilot_names, round_count)
	competition = competition_class


func discards() -> int:
	var dropped := 0
	for step: Dictionary in competition.scoring.discards:
		if complete_rounds() >= int(step.rounds_at_least):
			dropped = maxi(dropped, int(step.dropped))
	return dropped


## A total below zero counts as zero, 5.5.11.12 n).
func standings() -> Array[Dictionary]:
	var table := super()
	for entry in table:
		entry.total = maxf(0.0, entry.total)
	return table
