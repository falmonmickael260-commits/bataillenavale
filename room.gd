extends "res://main.gd"
## Uses the original table's theme, assets and naval chart. The room server owns all game state.

var socket: WebSocketPeer
var room_state: Dictionary = {}
var session: Dictionary = {}
var pending_message: Dictionary = {}
var queued_view: Dictionary = {}
var hint := ""
var waiting := false
var advance_placement := false
var send_time := 0
var reconnect_at := 0
var retry_count := 0
var attack_seen := -1
var nickname := ""
var code_field := ""
var endpoint := ""
var preferred_team := 0
var lobby_mode := 0
var active_board := -1
var board_panels: Array[Control] = []
var board_tabs: Array[Button] = []
var selected_shot := ""
var shot_button: Button
var shot_hint: Label

func _ready() -> void:
	game = Rules.new(false, true)
	if OS.has_feature("web"):
		endpoint = str(JavaScriptBridge.eval("(location.protocol === 'https:' ? 'wss://' : 'ws://') + location.host + '/rooms'", true))
		var saved = JavaScriptBridge.eval("sessionStorage.getItem('bataille-navale-room-v1')", true)
		if saved is String:
			var candidate = JSON.parse_string(saved)
			if candidate is Dictionary and candidate.get("endpoint") == endpoint:
				session = candidate
	else:
		endpoint = OS.get_environment("ROOM_URL") if OS.has_environment("ROOM_URL") else "ws://127.0.0.1:8081"
		var args := OS.get_cmdline_user_args()
		for value in args:
			if value.begins_with("--room-url="):
				endpoint = value.trim_prefix("--room-url=")
	super._ready()
	if not session.is_empty():
		connect_room({"action": "resume", "code": session.code, "token": session.token})

func _exit_tree() -> void:
	if socket:
		socket.close()

func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if socket:
		socket.poll()
		var state := socket.get_ready_state()
		if state == WebSocketPeer.STATE_OPEN:
			if not pending_message.is_empty():
				socket.send_text(JSON.stringify(pending_message))
				pending_message = {}
			while socket.get_available_packet_count() > 0:
				var received = JSON.parse_string(socket.get_packet().get_string_from_utf8())
				if received is Dictionary:
					receive(received)
		elif state == WebSocketPeer.STATE_CLOSED or (state == WebSocketPeer.STATE_CONNECTING and now - send_time > 8000):
			socket.close()
			socket = null
			waiting = false
			if session.is_empty():
				hint = "Le serveur de salons est inaccessible. Vérifie son adresse."
			else:
				hint = "Connexion interrompue. Reconnexion au salon…"
				if retry_count < 4:
					reconnect_at = now + (1000 * (retry_count + 1))
			if not firing:
				refresh()
	if waiting and now - send_time > 8000:
		waiting = false
		advance_placement = false
		hint = "Pas de réponse du serveur. Réessaie."
		if not firing:
			refresh()
	if not socket and reconnect_at > 0 and now >= reconnect_at and not session.is_empty():
		reconnect_at = 0
		retry_count += 1
		connect_room({"action": "resume", "code": session.code, "token": session.token})

func write_session() -> void:
	if not OS.has_feature("web"):
		return
	if session.is_empty():
		JavaScriptBridge.eval("sessionStorage.removeItem('bataille-navale-room-v1')", true)
	else:
		JavaScriptBridge.eval("sessionStorage.setItem('bataille-navale-room-v1', %s)" % JSON.stringify(JSON.stringify(session)), true)

func connect_room(message: Dictionary) -> void:
	if waiting or not valid_endpoint():
		if not waiting:
			hint = "Indique une adresse de serveur ws:// ou wss:// valide."
			refresh()
		return
	var candidate := WebSocketPeer.new()
	candidate.inbound_buffer_size = 65536
	candidate.max_queued_packets = 32
	if candidate.connect_to_url(endpoint) != OK:
		hint = "Connexion impossible : vérifie l’adresse du serveur."
		refresh()
		return
	if socket:
		socket.close()
	socket = candidate
	pending_message = message
	waiting = true
	send_time = Time.get_ticks_msec()
	hint = "Connexion au serveur de salons…"
	if not firing:
		refresh()

func valid_endpoint() -> bool:
	var parsed := endpoint.strip_edges()
	return (parsed.begins_with("wss://") or parsed.begins_with("ws://")) and not parsed.contains(" ") and parsed.length() <= 240

