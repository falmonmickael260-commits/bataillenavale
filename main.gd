extends Control

const Rules = preload("res://rules.gd")
const Chart = preload("res://chart.gd")
const SANS = preload("res://assets/DejaVuSans.ttf")
const SERIF = preload("res://assets/DejaVuSerif-Bold.ttf")
const MONO = preload("res://assets/DejaVuSansMono.ttf")
const HERO = preload("res://assets/fregate.webp")
const PAPER = Color("#e8ebe4")
const CARD = Color("#f8f6ee")
const INK = Color("#17313a")
const MUTED = Color("#495e61")
const BORDER = Color("#bcc9bf")
const TEAL = Color("#226e6c")
const COPPER = Color("#8d5434")
const KINDS = ["fleet", "bonus", "malus"]

const SHOT_TITLES = {
	"miss": "À L’EAU", "hit": "TOUCHÉ", "sunk": "COULÉ",
	"bonus": "BONUS", "malus": "MALUS", "surprise": "BONUS SURPRISE"
}
const LAUNCH_SOUND = preload("res://assets/depart.wav")
const SPLASH_SOUND = preload("res://assets/eau.wav")
const IMPACT_SOUND = preload("res://assets/impact.wav")
const BONUS_SOUND = preload("res://assets/bonus.wav")

var game = Rules.new()
var editors: Array[Dictionary] = [
	{"kind": "fleet", "index": 0, "vertical": false},
	{"kind": "fleet", "index": 0, "vertical": false}
]
var revealed = [false, false]
var scroll: ScrollContainer
var page: VBoxContainer
var charts: Array = []
var notices: Array = []
var main_notice: Label
var narrow := false
var previous_stage := ""
var resize_ready := false
var firing := false
var sound_enabled := true
var player_audio: AudioStreamPlayer
var sound_button: Button
var last_attack: Dictionary = {}
var reduced_motion := false

func _ready() -> void:
	theme = build_theme()
	player_audio = AudioStreamPlayer.new()
	player_audio.volume_db = -13
	add_child(player_audio)
	if OS.has_feature("web"):
		reduced_motion = bool(JavaScriptBridge.eval("window.matchMedia('(prefers-reduced-motion: reduce)').matches", true))
	refresh()
	resized.connect(on_resize)

func on_resize() -> void:
	if not firing and (not resize_ready or narrow != (size.x < 860)):
		refresh()

func style(fill: Color, stroke: Color = Color.TRANSPARENT, radius: int = 7, padding: int = 8) -> StyleBoxFlat:
	var s = StyleBoxFlat.new()
	s.bg_color = fill
	s.border_color = stroke
	s.set_border_width_all(0 if stroke == Color.TRANSPARENT else 1)
	s.set_corner_radius_all(radius)
	for side in [SIDE_TOP, SIDE_LEFT, SIDE_RIGHT, SIDE_BOTTOM]:
		s.set_content_margin(side, padding)
	return s

func build_theme() -> Theme:
	var t = Theme.new()
	t.default_font = SANS
	t.default_font_size = 14
	for type in ["Button", "OptionButton", "LineEdit", "PopupMenu", "Label"]:
		for state in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color"]:
			t.set_color(state, type, INK)
		t.set_color("font_disabled_color", type, Color("#6a7c7d"))
	for type in ["Button", "OptionButton"]:
		t.set_stylebox("normal", type, style(Color("#edece1"), BORDER, 5))
		t.set_stylebox("hover", type, style(Color("#dbe9df"), TEAL, 5))
		t.set_stylebox("pressed", type, style(Color("#cce1da"), TEAL, 5))
		t.set_stylebox("disabled", type, style(Color("#eeeee8"), BORDER, 5))
		t.set_stylebox("focus", type, style(Color.TRANSPARENT, TEAL, 5))
	t.set_stylebox("normal", "LineEdit", style(Color("#fffcf3"), BORDER, 5))
	t.set_stylebox("focus", "LineEdit", style(Color.TRANSPARENT, TEAL, 5))
	t.set_color("caret_color", "LineEdit", INK)
	t.set_color("font_placeholder_color", "LineEdit", MUTED)
	t.set_stylebox("panel", "PopupMenu", style(CARD, BORDER, 7))
	t.set_stylebox("hover", "PopupMenu", style(Color("#d4e5dc"), Color.TRANSPARENT, 4))
	t.set_stylebox("panel", "AcceptDialog", style(CARD, BORDER, 9, 15))
	return t

