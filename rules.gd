extends RefCounted

const LETTERS = "ABCDEFGHIJKLMNO"
const FLEET = [2, 2, 3, 4, 4, 7, 7, 8]
const ROOM_CODE_LENGTH = 4
const BONUS = ["Deux tours sautés", "Carré de 10 × 10", "Sonar", "Bouclier", "Tir en croix", "Bonus surprise"]
const MALUS = ["Bisou à la mule", "Deux tours sautés", "Offrir destiné à la mule", "Indice à l’adversaire", "Zone interdite"]
const DESCRIPTIONS = {
	"bonus": ["Le camp adverse passe ses deux prochains tours.", "Choisis le coin supérieur gauche d’un carré de 10 × 10. S’il contient un bonus intact, sa case sera révélée.", "Choisis le coin supérieur gauche d’un carré de 3 × 3. Le sonar compte les cases de bateau intactes.", "Le prochain malus de ton équipe est annulé.", "Choisis une case centrale. Le tir vise aussi les quatre voisines directes.", "Un effet est tiré au sort parmi les cinq autres bonus."],
	"malus": ["L’équipe fait un bisou à la mule.", "Ton équipe passe ses deux prochains tours.", "Le maître du jeu anime ce gage autour de la table.", "Donne à l’adversaire une ligne contenant une case de bateau intacte dans ton camp.", "L’adversaire choisit une colonne interdite pour ton prochain tir."]
}
const SAVE_PATH = "user://partie.json"

var competitive := false
var board_size := Vector2i(15, 20)
var letters := LETTERS
var fleet_sizes: Array = FLEET
var persistence := true
var data: Dictionary
var history: Array[Dictionary] = []
var status := ""
var error := false

func _init(load_saved: bool = true, room_mode: bool = false) -> void:
	competitive = room_mode
	persistence = load_saved and not room_mode
	data = fresh()
	if not persistence:
		return
	if FileAccess.file_exists(SAVE_PATH):
		restore(FileAccess.get_file_as_string(SAVE_PATH))
	elif OS.has_feature("web"):
		var previous = JavaScriptBridge.eval("localStorage.getItem('bataille-navale-v1')", true)
		if previous is String:
			restore(previous)

func team() -> Dictionary:
	return {"players": [], "fleet": {}, "bonus": {}, "malus": {}, "shots": {}, "skip": 0, "shield": false, "blocked": ""}

func fresh() -> Dictionary:
	return {"teams": [team(), team()], "stage": "setup", "turn": 0, "log": [], "log_audience": [], "pending": []}

func restore(raw: String) -> void:
	var record = JSON.parse_string(raw)
	if record is Dictionary and record.get("teams") is Array and record.teams.size() == 2:
		data = record

func save() -> void:
	if not persistence:
		return
	var file = FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(data))

func checkpoint() -> void:
	history.append(data.duplicate(true))
	if history.size() > 50:
		history.pop_front()
	status = ""
	error = false

func undo() -> void:
	if not history.is_empty():
		data = history.pop_back()
		status = "Dernière action annulée."
		error = false
		save()

func reset() -> void:
	checkpoint()
	data = fresh()
	save()

func fail(reason: String) -> bool:
	status = reason
	error = true
	return false

static func camp(index: int) -> String:
	return "Équipe " + ["A", "B"][index]

func pos(cell: String) -> Vector2i:
	var text = cell.strip_edges().to_upper().replace(" ", "")
	if text.length() < 2:
		return Vector2i(-1, -1)
	var x = letters.find(text[0])
	var number = text.substr(1)
	if x < 0 or not number.is_valid_int() or int(number) < 1 or int(number) > board_size.y:
		return Vector2i(-1, -1)
	return Vector2i(x, int(number) - 1)

func coords(point: Vector2i) -> String:
	return letters[point.x] + str(point.y + 1)

func area(start: Vector2i, dimensions: Vector2i) -> Array:
	var positions = []
	if start.x < 0 or start.y < 0 or start.x + dimensions.x > board_size.x or start.y + dimensions.y > board_size.y:
		return positions
	for y in range(dimensions.y):
		for x in range(dimensions.x):
			positions.append(coords(start + Vector2i(x, y)))
	return positions

func ship_at(camp_index: int, cell: String) -> Dictionary:
	for ship in data.teams[camp_index].fleet.values():
		if cell in ship.cells:
			return ship
	return {}

func point_at(camp_index: int, cell: String) -> Dictionary:
	var target = data.teams[camp_index]
	for kind in ["bonus", "malus"]:
		for item in target[kind]:
			if target[kind][item] == cell:
				return {"kind": kind, "index": int(item)}
	return {}

func add_player(index: int, player: String) -> bool:
	var name = player.strip_edges()
	if name.is_empty():
		return fail("Saisis un nom de joueur.")
	if name in data.teams[index].players:
		return fail("Ce nom est déjà dans ce camp. Ajoute une initiale.")
	checkpoint()
	data.teams[index].players.append(name)
	save()
	return true

