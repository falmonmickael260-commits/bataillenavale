extends Control

signal cell_chosen(cell: Vector2i)
signal cell_hovered(cell: Vector2i)

const Rules = preload("res://rules.gd")
const SEA = preload("res://assets/houle.webp")
const VESSEL = preload("res://assets/navire.webp")
const MONO = preload("res://assets/DejaVuSansMono.ttf")
const INK = Color("#d9e8e7")
var game
var camp_index := 0
var revealed := true
var interactive := true
var accent := Color("#89d9d4")
var hover := Vector2i(-1, -1)
var selection: Array = []
var flight_cells: Array = []
var impact_results: Array = []
var flight_time := 0.0
var masked_cells: Array = []
var compact_height := 0
var fixed_square := false
var last_cells: Array = []

func _ready() -> void:
	custom_minimum_size.y = compact_height if compact_height > 0 else 420
	size_flags_horizontal = SIZE_EXPAND_FILL
	mouse_default_cursor_shape = CURSOR_CROSS if interactive else CURSOR_ARROW
	mouse_exited.connect(_clear_hover)
	resized.connect(queue_redraw)

func plot() -> Rect2:
	var canvas := Rect2(31, 26, maxf(1, size.x - 42), maxf(1, size.y - 36))
	if fixed_square:
		var dimensions := Vector2(game.board_size)
		var fit := minf(canvas.size.x / dimensions.x, canvas.size.y / dimensions.y)
		var footprint := dimensions * fit
		return Rect2(canvas.get_center() - footprint * 0.5, footprint)
	return canvas

func cell_rect(cell: Vector2i) -> Rect2:
	var grid = plot()
	var step = grid.size / Vector2(game.board_size)
	return Rect2(grid.position + Vector2(cell) * step, step)

func centered(text: String, center: Vector2, color: Color, font_size: int = 12) -> void:
	if compact_height > 0:
		font_size = maxi(12, font_size)
	var width = MONO.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	draw_string(MONO, center + Vector2(-width * 0.5, font_size * 0.34), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)

func _draw() -> void:
	if game == null:
		return
	var grid = plot()
	var step = grid.size / Vector2(game.board_size)
	var target = game.data.teams[camp_index]
	draw_style_box(_chart_surface(), Rect2(Vector2.ZERO, size))
	draw_texture_rect(SEA, grid, false, Color(0.52, 0.72, 0.78, 0.69))
	draw_rect(grid, Color("#0d283780"))
	if revealed:
		for ship in target.fleet.values():
			draw_ship(ship)
	for y in range(game.board_size.y):
		for x in range(game.board_size.x):
			var cell = Vector2i(x, y)
			var key = game.coords(cell)
			var tile = cell_rect(cell)
			var marker = "" if key in masked_cells else game.shot_result(camp_index, key)
			if marker.is_empty() and revealed:
				var point = game.point_at(camp_index, key)
				if not point.is_empty():
					marker = "surprise" if point.kind == "bonus" and point.index == 5 else point.kind
			if key in selection:
				draw_rect(tile, Color(accent, 0.28))
			if marker.is_empty() and revealed and not game.ship_at(camp_index, key).is_empty():
				centered("X", tile.get_center() + Vector2(0, -minf(tile.size.y * 0.25, 4)), Color("#ffffff"), 10)
			if not marker.is_empty():
				draw_marker(marker, key, tile)
	for x in range(game.board_size.x + 1):
		var top = grid.position + Vector2(x * step.x, 0)
		draw_line(top, top + Vector2(0, grid.size.y), Color("#a3cbc760") if x % 5 == 0 else Color("#91b7bb42"))
		if x < game.board_size.x:
			centered(game.letters[x], Vector2(top.x + step.x * 0.5, grid.position.y - 13), accent if x == hover.x else INK, 10)
	for y in range(game.board_size.y + 1):
		var left = grid.position + Vector2(0, y * step.y)
		draw_line(left, left + Vector2(grid.size.x, 0), Color("#a3cbc760") if y % 5 == 0 else Color("#91b7bb42"))
		if y < game.board_size.y:
			centered("%02d" % (y + 1), Vector2(grid.position.x - 16, left.y + step.y * 0.5), accent if y == hover.y else INK, 10)
	if hover.x >= 0 and interactive:
		draw_rect(cell_rect(hover).grow(-1), accent, false, 1.5)

	for last in last_cells:
		draw_rect(cell_rect(last).grow(-1.5), Color("#ffe6a5"), false, 1.8)
	paint_battle()

func _chart_surface() -> StyleBoxFlat:
	var surface = StyleBoxFlat.new()
	surface.bg_color = Color("#12333e")
	surface.set_corner_radius_all(7)
	return surface