func join_or_create(create: bool) -> void:
	if nickname.strip_edges().is_empty():
		hint = "Saisis ton pseudo."
		refresh()
		return
	if not create and code_field.strip_edges().length() != Rules.ROOM_CODE_LENGTH:
		hint = "Le code du salon contient quatre caractères."
		refresh()
		return
	if not session.is_empty():
		session.clear()
		write_session()
	retry_count = 0
	connect_room({"action": "create" if create else "join", "name": nickname,
		"mode": ["1v1", "2v2"][lobby_mode], "code": code_field.strip_edges().to_upper(), "team": ["", "A", "B"][preferred_team]})

func receive(message: Dictionary) -> void:
	match str(message.get("type")):
		"session":
			session = {"seat": message.seat, "code": message.code, "token": message.token, "endpoint": endpoint}
			write_session()
			retry_count = 0
			hint = ""
		"state":
			waiting = false
			if firing:
				queued_view = message
			else:
				read_view(message)
		"error":
			waiting = false
			advance_placement = false
			hint = str(message.reason)
			if hint.begins_with("Impossible de retrouver") or hint.begins_with("Partie reprise"):
				session.clear()
				room_state.clear()
				write_session()
			if not firing:
				refresh()
		"notice":
			hint = str(message.reason)

func read_view(message: Dictionary) -> void:
	var attack: Dictionary = message.get("attack", {})
	var fresh := not attack.is_empty() and int(attack.rev) > attack_seen
	var live: bool = not room_state.is_empty() and game.data.stage == "play" and charts.size() == 2
	if fresh:
		attack_seen = int(attack.rev)
		selected_shot = ""
		if live:
			play_room_attack(message, attack)
			return
	room_state = message
	game.data = message.game
	if advance_placement:
		advance_placement = false
		choose_room_element(true)
	refresh()

func play_room_attack(message: Dictionary, attack: Dictionary) -> void:
	firing = true
	var positions: Array = []
	for cell in attack.cells:
		positions.append(game.pos(cell))
	var target := 1 - int(attack.actor)
	var chart = charts[target]
	if mobile_layout:
		select_mobile_board(target)
	if narrow and is_instance_valid(scroll):
		scroll.ensure_control_visible(chart)
	play_sound(LAUNCH_SOUND)
	var flight := create_tween()
	flight.tween_method(func(t): chart.animate_shots(positions, [], t), 0.06, 1.0, 0.16 if reduced_motion else 0.48)
	await flight.finished
	room_state = message
	game.data = message.game
	var title := "TIR EN CROIX · %d CASES" % positions.size() if attack.cross else (str(attack.cells[0]) + " · " + str(SHOT_TITLES.get(attack.results[0], "TIR ENREGISTRÉ")))
	last_attack = {"title": title, "positions": positions, "actor": int(attack.actor), "target": target}
	refresh()
	chart = charts[target]
	var effect = IMPACT_SOUND if "sunk" in attack.results or "hit" in attack.results else (SPLASH_SOUND if attack.results.all(func(result): return result == "miss") else BONUS_SOUND)
	play_sound(effect)
	var impact := create_tween()
	impact.tween_method(func(t): chart.animate_shots(positions, attack.results, t), 0.32 if reduced_motion else 0.0, 1.0, 0.25 if reduced_motion else 0.6)
	await impact.finished
	firing = false
	if not queued_view.is_empty():
		var latest := queued_view
		queued_view = {}
		read_view(latest)
	else:
		if mobile_layout and can_act():
			active_board = 1 - local_team()
		refresh()

func send_room(action: String, payload: Dictionary = {}) -> void:
	if firing or waiting or room_state.is_empty():
		return
	if not socket or socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		hint = "Reconnexion nécessaire avant de jouer."
		refresh()
		return
	var request := payload.duplicate()
	request.merge({"action": action, "rev": int(room_state.rev)}, true)
	if socket.send_text(JSON.stringify(request)) != OK:
		hint = "Envoi impossible. Vérifie ta connexion."
		refresh()
		return
	hint = ""
	waiting = true
	advance_placement = action == "place"
	send_time = Time.get_ticks_msec()