func remove_player(index: int, player: String) -> void:
	checkpoint()
	var current = data.teams[index]
	current.players.erase(player)
	for ship in current.fleet.values():
		if ship.owner == player:
			ship.owner = ""
	save()

func footprint(kind: String, index: int, position: Vector2i, vertical: bool) -> Array:
	var length = fleet_sizes[index] if kind == "fleet" else 1
	return area(position, Vector2i(1, length) if vertical else Vector2i(length, 1))

func place(camp_index: int, kind: String, index: int, position: Vector2i, vertical: bool, owner: String) -> bool:
	if position.x < 0:
		return fail("Saisis une coordonnée de A1 à " + coords(board_size - Vector2i.ONE) + ".")
	var positions = footprint(kind, index, position, vertical)
	if positions.is_empty():
		return fail("Le placement dépasse la carte.")
	var target = data.teams[camp_index]
	var previous = target[kind].get(str(index))
	for cell in positions:
		var ship = ship_at(camp_index, cell)
		var point = point_at(camp_index, cell)
		if not ship.is_empty() and not (kind == "fleet" and previous != null and cell in previous.cells):
			return fail(cell + " est déjà occupée.")
		if not point.is_empty() and not (point.kind == kind and point.index == index):
			return fail(cell + " est déjà occupée.")
	checkpoint()
	if kind == "fleet":
		target.fleet[str(index)] = {"cells": positions, "orientation": "v" if vertical else "h", "owner": owner}
	else:
		target[kind][str(index)] = positions[0]
	status = "Placement enregistré en " + positions[0] + (" → " + positions[-1] if positions.size() > 1 else "") + "."
	save()
	return true

func remove(camp_index: int, kind: String, index: int) -> void:
	checkpoint()
	data.teams[camp_index][kind].erase(str(index))
	status = "Placement retiré. Choisis sa nouvelle case."
	save()

func fill_remaining(camp_index: int, owner: String) -> bool:
	var original: Dictionary = data.teams[camp_index]
	var draft := original.duplicate(true)
	var occupied := {}
	for ship in draft.fleet.values():
		for cell in ship.cells:
			occupied[cell] = true
	for kind in ["bonus", "malus"]:
		for cell in draft[kind].values():
			occupied[cell] = true
	for kind in ["fleet", "bonus", "malus"]:
		var count := fleet_sizes.size() if kind == "fleet" else (BONUS.size() if kind == "bonus" else MALUS.size())
		for index in range(count - 1, -1, -1):
			if draft[kind].has(str(index)):
				continue
			var candidates := []
			for row in range(board_size.y):
				for column in range(board_size.x):
					for vertical in ([false, true] if kind == "fleet" else [false]):
						var cells := footprint(kind, index, Vector2i(column, row), vertical)
						if not cells.is_empty() and not cells.any(func(cell): return occupied.has(cell)):
							candidates.append({"cells": cells, "orientation": "v" if vertical else "h", "owner": owner})
			if candidates.is_empty():
				return fail("Aucune place disponible. Déplace un élément puis réessaie.")
			var placement: Dictionary = candidates.pick_random()
			for cell in placement.cells:
				occupied[cell] = true
			draft[kind][str(index)] = placement if kind == "fleet" else placement.cells[0]
	checkpoint()
	data.teams[camp_index] = draft
	status = "Les emplacements manquants ont été remplis."
	save()
	return true

func team_ready(current: Dictionary) -> bool:
	return current.fleet.size() == fleet_sizes.size() and current.bonus.size() == BONUS.size() and current.malus.size() == MALUS.size()

func ready_to_start() -> bool:
	for current in data.teams:
		if not team_ready(current):
			return false
	return true

func start() -> void:
	if ready_to_start():
		checkpoint()
		data.stage = "play"
		record_event("La partie commence. L’équipe A joue en premier.")
		save()

func record_event(line: String, audience: int = -1) -> void:
	data.log.push_front(line)
	if data.has("log_audience"):
		data.log_audience.push_front(audience)
	if competitive and data.log.size() > 250:
		data.log.pop_back()
		data.log_audience.pop_back()

func next_turn() -> void:
	var index = 1 - int(data.turn)
	while data.teams[index].skip > 0:
		data.teams[index].skip -= 1
		record_event(camp(index) + " passe son tour.")
		index = 1 - index
	data.turn = index

func sunk(camp_index: int, ship: Dictionary) -> bool:
	for cell in ship.cells:
		if not data.teams[camp_index].shots.has(cell):
			return false
	return true

func afloat(camp_index: int) -> int:
	var total = 0
	for ship in data.teams[camp_index].fleet.values():
		if not sunk(camp_index, ship):
			total += 1
	return total