func text(parent: Control, content: String, font_size: int = 14, color: Color = INK, font: Font = SANS, wrap: bool = false) -> Label:
	var label = Label.new()
	label.text = content
	label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label

func button(parent: Control, caption: String, action: Callable, strong: bool = false) -> Button:
	var node = Button.new()
	node.text = caption
	node.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if strong:
		node.add_theme_stylebox_override("normal", style(Color("#184b52"), Color("#123e43"), 5, 9))
		node.add_theme_stylebox_override("hover", style(TEAL, Color("#123e43"), 5, 9))
		node.add_theme_stylebox_override("pressed", style(Color("#123c43"), Color("#123e43"), 5, 9))
		for key in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color"]:
			node.add_theme_color_override(key, Color("#fff9e8"))
	node.pressed.connect(action)
	parent.add_child(node)
	return node

func stack(parent: Control, gap: int, horizontal: bool = false) -> BoxContainer:
	var node = HBoxContainer.new() if horizontal else VBoxContainer.new()
	node.add_theme_constant_override("separation", gap)
	parent.add_child(node)
	return node

func panel(parent: Control, fill: Color = CARD, stroke: Color = BORDER, margin: int = 12) -> VBoxContainer:
	var plate = PanelContainer.new()
	plate.add_theme_stylebox_override("panel", style(fill, stroke, 8, margin))
	plate.size_flags_horizontal = SIZE_EXPAND_FILL
	parent.add_child(plate)
	return stack(plate, 8)

func spacer(parent: Control) -> void:
	var blank = Control.new()
	blank.size_flags_horizontal = SIZE_EXPAND_FILL
	parent.add_child(blank)

func line(parent: Control, placeholder: String, value: String = "") -> LineEdit:
	var field = LineEdit.new()
	field.placeholder_text = placeholder
	field.text = value
	field.max_length = 40
	field.size_flags_horizontal = SIZE_EXPAND_FILL
	field.custom_minimum_size.x = 62
	parent.add_child(field)
	return field

func options(parent: Control, entries: Array, selected: int = 0) -> OptionButton:
	var field = OptionButton.new()
	field.size_flags_horizontal = SIZE_EXPAND_FILL
	field.fit_to_longest_item = false
	field.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	for entry in entries:
		field.add_item(str(entry))
	field.select(mini(selected, entries.size() - 1))
	parent.add_child(field)
	return field

func refresh() -> void:
	var scroll_position = scroll.scroll_vertical if is_instance_valid(scroll) else 0
	if previous_stage != game.data.stage:
		scroll_position = 0
		previous_stage = game.data.stage
	resize_ready = true
	narrow = size.x < 860
	for child in get_children():
		if child != player_audio:
			remove_child(child)
			child.queue_free()
	charts.clear()
	notices.clear()
	main_notice = null
	var background = ColorRect.new()
	background.color = PAPER
	background.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(background)
	background.set_anchors_and_offsets_preset(PRESET_FULL_RECT)

	scroll = ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	scroll.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var margin = MarginContainer.new()
	margin.size_flags_horizontal = SIZE_EXPAND_FILL
	var gutter = 12 if narrow else maxi(24, int((size.x - 1320) / 2.0))
	margin.add_theme_constant_override("margin_left", gutter)
	margin.add_theme_constant_override("margin_right", gutter)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 20)
	scroll.add_child(margin)
	page = stack(margin, 12)
	build_header()
	var invite = panel(page, Color("#dce8df"), Color("#b5c8bb"), 10)
	var online = stack(invite, 8, not narrow)
	text(online, "Salon privé · 1 contre 1 ou 2 contre 2", 19, INK, SERIF)
	if not narrow:
		spacer(online)
	button(online, "Jouer en ligne", open_room, true)
	build_phase()
	if game.data.stage != "setup":
		build_fire_console()
	var boards = stack(page, 13, not narrow)
	for index in range(2):
		build_camp(boards, index)
	text(page, "X Bateau     + Bonus     − Malus     ✦ Surprise     × Touché     · À l’eau", 12, MUTED, MONO, true)
	if game.data.stage != "setup":
		build_log()
	var footer = stack(page, 6, true)
	text(footer, "PARTIE ENREGISTRÉE SUR CET APPAREIL", 10, MUTED, MONO)
	spacer(footer)
	button(footer, "Nouvelle partie", confirm_reset)
	scroll.set_deferred("scroll_vertical", scroll_position)