func refresh() -> void:
	var scroll_position = scroll.scroll_vertical if is_instance_valid(scroll) else 0
	if not room_state.is_empty() and previous_stage != game.data.stage:
		scroll_position = 0
		active_board = local_team() if game.data.stage == "setup" else 1 - local_team()
		if game.data.stage == "finished" and not last_attack.is_empty():
			active_board = int(last_attack.target)
		previous_stage = game.data.stage
	resize_ready = true
	update_layout()
	for child in get_children():
		if child != player_audio:
			remove_child(child)
			child.queue_free()
	charts.clear()
	board_panels.clear()
	board_tabs.clear()
	shot_button = null
	shot_hint = null
	var background := ColorRect.new()
	background.color = PAPER
	background.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(background)
	background.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	if mobile_layout and not room_state.is_empty():
		scroll = null
		build_fixed_match()
		return

	scroll = ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	scroll.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = SIZE_EXPAND_FILL
	var gutter := 12 if narrow else maxi(24, int((size.x - 1320) / 2.0))
	for edge in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + edge, gutter)
	margin.add_theme_constant_override("margin_top", 10 + safe_top)
	margin.add_theme_constant_override("margin_bottom", 16 + safe_bottom)
	scroll.add_child(margin)
	page = stack(margin, 10 if mobile_layout else 12)
	build_header(room_state.is_empty() or not mobile_layout)
	if not mobile_layout:
		var navigation = stack(page, 8, not narrow)
		button(navigation, "Mode arbitre", leave_room)
		if not room_state.is_empty():
			text(navigation, "A1 À O20 · 8 BATEAUX PAR CAMP", 11, TEAL, MONO)
	if not hint.is_empty():
		text(page, hint, 13, COPPER, SANS, true)
	if room_state.is_empty():
		build_lobby()
		if mobile_layout:
			button(page, "Mode arbitre", leave_room)
	else:
		build_roster()
		if session.is_empty() or not socket or socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
			var offline = panel(page, Color("#f5f0df"), Color("#c7b691"))
			text(offline, "Connexion temporairement interrompue.", 14, COPPER, SANS, true)
			if not session.is_empty() and not waiting:
				button(offline, "Se reconnecter", func():
					retry_count = 0
					connect_room({"action": "resume", "code": session.code, "token": session.token}))
		elif game.data.stage == "setup":
			build_setup()
		else:
			build_combat()
		var boards = stack(page, 13, not narrow)
		for index in range(2):
			build_room_camp(boards, index)
		text(page, "X Bateau    + Bonus    − Malus    ✦ Surprise    × Touché    · À l’eau", 12, MUTED, MONO, true)
		if game.data.stage != "setup":
			build_log()
	scroll.set_deferred("scroll_vertical", scroll_position)

func build_fixed_match() -> void:
	var margin := MarginContainer.new()
	add_child(margin)
	margin.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 6 + safe_top)
	margin.add_theme_constant_override("margin_bottom", 6 + safe_bottom)
	page = stack(margin, 5)
	page.name = "EcranFixe"
	var connected := socket != null and socket.get_ready_state() == WebSocketPeer.STATE_OPEN
	var stage: String = game.data.stage
	var top = stack(page, 5, true)
	var back = button(top, "‹", leave_room)
	back.custom_minimum_size.x = 40
	back.tooltip_text = "Retour à l’accueil"
	var code_label = text(top, str(room_state.code), 19, TEAL, MONO)
	code_label.tooltip_text = "Code du salon"
	code_label.size_flags_horizontal = SIZE_EXPAND_FILL
	var copy = button(top, "Copier", copy_room_code)
	copy.tooltip_text = "Copier le code du salon"
	var journal = button(top, "Infos", show_room_info)
	journal.tooltip_text = "Équipes et journal de bord"
	sound_button = button(top, sound_caption(), toggle_sound)
	sound_button.custom_minimum_size.x = 44
	sound_button.tooltip_text = "Activer ou couper le son"
	for control in [copy, journal, sound_button]:
		control.add_theme_font_size_override("font_size", 14)
	var note := stage_caption(stage, connected)
	var message = text(page, note, 16, TEAL if connected else COPPER, SANS, true)
	message.name = "EtatSalon"
	if stage == "play" and not game.data.get("latest_hint", "").is_empty():
		text(page, game.data.latest_hint, 12, TEAL, SANS, true)
	if stage == "setup":
		build_fixed_placement()
	else:
		build_board_tabs()
	var boards = stack(page, 0)
	boards.size_flags_vertical = SIZE_EXPAND_FILL
	for index in range(2):
		build_room_camp(boards, index)
	if stage == "setup" or active_board < 0:
		active_board = local_team()
	select_mobile_board(active_board)
	var footer = stack(page, 7, true)
	footer.name = "CommandesFixes"
	if not connected:
		var retry = button(footer, "Se reconnecter", func():
			if not session.is_empty():
				retry_count = 0
				connect_room({"action": "resume", "code": session.code, "token": session.token})
		, true)
		retry.size_flags_horizontal = SIZE_EXPAND_FILL
		retry.disabled = waiting or session.is_empty()
	elif stage == "setup":
		build_fixed_ready(footer)
	elif stage == "finished":
		button(footer, "Nouveau salon", back_to_lobby, true).size_flags_horizontal = SIZE_EXPAND_FILL
	elif not game.data.pending.is_empty():
		build_room_effect(footer, true)
	else:
		build_fixed_fire(footer)

