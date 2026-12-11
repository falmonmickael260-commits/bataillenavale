extends SceneTree
## Authoritative game server. Run with godot --headless --path . --script res://room_server.gd

const Rules = preload("res://rules.gd")
const ALPHABET := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const SOCKET_LIMIT := 128
const ROOM_LIMIT := 64
const ROOM_IDLE := 60 * 60
const MESSAGE_LIMIT := 2048

var listener := TCPServer.new()
var crypto := Crypto.new()
var peers := {}
var rooms := {}
var next_peer := 1
var next_sweep := 0

func _initialize() -> void:
	var port := int(OS.get_environment("ROOM_PORT")) if OS.has_environment("ROOM_PORT") else 8081
	var bind_address := OS.get_environment("ROOM_BIND") if OS.has_environment("ROOM_BIND") else "0.0.0.0"
	if port < 1 or port > 65535 or listener.listen(port, bind_address) != OK:
		push_error("Impossible d’écouter sur le port des salons : " + str(port))
		quit(1)
		return
	print("Salons Bataille navale : %s:%d" % [bind_address, port])

func _process(_delta: float) -> bool:
	var now := int(Time.get_ticks_msec() / 1000)
	while listener.is_connection_available():
		var transport := listener.take_connection()
		if transport == null:
			break
		if peers.size() >= SOCKET_LIMIT:
			transport.disconnect_from_host()
			continue
		var ws := WebSocketPeer.new()
		ws.inbound_buffer_size = 4096
		ws.outbound_buffer_size = 65536
		ws.max_queued_packets = 32
		if ws.accept_stream(transport) == OK:
			peers[next_peer] = {"ws": ws, "room": "", "seat": -1, "opened": now, "second": now, "messages": 0}
			next_peer += 1
	for id in peers.keys():
		var p: Dictionary = peers[id]
		var ws: WebSocketPeer = p.ws
		ws.poll()
		if ws.get_ready_state() == WebSocketPeer.STATE_CLOSED or (p.room.is_empty() and now - int(p.opened) >= 20):
			if ws.get_ready_state() != WebSocketPeer.STATE_CLOSED:
				ws.close()
			disconnect_peer(id)
			continue
		if ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
			continue
		if p.second != now:
			p.second = now
			p.messages = 0
		while ws.get_available_packet_count() > 0:
			var bytes := ws.get_packet()
			p.messages += 1
			if not ws.was_string_packet() or bytes.size() > MESSAGE_LIMIT or p.messages > 18:
				ws.close(1008, "Limite du salon")
				disconnect_peer(id)
				break
			var req = JSON.parse_string(bytes.get_string_from_utf8())
			if req is Dictionary:
				handle(id, req, now)
	if now >= next_sweep:
		next_sweep = now + 30
		for code in rooms.keys():
			var room: Dictionary = rooms[code]
			if now - int(room.last) >= ROOM_IDLE:
				for seat in room.seats:
					var active_id := int(seat.peer)
					if peers.has(active_id):
						send_error(active_id, "Ce salon a expiré après une période inactive.")
						peers[active_id].ws.close()
						peers[active_id].room = ""
				rooms.erase(code)
	return false

func send(id: int, msg: Dictionary) -> void:
	if peers.has(id) and peers[id].ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		peers[id].ws.send_text(JSON.stringify(msg))

func send_error(id: int, reason: String) -> void:
	send(id, {"type": "error", "reason": reason})

func clean_text(req: Dictionary, key: String, limit: int) -> String:
	var raw = req.get(key, "")
	if not raw is String:
		return ""
	return raw.strip_edges().replace("\n", " ").replace("\r", " ").replace("\t", " ").substr(0, limit)

func new_code() -> String:
	for _attempt in range(12):
		var code := ""
		for value in crypto.generate_random_bytes(Rules.ROOM_CODE_LENGTH):
			code += ALPHABET[value % ALPHABET.length()]
		if code.length() == Rules.ROOM_CODE_LENGTH and not rooms.has(code):
			return code
	return ""

func team_count(room: Dictionary, team: int) -> int:
	var count := 0
	for seat in room.seats:
		if int(seat.team) == team:
			count += 1
	return count

func all_connected(room: Dictionary) -> bool:
	if room.seats.size() != int(room.team_limit) * 2:
		return false
	for seat in room.seats:
		if int(seat.peer) <= 0:
			return false
	return true

func captain(room: Dictionary, team: int) -> int:
	var squad: Array = []
	for i in range(room.seats.size()):
		if int(room.seats[i].team) == team:
			squad.append(i)
	return int(squad[int(room.rotation[team]) % squad.size()]) if not squad.is_empty() else -1

func team_is_ready(room: Dictionary, team: int) -> bool:
	if team_count(room, team) != int(room.team_limit):
		return false
	for seat in room.seats:
		if int(seat.team) == team and not seat.ready:
			return false
	return true

func clear_team_ready(room: Dictionary, team: int) -> void:
	for seat in room.seats:
		if int(seat.team) == team:
			seat.ready = false