func build_header() -> void:
	var top = stack(page, 8, true)
	text(top, "TABLE DE NAVIGATION", 12, TEAL, MONO)
	spacer(top)
	sound_button = button(top, "Son activé" if sound_enabled else "Son coupé", toggle_sound)
	button(top, "Règles du jeu", show_rules)
	var banner = Control.new()
	banner.custom_minimum_size.y = 148 if narrow else 172
	banner.clip_contents = true
	page.add_child(banner)
	var picture = TextureRect.new()
	picture.texture = HERO
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	picture.mouse_filter = MOUSE_FILTER_IGNORE
	banner.add_child(picture)
	picture.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var gradient = Gradient.new()
	gradient.colors = PackedColorArray([Color("#082733"), Color("#082733e8"), Color("#0d283640")])
	gradient.offsets = PackedFloat32Array([0.0, 0.41, 1.0])
	var texture = GradientTexture2D.new()
	texture.gradient = gradient
	var shade = TextureRect.new()
	shade.texture = texture
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.mouse_filter = MOUSE_FILTER_IGNORE
	banner.add_child(shade)
	shade.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var caption = VBoxContainer.new()
	caption.position = Vector2(17, 26) if narrow else Vector2(30, 28)
	caption.add_theme_constant_override("separation", 8)
	banner.add_child(caption)
	text(caption, "SALON PRIVÉ · DUEL OU ÉQUIPES" if game.competitive else "MAÎTRE DU JEU", 11, Color("#f4cd90"), MONO)
	text(caption, "Bataille navale", 31 if narrow else 52, Color("#fff6e3"), SERIF)
	text(caption, "Grilles de A à %s · Lignes 01 à %02d" % [game.letters[-1], game.board_size.y], 11 if narrow else 13, Color("#e0ece9"), MONO)

func build_phase() -> void:
	var phase = panel(page, Color("#dce8df"), Color("#b5c8bb"), 10)
	var row = stack(phase, 7, not narrow)
	if game.data.stage == "setup":
		text(row, "Préparation des camps", 22, INK, SERIF)
	else:
		text(row, "Bataille en cours" if game.data.stage == "play" else "Partie terminée", 22, INK, SERIF)
	var actions = row if not narrow else stack(phase, 7, true)
	if not narrow:
		spacer(actions)
	if game.data.stage == "setup":
		var start = button(actions, "Lancer la partie", start_game, true)
		start.disabled = not game.ready_to_start()
	if not game.history.is_empty():
		button(actions, "Annuler", undo)
	if game.data.stage == "setup":
		text(phase, "Place 8 bateaux, 6 bonus et 5 malus dans chaque camp.", 12, MUTED, SANS, true)

func start_game() -> void:
	game.start()
	revealed = [false, false]
	refresh()

func undo() -> void:
	if firing:
		return
	last_attack.clear()
	game.undo()
	revealed = [false, false]
	refresh()