func stage_caption(stage: String, connected: bool) -> String:
	if not hint.is_empty():
		return hint
	if not connected:
		return "Connexion interrompue."
	if stage == "setup":
		var online := 0
		for player in room_state.players:
			if player.connected:
				online += 1
		return "%s · %d/%d connectés" % [Rules.camp(local_team()), online, int(room_state.team_limit) * 2]
	if stage == "finished":
		return Rules.camp(int(game.data.turn)) + " remporte la partie !"
	if not room_state.full:
		return "Partie en pause · un joueur est déconnecté"
	if not game.data.pending.is_empty():
		var effect: Dictionary = game.data.pending[0]
		var effect_title: String = (Rules.BONUS if effect.kind == "bonus" else Rules.MALUS)[int(effect.index)]
		return effect_title + (" · À toi" if can_act() else " · " + active_name())
	var turn := "À toi de jouer" if can_act() else "Au tour de " + active_name()
	if int(room_state.get("team_limit", 1)) == 2 and int(game.data.turn) == local_team() and not can_act():
		turn = "Tour de ton coéquipier"
	return turn if last_attack.is_empty() else str(last_attack.title) + "  ·  " + turn

func build_fixed_placement() -> void:
	var camp := local_team()
	var current: Dictionary = game.data.teams[camp]
	var editor: Dictionary = editors[camp]
	var groups := stack(page, 4, true)
	for kind in KINDS:
		var label: String = {"fleet":"Flotte", "bonus":"Bonus", "malus":"Malus"}[kind]
		var control = button(groups, "%s %d/%d" % [label, current[kind].size(), placement_list(kind).size()], func():
			editor.kind = kind
			choose_room_element()
			refresh()
		)
		control.add_theme_font_size_override("font_size", 12)
		control.size_flags_horizontal = SIZE_EXPAND_FILL
		control.toggle_mode = true
		control.set_pressed_no_signal(editor.kind == kind)
		control.add_theme_stylebox_override("pressed", style(Color("#bddcce"), TEAL, 11, 6))
	var row = stack(page, 6, true)
	build_asset_picker(row, current, editor)
	if editor.kind == "fleet":
		var direction = button(row, "↻ Vertical" if editor.vertical else "↻ Horizontal", func():
			editor.vertical = not editor.vertical
			refresh())
		direction.name = "TournerBateau"
		direction.disabled = room_state.self_ready

func build_fixed_ready(footer: Control) -> void:
	var current: Dictionary = game.data.teams[local_team()]
	var editor: Dictionary = editors[local_team()]
	var editable := not bool(room_state.self_ready)
	if editable and current[editor.kind].has(str(editor.index)):
		button(footer, "Retirer", remove_room_item)
	if editable and not game.team_ready(current):
		var quick = button(footer, "Remplir le reste", func(): send_room("auto"))
		quick.size_flags_horizontal = SIZE_EXPAND_FILL
		quick.disabled = waiting
	var ready_button = button(footer, "Annuler prêt" if room_state.self_ready else "Prêt", func(): send_room("ready"), true)
	ready_button.name = "BoutonPret"
	ready_button.size_flags_horizontal = SIZE_EXPAND_FILL
	ready_button.disabled = not game.team_ready(current) or waiting

func build_fixed_fire(footer: Control) -> void:
	shot_hint = text(footer, "", 16, MUTED, SANS, true)
	shot_hint.size_flags_horizontal = SIZE_EXPAND_FILL
	shot_button = button(footer, "Tirer", func():
		if not selected_shot.is_empty():
			room_fire(selected_shot)
			if waiting:
				shot_button.disabled = true
	, true)
	shot_button.size_flags_horizontal = SIZE_EXPAND_FILL
	update_shot_button()

func back_to_lobby() -> void:
	if socket:
		socket.close()
		socket = null
	session.clear()
	write_session()
	room_state.clear()
	game = Rules.new(false, true)
	queued_view.clear()
	last_attack.clear()
	attack_seen = -1
	active_board = -1
	selected_shot = ""
	previous_stage = ""
	hint = ""
	refresh()