func maybe_start(room: Dictionary) -> bool:
	var g = room.game
	if g.data.stage != "setup" or not all_connected(room) or not team_is_ready(room, 0) or not team_is_ready(room, 1):
		return false
	g.start()
	return g.data.stage == "play"

func disconnect_peer(id: int) -> void:
	if not peers.has(id):
		return
	var p: Dictionary = peers[id]
	peers.erase(id)
	if not rooms.has(p.room) or int(p.seat) < 0:
		return
	var room: Dictionary = rooms[p.room]
	var seat: Dictionary = room.seats[int(p.seat)]
	if int(seat.peer) == id:
		seat.peer = 0
		broadcast(room)

func bind_peer(id: int, code: String, seat: int) -> void:
	var room: Dictionary = rooms[code]
	peers[id].room = code
	peers[id].seat = seat
	rooms[code].seats[seat].peer = id
	if maybe_start(room):
		room.rev += 1
	send(id, {"type": "session", "code": code, "seat": seat, "token": room.seats[seat].token})
	broadcast(room)

func handle(id: int, req: Dictionary, now: int) -> void:
	var p: Dictionary = peers[id]
	var action := clean_text(req, "action", 20)
	if p.room.is_empty():
		if action == "resume":
			var code := clean_text(req, "code", Rules.ROOM_CODE_LENGTH + 1).to_upper()
			var token := clean_text(req, "token", 48)
			if not rooms.has(code) or token.length() != 48:
				send_error(id, "Impossible de retrouver ce salon.")
				return
			var room: Dictionary = rooms[code]
			for i in range(room.seats.size()):
				var seat: Dictionary = room.seats[i]
				if seat.token == token:
					var previous := int(seat.peer)
					if peers.has(previous):
						send_error(previous, "Partie reprise dans un autre onglet.")
						peers[previous].ws.close()
						peers[previous].room = ""
					room.last = now
					bind_peer(id, code, i)
					return
			send_error(id, "Impossible de retrouver ce joueur.")
			return
		if action not in ["create", "join"]:
			send_error(id, "Crée ou rejoins un salon.")
			return
		var name := clean_text(req, "name", 24)
		if name.is_empty():
			send_error(id, "Choisis ton pseudo.")
			return
		var code := clean_text(req, "code", Rules.ROOM_CODE_LENGTH + 1).to_upper()
		if action == "join" and code.length() != Rules.ROOM_CODE_LENGTH:
			send_error(id, "Le code du salon contient quatre caractères.")
			return
		if action == "create":
			code = new_code()
			if rooms.size() >= ROOM_LIMIT or code.is_empty():
				send_error(id, "Le serveur de salons est occupé.")
				return
			var team_limit := 1 if clean_text(req, "mode", 3) == "1v1" else 2
			rooms[code] = {"code": code, "team_limit": team_limit, "game": Rules.new(false, true), "seats": [], "rotation": [0, 0], "rev": 0, "last": now, "attack": {}}
		if not rooms.has(code):
			send_error(id, "Ce code ne correspond à aucun salon.")
			return
		var room: Dictionary = rooms[code]
		if room.game.data.stage != "setup" or room.seats.size() >= int(room.team_limit) * 2:
			send_error(id, "Ce salon est complet ou la partie a déjà débuté.")
			return
		for seat in room.seats:
			if str(seat.name).nocasecmp_to(name) == 0:
				send_error(id, "Ce pseudo est déjà pris dans le salon.")
				return
		var team := 0 if team_count(room, 0) <= team_count(room, 1) else 1
		var preferred := clean_text(req, "team", 1)
		if preferred in ["A", "B"]:
			team = 0 if preferred == "A" else 1
		if team_count(room, team) >= int(room.team_limit):
			send_error(id, Rules.camp(team) + " est complète. Choisis l’autre camp.")
			return
		room.seats.append({"name": name, "team": team, "token": crypto.generate_random_bytes(24).hex_encode(), "peer": id, "ready": false})
		room.game.data.teams[team].players.append(name)
		room.last = now
		room.rev += 1
		bind_peer(id, code, room.seats.size() - 1)
		return

	var room: Dictionary = rooms[p.room]
	var g = room.game
	var seat: Dictionary = room.seats[int(p.seat)]
	var team := int(seat.team)
	var revision = req.get("rev", -1)
	if not (revision is int or revision is float) or revision != room.rev:
		send_error(id, "Le salon a changé. Réessaie avec la grille à jour.")
		snapshot(room, int(p.seat))
		return
	var ok := false
	g.status = ""
	if action in ["place", "remove", "ready", "auto"]:
		if g.data.stage != "setup":
			send_error(id, "Les placements sont terminés.")
			return
		if action == "ready":
			if not g.team_ready(g.data.teams[team]):
				send_error(id, "Place les huit bateaux, les six bonus et les cinq malus avant de te déclarer prêt.")
				return
			seat.ready = not seat.ready
			maybe_start(room)
			ok = true
		elif seat.ready:
			send_error(id, "Annule ton statut Prêt pour modifier le camp.")
			return
		elif action == "auto":
			ok = g.fill_remaining(team, str(seat.name))
		else:
			var kind := clean_text(req, "kind", 5)
			if kind not in ["fleet", "bonus", "malus"]:
				send_error(id, "Choisis un bateau, un bonus ou un malus.")
				return
			var limit: int = g.fleet_sizes.size() if kind == "fleet" else (Rules.BONUS.size() if kind == "bonus" else Rules.MALUS.size())
			var key = req.get("index")
			if not (key is float or key is int) or key < 0 or key >= limit or int(key) != key:
				send_error(id, "Cet élément n’existe pas.")
				return
			if action == "place":
				ok = g.place(team, kind, int(key), g.pos(clean_text(req, "cell", 5)), bool(req.get("vertical", false)), str(seat.name))
			elif g.data.teams[team][kind].has(str(int(key))):
				g.remove(team, kind, int(key))
				ok = true
		if ok and action != "ready":
			clear_team_ready(room, team)
	elif action in ["fire", "resolve"]:
		if g.data.stage != "play":
			send_error(id, "La partie n’est pas en cours.")
			return
		if not all_connected(room):
			send_error(id, "La partie est en pause tant qu’un joueur manque.")
			return
		var turn := int(g.data.turn)
		if int(p.seat) != active_seat(room):
			send_error(id, "Ce n’est pas à toi de jouer.")
			return
		var positions := []
		var cross := false
		if action == "fire" and g.data.pending.is_empty():
			var cell: Vector2i = g.pos(clean_text(req, "cell", 5))
			ok = g.fire(cell)
			if ok:
				positions = [cell]
		elif action == "resolve" and not g.data.pending.is_empty():
			var effect: Dictionary = g.data.pending[0]
			var value := clean_text(req, "value", 8).to_upper()
			cross = effect.kind == "bonus" and int(effect.index) == 4
			if cross:
				positions = g.cross_cells(g.pos(value))
			ok = g.resolve(value)
		else:
			send_error(id, "Un tir ou un effet est déjà en cours.")
			return
		if ok:
			if not positions.is_empty():
				var cells := []
				var results := []
				for position in positions:
					var target: String = g.coords(position)
					cells.append(target)
					results.append(g.shot_result(1 - turn, target))
				room.attack = {"rev": int(room.rev) + 1, "actor": turn, "cells": cells, "results": results, "cross": cross}
			if g.data.pending.is_empty():
				room.rotation[turn] = int(room.rotation[turn]) + 1
	else:
		send_error(id, "Action inconnue.")
		return
	if not ok:
		send_error(id, g.status if not g.status.is_empty() else "Cette action n’est pas possible.")
		return
	room.last = now
	room.rev += 1
	if action in ["place", "remove", "auto"] and not g.status.is_empty():
		send(id, {"type": "notice", "reason": g.status})
	broadcast(room)