func build_camp(parent: Control, index: int) -> void:
	var current = game.data.teams[index]
	var preparing = game.data.stage == "setup"
	var target = game.data.stage == "play" and game.data.pending.is_empty() and index != int(game.data.turn)
	var color = TEAL if index == 0 else COPPER
	var camp_panel = panel(parent, CARD, color if target or preparing else BORDER, 10)
	var top = stack(camp_panel, 5, true)
	text(top, Rules.camp(index), 28, color, SERIF)
	spacer(top)
	if not preparing:
		button(top, "Masquer" if revealed[index] else "Afficher la flotte", toggle_fleet.bind(index))
	var counts = "%d/8 bateaux · %d/6 bonus · %d/5 malus" % [current.fleet.size(), current.bonus.size(), current.malus.size()]
	if not preparing:
		counts = "%d/8 bateaux à flot" % game.afloat(index)
		if target:
			counts += " · CIBLE DU TOUR"
	text(camp_panel, counts, 11, color, MONO)
	if last_attack.get("target", -1) == index:
		text(camp_panel, last_attack.title, 12, color, MONO, true)
	if preparing:
		build_editor(camp_panel, index)
	elif not current.players.is_empty():
		text(camp_panel, " · ".join(current.players), 12, MUTED, SANS, true)
	var chart = Chart.new()
	chart.game = game
	chart.camp_index = index
	chart.revealed = preparing or revealed[index]
	chart.interactive = preparing or target
	if last_attack.get("target", -1) == index:
		chart.last_cells = last_attack.positions
	chart.accent = Color("#93eee0") if index == 0 else Color("#ffcf90")
	chart.cell_chosen.connect(select_cell.bind(index))
	chart.cell_hovered.connect(hover_cell.bind(index))
	camp_panel.add_child(chart)
	charts.append(chart)
	if preparing:
		build_players(camp_panel, index)

func toggle_fleet(index: int) -> void:
	if firing:
		return
	revealed[index] = not revealed[index]
	refresh()

func build_editor(container: Control, index: int) -> void:
	var current = game.data.teams[index]
	var editor = editors[index]
	var kind = editor.kind
	var items = Rules.FLEET if kind == "fleet" else (Rules.BONUS if kind == "bonus" else Rules.MALUS)
	var selector = stack(container, 5, true)
	var mode = options(selector, ["Bateaux", "Bonus", "Malus"], KINDS.find(kind))
	mode.item_selected.connect(change_mode.bind(index))
	var entries = []
	for n in range(items.size()):
		var details = "Bateau %d · %d cases" % [n + 1, items[n]] if kind == "fleet" else items[n]
		var placement = current[kind].get(str(n))
		if placement != null:
			details += " · " + (placement.cells[0] + "–" + placement.cells[-1] if kind == "fleet" else placement)
		entries.append(details)
	var asset = options(selector, entries, editor.index)
	asset.size_flags_stretch_ratio = 2.3
	asset.item_selected.connect(pick_asset.bind(index))
	var selected = current[kind].get(str(editor.index))
	var position = ""
	var owner_name = ""
	if selected != null:
		position = selected.cells[0] if kind == "fleet" else selected
		if kind == "fleet":
			owner_name = selected.owner
	var command = stack(container, 5, true)
	var coordinate = line(command, "Ex. B4", position)
	coordinate.max_length = 5
	coordinate.text_changed.connect(preview_text.bind(index))
	var owner_menu: OptionButton
	if kind == "fleet":
		var direction = options(command, ["Horizontal →", "Vertical ↓"], 1 if editor.vertical else 0)
		direction.item_selected.connect(set_direction.bind(index))
	button(command, "Placer", func(): submit_place(index, coordinate.text), true)
	var lower = stack(container, 5, true)
	if kind == "fleet" and not current.players.is_empty():
		var names = ["Aucun joueur"] + current.players
		owner_menu = options(lower, names, maxi(0, names.find(owner_name)))
		owner_menu.name = "Joueur"
		owner_menu.tooltip_text = "Joueur associé au bateau"
		owner_menu.set_meta("camp", index)
	else:
		text(lower, "Saisis la case ou clique sur la carte.", 11, MUTED, SANS, true).size_flags_horizontal = SIZE_EXPAND_FILL
	if selected != null:
		button(lower, "Retirer", remove_item.bind(index))
	var notice = text(container, game.status if index == last_camp else "", 12, COPPER if game.error else TEAL, SANS, true)
	notices.append(notice)
	coordinate.name = "Coordonnee"
	coordinate.text_submitted.connect(func(value): submit_place(index, value))