func build_lobby() -> void:
	var card = panel(page)
	text(card, "Jouer entre amis" if mobile_layout else "Crée ou rejoins un salon", 28 if mobile_layout else 25, INK, SERIF, true)
	text(card, "Crée une partie ou saisis le code d’un ami." if mobile_layout else "Duel 1 contre 1 ou match 2 contre 2. Chaque équipe prépare sa flotte avec ses bonus et malus.", 16 if mobile_layout else 14, MUTED, SANS, true)
	var identity = stack(card, 6, not narrow)
	var name_input = line(identity, "Ton pseudo", nickname)
	name_input.max_length = 24
	name_input.text_changed.connect(func(value): nickname = value)
	var team_input = options(identity, ["Équipe automatique", "Équipe A", "Équipe B"], preferred_team)
	team_input.item_selected.connect(func(value): preferred_team = value)
	var create_row = stack(card, 6, not narrow)
	var mode = options(create_row, ["Duel · 1 contre 1", "Équipes · 2 contre 2"], lobby_mode)
	mode.item_selected.connect(func(value): lobby_mode = value)
	var create_button = button(create_row, "Créer un salon", join_or_create.bind(true), true)
	create_button.disabled = waiting
	var row = stack(card, 8, not mobile_layout)
	var code = line(row, "Code du salon (4 caractères)" if mobile_layout else "Code de quatre caractères", code_field)
	code.max_length = Rules.ROOM_CODE_LENGTH
	code.text_changed.connect(func(value): code_field = value)
	code.text_submitted.connect(func(_value): join_or_create(false))
	var join_button = button(row, "Rejoindre", join_or_create.bind(false), true)
	join_button.disabled = waiting
	if not OS.has_feature("web"):
		var connection = line(card, "Adresse du serveur", endpoint)
		connection.max_length = 240
		connection.text_changed.connect(func(value): endpoint = value.strip_edges())

func build_roster() -> void:
	var card = panel(page, Color("#dce8df"), Color("#b5c8bb"), 11)
	var bar = stack(card, 6, mobile_layout or not narrow)
	if mobile_layout:
		var code_box = stack(bar, 0)
		code_box.size_flags_horizontal = SIZE_EXPAND_FILL
		text(code_box, "CODE DU SALON", 13, MUTED, MONO, true)
		text(code_box, str(room_state.code), 32, TEAL, MONO)
		button(bar, "Copier", copy_room_code)
		if game.data.stage != "setup":
			return
	else:
		text(bar, "Code " + str(room_state.code), 24, TEAL, MONO)
		text(bar, "%d contre %d" % [room_state.team_limit, room_state.team_limit], 13, MUTED, MONO)
		if not narrow:
			spacer(bar)
		button(bar, "Copier le code", copy_room_code)
	var columns = stack(card, 9, mobile_layout or not narrow)
	for index in range(2):
		var roster = stack(columns, 4)
		roster.size_flags_horizontal = SIZE_EXPAND_FILL
		text(roster, ("Ton camp" if index == local_team() else "En face") if mobile_layout else Rules.camp(index) + (" · TON CAMP" if index == local_team() else ""), 15, TEAL if index == 0 else COPPER, MONO, mobile_layout)
		var count := 0
		for j in range(room_state.players.size()):
			var teammate: Dictionary = room_state.players[j]
			if int(teammate.team) == index:
				var player_status := " · déconnecté" if not teammate.connected else (" · prêt" if teammate.ready and game.data.stage == "setup" else "")
				text(roster, str(teammate.name) + (" (toi)" if j == int(room_state.seat) else "") + player_status, 14, INK, SANS, true)
				count += 1
		for _place in range(count, int(room_state.team_limit)):
			text(roster, "Place libre", 12, MUTED)
		if game.data.stage == "setup":
			text(roster, "Prête" if room_state.teams_ready[index] else "En préparation", 12, TEAL)

func local_team() -> int:
	return int(room_state.team)

func copy_room_code() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("navigator.clipboard && navigator.clipboard.writeText(%s).catch(() => {})" % JSON.stringify(str(room_state.code)), true)
	else:
		DisplayServer.clipboard_set(str(room_state.code))

func placement_list(kind: String) -> Array:
	return game.fleet_sizes if kind == "fleet" else (Rules.BONUS if kind == "bonus" else Rules.MALUS)