func register(cell: String) -> void:
	var turn = int(data.turn)
	var target = data.teams[1 - turn]
	var vessel = ship_at(1 - turn, cell)
	var point = point_at(1 - turn, cell)
	var result = "À l’eau"
	var marker = "miss"
	var surprise = not point.is_empty() and point.kind == "bonus" and point.index == 5
	if not vessel.is_empty():
		marker = "hit"
	elif not point.is_empty():
		marker = "surprise" if surprise else point.kind
		result = BONUS[point.index] if point.kind == "bonus" else MALUS[point.index]
	target.shots[cell] = marker
	if marker == "hit":
		result = "Coulé" if sunk(1 - turn, vessel) else "Touché"
	record_event(camp(turn) + "  ·  " + cell + "  ·  " + result)
	if point.is_empty():
		return
	if point.kind == "malus" and data.teams[turn].shield:
		data.teams[turn].shield = false
		record_event(camp(turn) + " utilise son bouclier.")
		return
	if surprise:
		point.index = randi_range(0, 4)
		record_event("Bonus surprise révélé · " + BONUS[point.index] + ".")
	data.pending.append(point)

func finish_action() -> void:
	if not data.pending.is_empty():
		return
	if afloat(1 - int(data.turn)) == 0:
		data.stage = "finished"
		record_event(camp(int(data.turn)) + " remporte la partie.")
	else:
		next_turn()

func can_fire(position: Vector2i) -> bool:
	if data.stage != "play" or not data.pending.is_empty():
		return false
	if position.x < 0:
		return fail("Saisis une coordonnée de A1 à " + coords(board_size - Vector2i.ONE) + ".")
	var cell = coords(position)
	var current = data.teams[int(data.turn)]
	if data.teams[1 - int(data.turn)].shots.has(cell):
		return fail("Cette case a déjà été visée.")
	if cell[0] == current.blocked:
		return fail("La colonne " + current.blocked + " est interdite ce tour.")
	return true

func fire(position: Vector2i) -> bool:
	if not can_fire(position):
		return false
	checkpoint()
	data.teams[int(data.turn)].blocked = ""
	register(coords(position))
	finish_action()
	save()
	return true

func cross_cells(center: Vector2i) -> Array:
	var positions = []
	var shots = data.teams[1 - int(data.turn)].shots
	if center.x < 0:
		return positions
	for direction in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var location = center + direction
		if Rect2i(Vector2i.ZERO, board_size).has_point(location) and not shots.has(coords(location)):
			positions.append(location)
	return positions

func shot_result(camp_index: int, cell: String) -> String:
	var marker = data.teams[camp_index].shots.get(cell, "")
	var ship = ship_at(camp_index, cell) if marker == "hit" else {}
	if not ship.is_empty() and sunk(camp_index, ship):
		return "sunk"
	return marker

func intact_rows(index: int) -> Array:
	var rows = []
	var current = data.teams[index]
	for vessel in current.fleet.values():
		for cell in vessel.cells:
			var row = pos(cell).y + 1
			if not current.shots.has(cell) and row not in rows:
				rows.append(row)
	rows.sort()
	return rows

func resolve(value: String) -> bool:
	if data.pending.is_empty():
		return false
	var effect = data.pending[0]
	var index = int(effect.index)
	var turn = int(data.turn)
	var current = data.teams[turn]
	var target = data.teams[1 - turn]
	var result = ""
	var extra_shots = []
	if effect.kind == "bonus":
		if index == 1 or index == 2:
			var side = 10 if index == 1 else 3
			var square = area(pos(value), Vector2i(side, side))
			if square.is_empty():
				return fail("Ce carré sort de la carte. Choisis un autre coin.")
			var count = 0
			if index == 1:
				result = "Aucun bonus intact dans ce carré."
			for cell in square:
				if target.shots.has(cell):
					continue
				if index == 1 and point_at(1 - turn, cell).get("kind") == "bonus":
					result = "Case bonus révélée à " + camp(turn) + " · " + cell
					break
				if index == 2 and not ship_at(1 - turn, cell).is_empty():
					count += 1
			if index == 2:
				result = "Sonar · %d case(s) de bateau intacte(s)." % count
		if index == 4:
			var center = pos(value)
			if center.x < 0:
				return fail("Indique la case centrale du tir en croix.")
			extra_shots = cross_cells(center)
			if extra_shots.is_empty():
				return fail("Toutes ces cases ont déjà été visées.")
	else:
		if index == 3:
			var rows = intact_rows(turn)
			if not rows.is_empty() and int(value) not in rows:
				return fail("Choisis une ligne proposée.")
			result = "Aucune case de bateau intacte." if rows.is_empty() else "Indice pour " + camp(1 - turn) + " · ligne " + value + "."
		if index == 4 and (value.length() != 1 or value not in letters):
			return fail("Choisis une colonne de A à " + letters[-1] + ".")
	checkpoint()
	data.pending.pop_front()
	if effect.kind == "bonus":
		if index == 0:
			target.skip += 2
		if index == 3:
			current.shield = true
		for location in extra_shots:
			register(coords(location))
	else:
		if index == 1:
			current.skip += 2
		if index == 4:
			current.blocked = value
	if not result.is_empty():
		var audience = (1 - turn if effect.kind == "malus" else turn) if competitive else -1
		record_event(result, audience)
		status = result
	finish_action()
	save()
	return true