var last_camp := 0

func build_players(container: Control, index: int) -> void:
	text(container, "Joueurs", 16, INK, SERIF)
	var current = game.data.teams[index]
	for player in current.players:
		var chip = stack(container, 4, true)
		text(chip, player, 13, INK, SANS, true).size_flags_horizontal = SIZE_EXPAND_FILL
		button(chip, "Retirer", remove_player.bind(index, player))
	var row = stack(container, 5, true)
	var field = line(row, "Nom du joueur")
	field.text_submitted.connect(func(value): add_player(index, value))
	button(row, "Ajouter", func(): add_player(index, field.text))

func add_player(index: int, value: String) -> void:
	last_camp = index
	if game.add_player(index, value):
		refresh()
	else:
		update_notice(notices[index])

func remove_player(index: int, player: String) -> void:
	last_camp = index
	game.remove_player(index, player)
	refresh()

func change_mode(value: int, index: int) -> void:
	editors[index].kind = KINDS[value]
	choose_empty(index)
	refresh()

func choose_empty(index: int) -> void:
	var editor = editors[index]
	var kind = editor.kind
	var count = 8 if kind == "fleet" else (6 if kind == "bonus" else 5)
	editor.index = 0
	for n in range(count):
		if not game.data.teams[index][kind].has(str(n)):
			editor.index = n
			break

func pick_asset(value: int, index: int) -> void:
	var editor = editors[index]
	editor.index = value
	var ship = game.data.teams[index].fleet.get(str(value))
	if editor.kind == "fleet" and ship != null:
		editor.vertical = ship.orientation == "v"
	refresh()

func set_direction(value: int, index: int) -> void:
	editors[index].vertical = value == 1

func remove_item(index: int) -> void:
	var editor = editors[index]
	last_camp = index
	game.remove(index, editor.kind, editor.index)
	refresh()

func preview_text(value: String, index: int) -> void:
	hover_cell(game.pos(value), index)

func hover_cell(cell: Vector2i, index: int) -> void:
	if game.data.stage != "setup":
		return
	var editor = editors[index]
	charts[index].selection = game.footprint(editor.kind, editor.index, cell, editor.vertical)
	charts[index].queue_redraw()

func select_cell(cell: Vector2i, index: int) -> void:
	if game.data.stage == "setup":
		submit_place(index, game.coords(cell))
	else:
		make_shot(game.coords(cell))

func submit_place(index: int, value: String) -> void:
	last_camp = index
	var editor = editors[index]
	var owner = ""
	var card = charts[index].get_parent()
	var field = card.find_child("Joueur", true, false)
	if field and field.selected > 0:
		owner = game.data.teams[index].players[field.selected - 1]
	if game.place(index, editor.kind, editor.index, game.pos(value), editor.vertical, owner):
		choose_empty(index)
		refresh()
	else:
		update_notice(notices[index])

func update_notice(label: Label) -> void:
	if is_instance_valid(label):
		label.text = game.status
		label.add_theme_color_override("font_color", COPPER if game.error else TEAL)