func build_asset_picker(parent: Control, current: Dictionary, editor: Dictionary) -> void:
	var labels := []
	var items := placement_list(editor.kind)
	for index in range(items.size()):
		var name := "Bateau %d · %d cases" % [index + 1, items[index]] if editor.kind == "fleet" else str(items[index])
		var item = current[editor.kind].get(str(index))
		if item != null:
			name += " · " + str(item.cells[0] if editor.kind == "fleet" else item)
		labels.append(name)
	var asset = options(parent, labels, int(editor.index))
	asset.name = "ChoixBateau"
	asset.size_flags_stretch_ratio = 2.0
	asset.item_selected.connect(func(index):
		editor.index = index
		var placement = current[editor.kind].get(str(index))
		if editor.kind == "fleet" and placement != null:
			editor.vertical = placement.orientation == "v"
		refresh()
	)

func build_setup() -> void:
	var camp := local_team()
	var current: Dictionary = game.data.teams[camp]
	var editor: Dictionary = editors[camp]
	var card = panel(page)
	text(card, "Prépare ta flotte", 23, INK, SERIF)
	text(card, "Choisis l’élément puis clique sur ta carte ou saisis sa case.", 13, MUTED, SANS, true)
	var selector = stack(card, 6, true)
	var category = options(selector, ["Flotte", "Bonus", "Malus"], KINDS.find(editor.kind))
	category.item_selected.connect(func(index):
		editor.kind = KINDS[index]
		choose_room_element()
		refresh()
	)
	build_asset_picker(selector, current, editor)
	var row = stack(card, 6, true)
	var cell = line(row, "Ex. B3")
	cell.max_length = 5
	cell.text_changed.connect(func(value): room_hover(game.pos(value), camp))
	if editor.kind == "fleet":
		var direction = options(row, ["Horizontal", "Vertical"], 1 if editor.vertical else 0)
		direction.item_selected.connect(func(index): editor.vertical = index == 1)
	button(row, "Placer", func(): room_place(cell.text), true).disabled = room_state.self_ready
	cell.text_submitted.connect(room_place)
	var controls = stack(card, 6, true)
	build_fixed_ready(controls)

func choose_room_element(continue_categories: bool = false) -> void:
	if room_state.is_empty():
		return
	var camp := local_team()
	var editor: Dictionary = editors[camp]
	var fields: Dictionary = game.data.teams[camp]
	for offset in range(KINDS.size()):
		var kind: String = KINDS[(KINDS.find(editor.kind) + offset) % KINDS.size()]
		# An explicit category remains selected so an existing item can be moved.
		if offset > 0 and not continue_categories:
			break
		for i in range(placement_list(kind).size()):
			if not fields[kind].has(str(i)):
				editor.kind = kind
				editor.index = i
				return
	editor.index = mini(int(editor.index), placement_list(editor.kind).size() - 1)

func room_place(cell: String) -> void:
	if room_state.self_ready:
		return
	var editor: Dictionary = editors[local_team()]
	send_room("place", {"kind": editor.kind, "index": editor.index, "vertical": editor.vertical, "cell": cell})

func remove_room_item() -> void:
	var editor: Dictionary = editors[local_team()]
	send_room("remove", {"kind": editor.kind, "index": editor.index})

func can_act() -> bool:
	return bool(room_state.get("full", false)) and int(room_state.get("seat", -1)) == int(room_state.get("active", -2)) and not firing

func build_combat() -> void:
	var card = panel(page, Color("#f5f0df"), Color("#c7b691"))
	if not last_attack.is_empty():
		text(card, last_attack.title, 19, INK, MONO, true)
	if game.data.stage == "finished":
		text(card, Rules.camp(int(game.data.turn)) + " remporte la partie", 25, TEAL, SERIF, true)
		text(card, "Les huit bateaux adverses ont été coulés.", 13, MUTED)
		return
	if not room_state.full:
		text(card, "Partie en pause : attends la reconnexion du joueur.", 16, COPPER, SANS, true)
		return
	var who := int(room_state.active)
	if who >= 0 and who < room_state.players.size():
		var active: Dictionary = room_state.players[who]
		var title := "À toi de jouer" if can_act() else "Au tour de " + str(active.name)
		text(card, title, 24, TEAL, SERIF, true)
	if not game.data.pending.is_empty():
		build_room_effect(card, false)
		return
	if can_act() and not mobile_layout:
		var actions = stack(card, 7, true)
		var shot = line(actions, "Coordonnée · B3")
		shot.max_length = 5
		button(actions, "Tirer", func(): room_fire(shot.text), true)
		shot.text_submitted.connect(room_fire)
		text(card, "Clique aussi directement sur la grille adverse.", 12, MUTED)

