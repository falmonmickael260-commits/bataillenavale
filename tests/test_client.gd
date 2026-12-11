extends SceneTree
## Smoke test of the actual Godot room screen against a running gateway.

const RoomScene = preload("res://room.tscn")
var failed := false

func _initialize() -> void:
	exercise.call_deferred()

func check(ok: bool, message: String) -> void:
	if not ok:
		failed = true
		push_error(message)

func wait_for(predicate: Callable, message: String) -> bool:
	for i in range(160):
		if predicate.call():
			return true
		await create_timer(0.025).timeout
	check(false, message)
	return false

func exercise() -> void:
	var a = RoomScene.instantiate()
	var b = RoomScene.instantiate()
	root.add_child(a)
	root.add_child(b)
	a.nickname = "Test Hôte"
	a.lobby_mode = 1
	a.join_or_create(true)
	if not await wait_for(func(): return not a.room_state.is_empty(), "Le bouton Créer ouvre un salon."):
		quit(1)
		return
	check(str(a.room_state.code).length() == 4, "Le code créé doit avoir exactement quatre caractères.")
	b.nickname = "Test Invité"
	b.code_field = str(a.room_state.code)
	b.join_or_create(false)
	if not await wait_for(func(): return a.room_state.full and not b.room_state.is_empty(), "Le code de salon synchronise les deux écrans."):
		quit(1)
		return
	check(a.game.board_size == Vector2i(13, 13) and a.charts.size() == 2, "Les cartes 13 × 13 doivent être affichées.")
	for client in [a, b]:
		var camp: int = client.local_team()
		for row in range(1, 8):
			check(int(client.editors[camp].index) == row - 1, "Le bouton Placer passe automatiquement au prochain bateau.")
			client.room_place("A" + str(row))
			if not await wait_for(func(): return not client.waiting and client.game.data.teams[camp].fleet.size() == row, "Le bateau doit apparaître sur l’écran de son équipe."):
				quit(1)
				return
		client.send_room("ready")
		await wait_for(func(): return not client.waiting, "Le bouton Prêt doit revenir du serveur.")
	if not await wait_for(func(): return a.room_state.teams_ready.all(func(value): return value), "Les deux camps sont prêts."):
		quit(1)
		return
	if not await wait_for(func(): return b.game.data.stage == "play" and a.can_act(), "Le dernier Prêt lance automatiquement les deux écrans."):
		quit(1)
		return
	a.room_fire("B3")
	check(await wait_for(func(): return a.firing and b.firing and not a.charts[1].flight_cells.is_empty() and not b.charts[1].flight_cells.is_empty(), "Le projectile B3 doit être dessiné sur les deux cartes."), "Le projectile doit apparaître sur les deux cartes.")
	check(await wait_for(func(): return not a.firing and not b.firing and a.last_attack.get("title", "") == "B3 · TOUCHÉ" and b.last_attack.get("title", "") == "B3 · TOUCHÉ", "Le toucher doit s’afficher après l’animation."), "Le résultat doit être identique sur les deux cartes.")
	check(b.can_act() and not a.can_act(), "L’autre joueur prend la main même après un touché.")
	check(a.game.data.teams[1].fleet.is_empty(), "L’écran de l’hôte ne reçoit pas la flotte adverse.")
	if not failed:
		print("Écrans Godot : création, code, placement, projectile sur les deux écrans, B3 touché et main passée à l’adversaire.")
	quit(1 if failed else 0)