func draw_ship(ship: Dictionary) -> void:
	var first = cell_rect(game.pos(ship.cells[0]))
	var last = cell_rect(game.pos(ship.cells[-1]))
	var hull = first.merge(last).grow(-1)
	var vertical = ship.orientation == "v"
	var bounds = Vector2(hull.size.y, hull.size.x) if vertical else hull.size
	var ratio = minf(bounds.x / VESSEL.get_width(), bounds.y / VESSEL.get_height())
	var image_size = VESSEL.get_size() * ratio
	draw_rect(hull, Color(accent, 0.29))
	draw_set_transform(hull.get_center(), PI / 2.0 if vertical else 0.0)
	draw_texture_rect(VESSEL, Rect2(-image_size * 0.5, image_size), false, Color("#dbebef"))
	draw_set_transform(Vector2.ZERO)

func draw_marker(marker: String, cell: String, tile: Rect2) -> void:
	var tint = Color("#9fc1cc")
	var symbol = "·"
	match marker:
		"hit", "sunk":
			tint = Color("#ffc786") if marker == "sunk" else Color("#ff9990")
			symbol = "×"
		"bonus":
			tint = Color("#acebb5")
			symbol = "+"
		"malus":
			tint = Color("#ffd08a")
			symbol = "−"
		"surprise":
			tint = Color("#debeff")
			symbol = "✦"
	var center = tile.get_center()
	if marker == "miss":
		draw_circle(center, 2.5, tint)
	else:
		draw_rect(tile.grow(-1), Color(tint, 0.28))
		centered(symbol, center, tint, 13)

func _clear_hover() -> void:
	hover = Vector2i(-1, -1)
	cell_hovered.emit(hover)
	queue_redraw()

func _gui_input(event: InputEvent) -> void:
	if not interactive:
		return
	if event is InputEventMouseMotion or event is InputEventMouseButton:
		var grid = plot()
		var cell = Vector2i(-1, -1)
		if grid.has_point(event.position):
			cell = Vector2i((event.position - grid.position) / (grid.size / Vector2(game.board_size)))
		if event is InputEventMouseMotion and cell != hover:
			hover = cell
			cell_hovered.emit(cell)
			queue_redraw()
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and cell.x >= 0:
			cell_chosen.emit(cell)
			accept_event()

func animate_shots(positions: Array, results: Array, time: float) -> void:
	flight_cells = positions
	impact_results = results
	flight_time = time
	queue_redraw()

func paint_battle() -> void:
	for i in range(flight_cells.size()):
		var end = cell_rect(flight_cells[i]).get_center()
		if impact_results.is_empty():
			paint_projectile(end, flight_time)
		else:
			paint_impact(end, str(impact_results[i]), flight_time)

func paint_projectile(target: Vector2, progress: float) -> void:
	var start = Vector2(plot().position.x + 8.0, plot().end.y - 5.0)
	var bend = start.lerp(target, 0.48) + Vector2(0, -minf(92, absf(start.y - target.y) * 0.35 + 42))
	var points = PackedVector2Array()
	for step in range(13):
		var time = lerpf(maxf(0, progress - 0.24), progress, float(step) / 12.0)
		points.append(start.bezier_interpolate(bend, bend, target, time))
	var projectile = points[-1]
	var glow = Color("#ffc36b")
	draw_polyline(points, Color(glow, 0.2), 9, true)
	draw_polyline(points, glow, 2.8, true)
	draw_circle(projectile, 7, Color(glow, 0.3), true, -1, true)
	draw_circle(projectile, 3.4, Color("#fff7db"), true, -1, true)
	var radius = 12.0 + (1.0 - progress) * 8.0
	draw_arc(target, radius, 0, TAU, 28, Color("#ffe4a9"), 1.4, true)
	for direction in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
		draw_line(target + direction * (radius - 3.0), target + direction * (radius + 4.0), glow, 1.4, true)

func paint_impact(center: Vector2, result: String, progress: float) -> void:
	var hit = result in ["hit", "sunk"]
	var tint = Color("#ffe09a") if hit else (Color("#b7edff") if result == "miss" else Color("#dcbbff"))
	var fade = 1.0 - progress
	var spread = 7.0 + progress * (38.0 if result == "sunk" else 27.0)
	draw_circle(center, maxf(2, 15.0 * fade), Color(tint, fade * 0.65), true, -1, true)
	draw_arc(center, spread, 0, TAU, 32, Color(tint, fade * 0.9), 2.0, true)
	draw_arc(center, spread * 0.67, 0, TAU, 26, Color(tint, fade * 0.62), 1.4, true)
	for i in range(12):
		var angle = TAU * float(i) / 12.0 + float(i % 3) * 0.16
		var distance = spread * (0.56 + float(i % 5) * 0.16)
		var heading = Vector2.from_angle(angle)
		var tip = center + heading * distance
		if hit:
			draw_line(tip - heading * fade * 7.0, tip, Color(tint, fade), 1.7, true)
		else:
			draw_circle(tip, maxf(0.7, fade * 2.8), Color(tint, fade), true, -1, true)