func room_fire(cell: String) -> void:
	if can_act() and game.data.pending.is_empty():
		send_room("fire", {"cell": cell})

func build_room_camp(parent: Control, index: int) -> void:
	var own := index == local_team()
	var preparing: bool = game.data.stage == "setup"
	var color := TEAL if index == 0 else COPPER
	var box = panel(parent, CARD, color, 5 if mobile_layout else 10)
	board_panels.append(box.get_parent())
	if mobile_layout:
		board_panels[-1].size_flags_vertical = SIZE_EXPAND_FILL
	if not mobile_layout:
		text(box, Rules.camp(index) + (" · Ta flotte" if own else " · Adversaire"), 23, color, SERIF, true)
	var counters: Dictionary = room_state.counts[index]
	var number: int = game.fleet_sizes.size()
	if not mobile_layout:
		text(box, ("%d/%d bateaux placés" % [counters.fleet, number]) if preparing else ("%d/%d bateaux à flot" % [counters.afloat, number]), 11, color, MONO)
	var chart = Chart.new()
	chart.game = game
	chart.camp_index = index
	if mobile_layout:
		chart.compact_height = 126
		chart.fixed_square = true
		chart.size_flags_vertical = SIZE_EXPAND_FILL
		if not own and not selected_shot.is_empty():
			chart.selection = [selected_shot]
	chart.revealed = own
	chart.interactive = (own and preparing) or (not own and game.data.stage == "play" and can_act())
	chart.accent = Color("#93eee0") if index == 0 else Color("#ffcf90")
	chart.cell_chosen.connect(room_click.bind(index))
	chart.cell_hovered.connect(room_hover.bind(index))
	if last_attack.get("target", -1) == index:
		chart.last_cells = last_attack.positions
	box.add_child(chart)
	charts.append(chart)

func room_click(cell: Vector2i, index: int) -> void:
	if game.data.stage == "setup" and index == local_team():
		room_place(game.coords(cell))
	elif index != local_team() and can_act():
		if not game.data.pending.is_empty():
			if effect_uses_grid():
				selected_shot = game.coords(cell)
				var effect_index := int(game.data.pending[0].index)
				var side := 10 if effect_index == 1 else (3 if effect_index == 2 else 1)
				charts[index].selection = game.area(cell, Vector2i(side, side))
				charts[index].queue_redraw()
				update_shot_button()
			return
		if mobile_layout:
			var target: String = game.coords(cell)
			if game.data.teams[index].shots.has(target):
				if is_instance_valid(shot_hint):
					shot_hint.text = "Déjà visée"
				return
			selected_shot = target
			charts[index].selection = [selected_shot]
			charts[index].queue_redraw()
			update_shot_button()
		else:
			room_fire(game.coords(cell))

func room_hover(cell: Vector2i, index: int) -> void:
	if game.data.stage != "setup" or index != local_team() or charts.size() <= index:
		return
	var editor: Dictionary = editors[index]
	charts[index].selection = game.footprint(editor.kind, editor.index, cell, editor.vertical)
	charts[index].queue_redraw()

func build_board_tabs() -> void:
	var row = stack(page, 8, true)
	for index in range(2):
		var tab = button(row, "Ta flotte" if index == local_team() else "Adversaire", func():
			if not firing:
				select_mobile_board(index)
		)
		tab.toggle_mode = true
		tab.size_flags_horizontal = SIZE_EXPAND_FILL
		tab.add_theme_stylebox_override("pressed", style(Color("#bddcce"), TEAL, 11, 9))
		board_tabs.append(tab)

func select_mobile_board(index: int) -> void:
	active_board = index
	for i in range(board_panels.size()):
		board_panels[i].visible = i == index
	for i in range(board_tabs.size()):
		board_tabs[i].set_pressed_no_signal(i == index)
	update_shot_button()

func update_shot_button() -> void:
	if not is_instance_valid(shot_hint) or not is_instance_valid(shot_button):
		return
	shot_hint.text = ("Choisis une case" if selected_shot.is_empty() else "Cible : " + selected_shot) if can_act() else ("Tir en cours" if firing else "Tour adverse")
	if not game.data.pending.is_empty():
		shot_button.text = "Appliquer" if selected_shot.is_empty() else "Valider " + selected_shot
	else:
		shot_button.text = "Tirer" if selected_shot.is_empty() else "Tirer " + selected_shot
	shot_button.disabled = not can_act() or selected_shot.is_empty() or waiting