func active_seat(room: Dictionary) -> int:
	var turn := int(room.game.data.turn)
	if not room.game.data.pending.is_empty():
		var effect: Dictionary = room.game.data.pending[0]
		if effect.kind == "malus" and int(effect.index) == 4:
			return captain(room, 1 - turn)
	return captain(room, turn)

func broadcast(room: Dictionary) -> void:
	for i in range(room.seats.size()):
		snapshot(room, i)

func snapshot(room: Dictionary, i: int) -> void:
	var recipient: Dictionary = room.seats[i]
	if int(recipient.peer) <= 0:
		return
	var g = room.game
	var team := int(recipient.team)
	var view: Dictionary = g.data.duplicate(true)
	var counts := []
	for camp in range(2):
		var part: Dictionary = view.teams[camp]
		counts.append({"afloat": g.afloat(camp), "fleet": part.fleet.size(), "bonus": part.bonus.size(), "malus": part.malus.size()})
		for cell in part.shots.keys():
			part.shots[cell] = g.shot_result(camp, cell)
		if camp != team:
			part.fleet = {}
			part.bonus = {}
			part.malus = {}
	view.log = []
	view["latest_hint"] = ""
	view.erase("log_audience")
	for log_i in range(g.data.log.size()):
		if int(g.data.log_audience[log_i]) in [-1, team]:
			view.log.append(g.data.log[log_i])
			if view.latest_hint.is_empty() and int(g.data.log_audience[log_i]) == team:
				view.latest_hint = g.data.log[log_i]
	var players := []
	for j in range(room.seats.size()):
		var seat: Dictionary = room.seats[j]
		players.append({"name": seat.name, "team": seat.team, "connected": int(seat.peer) > 0, "ready": seat.ready})
	send(int(recipient.peer), {"type": "state", "rev": room.rev, "code": room.code, "team_limit": room.team_limit, "teams_ready": [team_is_ready(room, 0), team_is_ready(room, 1)],
		"full": all_connected(room), "active": active_seat(room), "self_ready": recipient.ready, "seat": i, "team": team,
		"players": players, "counts": counts, "game": view, "attack": room.attack})