func build_fire_console() -> void:
	var command = panel(page, Color("#f5f0df"), Color("#c7b691"), 12)
	var turn = int(game.data.turn)
	if not last_attack.is_empty():
		var result_row = panel(command, Color("#ede5ca"), Color("#c4ab70"), 9)
		text(result_row, last_attack.title, 17, INK, MONO, true)
		text(result_row, Rules.camp(last_attack.actor) + " → " + Rules.camp(last_attack.target), 11, MUTED, MONO)
	if game.data.stage == "finished":
		text(command, Rules.camp(turn) + " remporte la partie", 23, TEAL, SERIF, true)
		text(command, "Les huit bateaux adverses ont été coulés.", 13, MUTED)
		return
	if not game.data.pending.is_empty():
		build_effect(command)
		return
	var row = stack(command, 7, not narrow)
	text(row, "Au tour de l’équipe " + ["A", "B"][turn], 22, TEAL, SERIF)
	if not narrow:
		spacer(row)
	var shot_row = row if not narrow else stack(command, 5, true)
	var field = line(shot_row, "Coordonnée · H12")
	field.max_length = 5
	field.size_flags_horizontal = SIZE_FILL if not narrow else SIZE_EXPAND_FILL
	if not narrow:
		field.custom_minimum_size.x = 158
	button(shot_row, "Tirer", func(): make_shot(field.text), true)
	field.text_submitted.connect(make_shot)
	var current = game.data.teams[turn]
	var instruction = "Clique sur la carte adverse ou saisis la case dictée."
	if current.shield:
		instruction += " Bouclier actif."
	if not current.blocked.is_empty():
		instruction += " Colonne " + current.blocked + " interdite."
	text(command, instruction, 12, MUTED, SANS, true)
	main_notice = text(command, game.status, 12, COPPER if game.error else TEAL, SANS, true)

func toggle_sound() -> void:
	sound_enabled = not sound_enabled
	if not sound_enabled:
		player_audio.stop()
	sound_button.text = "Son activé" if sound_enabled else "Son coupé"

func play_sound(stream: AudioStream) -> void:
	if sound_enabled:
		player_audio.stream = stream
		player_audio.play()

func make_shot(value: String) -> void:
	if firing:
		return
	var position = game.pos(value)
	if not game.can_fire(position):
		update_notice(main_notice)
		return
	animate_attack([position], game.fire.bind(position), false)

func animate_attack(positions: Array, apply: Callable, cross: bool) -> void:
	firing = true
	var actor = int(game.data.turn)
	var target = 1 - actor
	var chart = charts[target]
	revealed = [false, false]
	for board in charts:
		board.revealed = false
		board.last_cells = []
		board.queue_redraw()
	if is_instance_valid(main_notice):
		main_notice.text = "Tir en cours · " + game.coords(positions[0])
		main_notice.add_theme_color_override("font_color", TEAL)
	if narrow:
		scroll.ensure_control_visible(chart)
	play_sound(LAUNCH_SOUND)
	var flight = create_tween()
	flight.tween_method(func(t): chart.animate_shots(positions, [], t), 0.06, 1.0, 0.16 if reduced_motion else 0.48)
	await flight.finished
	if not apply.call():
		firing = false
		refresh()
		return
	var results = []
	for position in positions:
		results.append(game.shot_result(target, game.coords(position)))
	var title = "TIR EN CROIX · %d CASES" % positions.size() if cross else (
		game.coords(positions[0]) + " · " + SHOT_TITLES.get(results[0], "TIR ENREGISTRÉ"))
	last_attack = {"title": title, "positions": positions, "actor": actor, "target": target}
	var sound = BONUS_SOUND
	if "sunk" in results or "hit" in results:
		sound = IMPACT_SOUND
	elif results.all(func(result): return result == "miss"):
		sound = SPLASH_SOUND
	play_sound(sound)
	var impact = create_tween()
	impact.tween_method(func(t): chart.animate_shots(positions, results, t), 0.32 if reduced_motion else 0.0, 1.0, 0.25 if reduced_motion else 0.6)
	await impact.finished
	firing = false
	refresh()


