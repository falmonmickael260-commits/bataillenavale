extends SceneTree
## Smoke test of the actual Godot room screen against a running gateway.

const RoomScene = preload("res://room.tscn")
var failed := false
var test_mobile := "--mobile" in OS.get_cmdline_user_args()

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

func add_client(width: int):
	var client = RoomScene.instantiate()
	if test_mobile:
		var frame := SubViewport.new()
		frame.size = Vector2i(width, 510 if width == 320 else 740)
		frame.disable_3d = true
		root.add_child(frame)
		frame.add_child(client)
	else:
		root.add_child(client)
	return client

func visible_width(node: Node, limit: float) -> void:
	if node is Control and node.is_visible_in_tree() and not node is ScrollBar:
		check(node.get_global_rect().end.x <= limit + 1.0, "Contrôle hors écran à %d px : %s (%s)" % [int(limit), node.name, node.get_global_rect()])
	for child in node.get_children():
		visible_width(child, limit)

func assert_full_screen(client: Control) -> void:
	var size_px: Vector2i = client.get_viewport().size
	check(client.get_node_or_null("EcranFixe") != null or client.find_child("EcranFixe", true, false) != null, "Le salon mobile utilise un écran fixe.")
	check(not is_instance_valid(client.scroll), "Il ne doit exister aucun défilement dans le salon mobile.")
	for control in client.page.find_children("*", "Control", true, false):
		if control.is_visible_in_tree() and not control is ScrollBar:
			var rect: Rect2 = control.get_global_rect()
			check(rect.position.y >= -1.0 and rect.end.y <= float(size_px.y) + 1.0, "Contrôle hors écran à %d px : %s (%s)" % [size_px.y, control.name, rect])
	visible_width(client.page, size_px.x)

func exercise() -> void:
	var a = add_client(320)
	var b = add_client(390)
	if test_mobile:
		await process_frame
		await process_frame
		check(a.mobile_layout and b.mobile_layout, "Les deux tailles de téléphone doivent utiliser le mode mobile.")
		visible_width(a.page, 320)
		visible_width(b.page, 390)
	a.nickname = "Test Hôte"
	a.lobby_mode = 0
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
	check(a.game.board_size == Vector2i(15, 20) and a.charts.size() == 2, "Les cartes 15 × 20 doivent être disponibles.")
	if test_mobile:
		await process_frame
		await process_frame
		check(a.board_panels[0].visible and not a.board_panels[1].visible, "La préparation n’affiche que notre grille.")
		check(b.board_panels[1].visible and not b.board_panels[0].visible, "L’invité ne voit que sa propre grille.")
		assert_full_screen(a)
		assert_full_screen(b)
		var orientation = a.page.find_child("TournerBateau", true, false)
		var ready = a.page.find_child("BoutonPret", true, false)
		check(orientation != null and ready != null and ready.disabled, "Orientation et Prêt sont visibles sans défiler.")
		orientation.pressed.emit()
		check(bool(a.editors[0].vertical), "Le bateau peut tourner sans masquer le plateau.")
		a.page.find_child("TournerBateau", true, false).pressed.emit()
	for client in [a, b]:
		var camp: int = client.local_team()
		for row in range(1, 9):
			check(int(client.editors[camp].index) == row - 1, "Le bouton Placer passe automatiquement au prochain bateau.")
			if test_mobile:
				client.room_click(Vector2i(0, row - 1), camp)
			else:
				client.room_place("A" + str(row))
			if not await wait_for(func(): return not client.waiting and client.game.data.teams[camp].fleet.size() == row, "Le bateau doit apparaître sur l’écran de son équipe."):
				quit(1)
				return
		client.send_room("auto")
		if not await wait_for(func(): return not client.waiting and client.game.team_ready(client.game.data.teams[camp]), "Le placement rapide complète les bonus et malus."):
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
	if test_mobile:
		await process_frame
		await process_frame
		check(not a.board_panels[0].visible and a.board_panels[1].visible, "L’onglet Adversaire s’ouvre au début de la partie.")
		check(a.shot_button.get_combined_minimum_size().y >= 48, "Les commandes tactiles mesurent au moins 48 pixels.")
		a.select_mobile_board(0)
		check(a.board_panels[0].visible and not a.board_panels[1].visible, "Le bouton Ta flotte change d’onglet.")
		a.select_mobile_board(1)
		a.room_click(Vector2i(1, 2), 1)
		check(a.selected_shot == "B3" and a.last_attack.is_empty() and not a.waiting, "Un toucher sélectionne B3 sans dépenser le tir.")
		check(a.shot_button.text == "Tirer B3" and not a.shot_button.disabled, "Le bouton affiche la bonne case.")
		assert_full_screen(a)
		assert_full_screen(b)
		a.shot_button.pressed.emit()
	else:
		a.room_fire("B3")
	check(await wait_for(func(): return a.firing and b.firing and not a.charts[1].flight_cells.is_empty() and not b.charts[1].flight_cells.is_empty(), "Le projectile B3 doit être dessiné sur les deux cartes."), "Le projectile doit apparaître sur les deux cartes.")
	check(await wait_for(func(): return not a.firing and not b.firing and a.last_attack.get("title", "") == "B3 · TOUCHÉ" and b.last_attack.get("title", "") == "B3 · TOUCHÉ", "Le toucher doit s’afficher après l’animation."), "Le résultat doit être identique sur les deux cartes.")
	check(b.can_act() and not a.can_act(), "L’autre joueur prend la main même après un touché.")
	check(a.game.data.teams[1].fleet.is_empty(), "L’écran de l’hôte ne reçoit pas la flotte adverse.")
	if not failed:
		print("Écrans Godot : création, placement, tir B3 et main passée à l’adversaire.")
		if test_mobile:
			print("Mobile 320 × 510 et 390 × 740 : placement des 8 bateaux, rotation, Prêt et tir sur un écran fixe, aucun débordement.")
	quit(1 if failed else 0)