func leave_room() -> void:
	if firing:
		return
	get_tree().change_scene_to_file("res://main.tscn")

func active_name() -> String:
	var active := int(room_state.get("active", -1))
	return str(room_state.players[active].name) if active >= 0 and active < room_state.players.size() else "autre camp"

func effect_uses_grid() -> bool:
	return not game.data.pending.is_empty() and game.data.pending[0].kind == "bonus" and int(game.data.pending[0].index) in [1, 2, 4]

func build_room_effect(parent: Control, touch: bool) -> void:
	var effect: Dictionary = game.data.pending[0]
	var index := int(effect.index)
	if not touch:
		text(parent, (Rules.BONUS if effect.kind == "bonus" else Rules.MALUS)[index], 19, TEAL, SERIF)
	if not can_act():
		text(parent, "Effet en cours · " + active_name(), 13, MUTED, SANS, true)
		return
	if touch and effect_uses_grid():
		shot_hint = text(parent, "", 13, MUTED, SANS, true)
		shot_hint.size_flags_horizontal = SIZE_EXPAND_FILL
		shot_button = button(parent, "Appliquer", func(): submit_effect(selected_shot), true)
		update_shot_button()
		if selected_shot.is_empty():
			shot_hint.text = "Choisis le centre sur la carte" if index == 4 else "Touche le coin supérieur gauche"
		return
	if not touch:
		text(parent, Rules.DESCRIPTIONS[effect.kind][index], 13, MUTED, SANS, true)
	var row = parent if touch else stack(parent, 5, true)
	if effect_uses_grid():
		var coord_field = line(row, "Case centrale" if index == 4 else "Coin du carré", selected_shot)
		coord_field.max_length = 5
		button(row, "Appliquer", func(): submit_effect(coord_field.text), true)
		coord_field.text_submitted.connect(submit_effect)
		return
	var values := []
	if effect.kind == "malus" and index == 3:
		values = game.intact_rows(local_team())
	elif effect.kind == "malus" and index == 4:
		for letter in game.letters:
			values.append(letter)
	if not values.is_empty():
		var choice = options(row, values)
		choice.tooltip_text = "Ligne à révéler" if index == 3 else "Colonne interdite"
		button(row, "Valider", func(): submit_effect(str(values[choice.selected])), true)
	else:
		button(row, "Appliquer", submit_effect.bind(""), true).size_flags_horizontal = SIZE_EXPAND_FILL

func submit_effect(value: String) -> void:
	if can_act():
		send_room("resolve", {"value": value})
		if waiting:
			selected_shot = ""
			update_shot_button()

func show_room_info() -> void:
	if firing:
		return
	var dialog := AcceptDialog.new()
	dialog.title = "Équipage et journal"
	dialog.ok_button_text = "Fermer"
	add_child(dialog)
	var scrollbox := ScrollContainer.new()
	scrollbox.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	dialog.add_child(scrollbox)
	var body = stack(scrollbox, 8)
	body.size_flags_horizontal = SIZE_EXPAND_FILL
	text(body, "%d contre %d · %s" % [room_state.team_limit, room_state.team_limit, Rules.camp(local_team())], 20, TEAL, SERIF, true)
	for index in range(2):
		text(body, Rules.camp(index), 16, INK, SERIF)
		for player in room_state.players:
			if int(player.team) == index:
				text(body, player.name + (" · prêt" if player.ready else "") + (" · hors ligne" if not player.connected else ""), 13, MUTED, SANS, true)
	if not game.data.latest_hint.is_empty():
		text(body, game.data.latest_hint, 15, TEAL, SANS, true)
	for event in game.data.log:
		text(body, event, 13, MUTED, SANS, true)
	button(body, "Quitter le salon", confirm_leave_room)
	button(body, "Règles du jeu", func():
		dialog.queue_free()
		show_rules()
	)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered(Vector2i(mini(475, int(size.x) - 25), mini(510, int(size.y) - 35)))

func confirm_leave_room() -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = "Quitter le salon ?"
	dialog.dialog_text = "Si la partie est en cours, les autres joueurs devront créer un nouveau salon."
	dialog.ok_button_text = "Quitter"
	dialog.cancel_button_text = "Rester"
	add_child(dialog)
	dialog.confirmed.connect(back_to_lobby)
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()