func build_effect(command: Control) -> void:
	var effect = game.data.pending[0]
	var index = int(effect.index)
	var bonus = effect.kind == "bonus"
	var title = Rules.BONUS[index] if bonus else Rules.MALUS[index]
	text(command, ("BONUS" if bonus else "MALUS") + " · " + Rules.camp(int(game.data.turn)), 11, COPPER, MONO)
	text(command, title, 23, TEAL, SERIF, true)
	text(command, Rules.DESCRIPTIONS[effect.kind][index], 13, MUTED, SANS, true)
	var actions = stack(command, 7, true)
	if bonus and index in [1, 2, 4]:
		var field = line(actions, "Case centrale" if index == 4 else "Coin supérieur gauche")
		field.max_length = 5
		field.text_submitted.connect(resolve)
		button(actions, "Appliquer", func(): resolve(field.text), true)
	elif not bonus and index in [3, 4]:
		var entries = []
		if index == 3:
			entries = game.intact_rows(int(game.data.turn))
		else:
			for i in range(game.letters.length()):
				entries.append(game.letters[i])
		if entries.is_empty():
			button(actions, "Appliquer", resolve.bind(""), true)
		else:
			var field = options(actions, entries)
			button(actions, "Appliquer", func(): resolve(str(entries[field.selected])), true)
	else:
		button(actions, "Appliquer", resolve.bind(""), true)
	main_notice = text(command, game.status, 12, COPPER if game.error else TEAL, SANS, true)

func resolve(value: String) -> void:
	if firing or game.data.pending.is_empty():
		return
	var effect = game.data.pending[0]
	if effect.kind == "bonus" and int(effect.index) == 4:
		var positions = game.cross_cells(game.pos(value))
		if not positions.is_empty():
			animate_attack(positions, game.resolve.bind(value), true)
			return
	if game.resolve(value):
		revealed = [false, false]
		refresh()
	else:
		update_notice(main_notice)

func build_log() -> void:
	var book = panel(page, CARD, BORDER, 12)
	text(book, "Journal de bord", 21, INK, SERIF)
	var history_view = ScrollContainer.new()
	history_view.custom_minimum_size.y = minf(170.0, game.data.log.size() * 24.0 + 8.0)
	history_view.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	book.add_child(history_view)
	var lines = stack(history_view, 5)
	lines.size_flags_horizontal = SIZE_EXPAND_FILL
	for event in game.data.log:
		text(lines, event, 13, MUTED, SANS, true)

func show_rules() -> void:
	if firing:
		return
	var dialog = AcceptDialog.new()
	dialog.title = "Règles du jeu"
	dialog.ok_button_text = "Fermer"
	add_child(dialog)
	var rule_scroll = ScrollContainer.new()
	rule_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	dialog.add_child(rule_scroll)
	var body = stack(rule_scroll, 8)
	body.size_flags_horizontal = SIZE_EXPAND_FILL
	var intro = "Chaque équipe dicte ses placements et ses tirs. Le maître du jeu saisit tout. L’équipe A commence. La première à couler les huit bateaux adverses gagne."
	if game.competitive:
		intro = "Grille de 13 × 13 et sept bateaux cachés par camp. Placez la flotte, puis chaque joueur clique sur Prêt. On tire une seule fois par tour : touché, coulé ou à l’eau, la main passe à l’autre camp. En 2 contre 2, les équipiers alternent à chaque prise de main. Coulez les sept bateaux adverses pour gagner."
	text(body, intro, 14, INK, SANS, true)
	if not game.competitive:
		for type in ["bonus", "malus"]:
			text(body, "Bonus" if type == "bonus" else "Malus", 22, TEAL, SERIF)
			var entries = Rules.BONUS if type == "bonus" else Rules.MALUS
			for i in range(entries.size()):
				text(body, "%d. %s" % [i + 1, entries[i]], 14, INK)
				text(body, Rules.DESCRIPTIONS[type][i], 13, MUTED, SANS, true)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered(Vector2i(mini(560, int(size.x) - 25), mini(580, int(size.y) - 35)))

func confirm_reset() -> void:
	if firing:
		return
	var dialog = ConfirmationDialog.new()
	dialog.title = "Nouvelle partie"
	dialog.dialog_text = "Réinitialiser les deux camps et le journal ?"
	dialog.ok_button_text = "Nouvelle partie"
	dialog.cancel_button_text = "Garder la partie"
	add_child(dialog)
	dialog.confirmed.connect(func():
		game.reset()
		last_attack.clear()
		revealed = [false, false]
		refresh()
	)
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()

func open_room() -> void:
	get_tree().change_scene_to_file("res://room.tscn")
