# SPDX-License-Identifier: GPL-3.0-or-later

# Online play through Steam on a stand-in Steam network (fake_steam.gd): the real link, tunnel, relay and screens.
extends SceneTree

const FakeSteam := preload("res://tests/fake_steam.gd")
const SteamLink := preload("res://steam_link.gd")
const Relay := preload("res://relay.gd")
const LocalGame := preload("res://local_game.gd")
const JoinGame := preload("res://join_game.gd")
const Portal := preload("res://portal.gd")
const Lang := preload("res://lang.gd")

const ANA := 76500000000000001
const BEA := 76500000000000002
const EVE := 76500000000000003

var failed := 0
var net: FakeSteam.Net
var links: Array = []
var relay: Relay
var room := ""


func ok(name: String, cond: bool, detail := "") -> void:
	print("STEAM %s=%s %s" % [name, "ok" if cond else "FAIL", "" if cond else detail])
	if not cond:
		failed += 1


func link(id: int, who: String) -> SteamLink:
	var l := SteamLink.new(FakeSteam.new(net, id, who))
	l.retry_ms = 30
	l.search_ms = 400
	l.greet_ms = 1500
	links.append(l)
	return l


func fresh() -> void:
	for l in links:
		l.leave()
		l.stop_host()
	links.clear()
	if relay != null:
		relay.stop()
	net = FakeSteam.Net.new()
	relay = Relay.new()
	relay.single_room_join = true
	relay.listen(0, "127.0.0.1")
	room = relay.reserve_room()


func until(done: Callable, ms := 4000) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		for l in links:
			l.poll()
		relay.poll()
		if done.call():
			return true
		await process_frame
	return false


func answer() -> Dictionary:
	return {"room": room, "key": relay.room_key(room), "pair": "0a1b2c3d", "name": "Ana", "game": "", "gname": "Our run"}


# A game's client: one TCP line of JSON messages
class Line:
	var tcp := StreamPeerTCP.new()
	var buf := PackedByteArray()
	var msgs: Array = []

	func _init(port: int) -> void:
		tcp.connect_to_host("127.0.0.1", port)

	func say(m: Dictionary) -> void:
		tcp.poll()
		tcp.put_data((JSON.stringify(m) + "\n").to_utf8_buffer())

	func up() -> bool:
		tcp.poll()
		return tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED

	func read() -> Array:
		tcp.poll()
		if tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED and tcp.get_available_bytes() > 0:
			buf.append_array(tcp.get_data(tcp.get_available_bytes())[1])
			var nl := buf.find(10)
			while nl >= 0:
				msgs.append(JSON.parse_string(buf.slice(0, nl).get_string_from_utf8()))
				buf = buf.slice(nl + 1)
				nl = buf.find(10)
		return msgs

	func has(t: String) -> bool:
		return read().any(func(m) -> bool: return m.get("t") == t)

	func got(t: String) -> Dictionary:
		for m in read():
			if m.get("t") == t:
				return m
		return {}


func hosted(l: SteamLink, known: Array = []) -> bool:
	return l.host(answer, relay, known) == "" and await until(func() -> bool: return l.code != "")


# Joins by `how` and gives the found info, or {"why": reason}
func seek(l: SteamLink, how: Callable) -> Dictionary:
	var got := {}
	var f := func(i: Dictionary): got.merge(i)
	var no := func(why: String): got["why"] = why
	l.found.connect(f)
	l.failed.connect(no)
	var why: String = how.call()
	if why != "":
		got["why"] = why
	await until(func() -> bool: return not got.is_empty())
	l.found.disconnect(f)
	l.failed.disconnect(no)
	return got


func dial(info: Dictionary) -> Line:
	var line := Line.new(int(str(info.server).get_slice(":", 1)))
	await until(line.up)
	return line


func _initialize() -> void:
	Lang.set_code("en")
	await _run()
	print("STEAM done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func _run() -> void:
	await no_steam()
	await by_code()
	await security()
	await bulk()
	await reconnect()
	await invitations()
	await screens()
	records()
	await shell()
	fresh()
	relay.stop()


func no_steam() -> void:
	fresh()
	var l := link(ANA, "Ana")
	l.api.status = 2
	ok("no_client", l.host(answer, relay) == "no_steam" and not l.on and not l.hosting())
	l.api.status = 0
	l.api.online = false
	ok("offline", l.join_code("ABCDEFGH") == "offline")
	l.poll()
	ok("spacewar_by_default", l.app_id == 480)
	ok("lobby_argument", SteamLink.lobby_of_args(["--x", "+connect_lobby", "109775"]) == 109775 and SteamLink.lobby_of_args(["+connect_lobby"]) == 0 and SteamLink.lobby_of_args([]) == 0)


func by_code() -> void:
	fresh()
	var a := link(ANA, "Ana")
	var b := link(BEA, "Bea")
	ok("host_opens", await hosted(a) and a.code.length() == 8 and SteamLink.is_code(a.code) and Portal.filter_room(a.code) == a.code, a.code)
	var data := str(net.lobbies.values())
	ok("lobby_hides_the_secret", data.contains(a.code.left(4)) and not data.contains(a.code) and not data.contains(room) and not data.contains(relay.room_key(room)), data)
	var other := net.id() # another program's lobby under Spacewar
	net.lobbies[other] = {"owner": EVE, "data": {"tw_code": a.code.left(4)}}
	var info := await seek(b, func() -> String: return b.join_code(a.code))
	ok("found_by_code", info.get("room") == room and info.get("key") == relay.room_key(room) and info.get("pair") == "0a1b2c3d" and info.get("gname") == "Our run" and info.get("steam") == str(ANA), str(info))
	if not info.has("server"):
		return
	var guest := await dial(info)
	guest.say({"t": "join", "room": "%s~%s" % [room, info.key], "name": "Bea"})
	ok("guest_reaches_the_relay", await until(func() -> bool: return guest.has("joined")))
	ok("guest_waits_in_the_guest_seat", guest.got("joined").get("host") == false and guest.got("joined").get("peer") == false, str(guest.msgs))
	ok("partner_is_known", a.guest_id() == str(BEA))
	var me := Line.new(relay.port())
	await until(me.up)
	me.say({"t": "join", "room": room})
	ok("host_takes_its_own_seat", await until(func() -> bool: return me.has("joined")) and me.got("joined").get("host") == true and me.got("joined").get("peer") == true, str(me.msgs))
	guest.say({"t": "pk", "x": 3})
	me.say({"t": "pk", "x": 4})
	ok("both_ways", await until(func() -> bool: return me.has("pk") and guest.has("pk")) and me.got("pk").x == 3 and guest.got("pk").x == 4)
	ok("voice_is_not_offered", not relay.has_remote_seat(room))
	guest.say({"t": "leave"})
	b.leave()
	ok("goodbye_arrives", await until(func() -> bool: return me.has("peer_left")) and me.got("peer_left").get("quit") == true, str(me.msgs))
	a.stop_host()
	ok("lobby_closes", net.lobbies.keys() == [other] and net.sockets.is_empty())


func security() -> void:
	fresh()
	var a := link(ANA, "Ana")
	var e := link(EVE, "Eve")
	await hosted(a)
	var wrong := a.code.left(4) + ("AAAA" if a.code.right(4) != "AAAA" else "BBBB")
	ok("wrong_secret_refused", (await seek(e, func() -> String: return e.join_code(wrong))).get("why") == "bad_code")
	ok("no_code_refused", (await seek(e, func() -> String: return e.join_host(str(ANA)))).get("why") == "bad_code")
	for i in 3:
		await seek(e, func() -> String: return e.join_code(wrong))
	ok("guessing_is_bounded", (await seek(e, func() -> String: return e.join_code(a.code))).get("why") == "bad_code")
	var h := int(e.api.connectP2P(ANA, SteamLink.PORT, {}))
	e.api.sendMessageToConnection(h, "{\"t\":\"join\"}".to_utf8_buffer(), 9)
	ok("a_stranger_never_reaches_the_relay", await until(func() -> bool: return not net.conns.has(h) or not net.conns[h].open) and a._in.is_empty() and relay._clients.is_empty())
	ok("unknown_code", (await seek(e, func() -> String: return e.join_code("ZZZZZZZZ"))).get("why") == "not_found")
	# a copy of the public half: the secret must not be sent to it
	var copy := net.id()
	net.lobbies[copy] = {"owner": EVE, "data": {"tetherwalk": "1", "tw_code": a.code.left(4), "tw_host": str(EVE)}}
	var b := link(BEA, "Bea")
	ok("copied_code_is_ambiguous", (await seek(b, func() -> String: return b.join_code(a.code))).get("why") == "ambiguous")
	net.lobbies.erase(copy)
	# a partner let in by Steam still needs the room's secret, and never counts as this device
	var info := await seek(b, func() -> String: return b.join_code(a.code))
	var line := await dial(info)
	line.say({"t": "join", "room": room})
	ok("tunnel_needs_the_room_secret", await until(func() -> bool: return line.has("error")) and line.got("error").get("code") == "bad_key", str(line.msgs))
	line = await dial(info)
	line.say({"t": "join", "room": ""})
	ok("tunnel_is_not_this_device", await until(func() -> bool: return line.has("error")) and line.got("error").get("code") == "bad_key", str(line.msgs))
	ok("no_port_stays_marked", relay.tunnels.is_empty(), str(relay.tunnels))


# More than Steam's send buffer holds, both ways at once, to a slow reader: complete and in order
func bulk() -> void:
	fresh()
	net.send_limit = 65536
	var a := link(ANA, "Ana")
	var b := link(BEA, "Bea")
	await hosted(a)
	var info := await seek(b, func() -> String: return b.join_code(a.code))
	var g := await dial(info)
	g.say({"t": "join", "room": "%s~%s" % [room, info.key]})
	var me := Line.new(relay.port())
	await until(me.up)
	me.say({"t": "join", "room": room})
	await until(func() -> bool: return me.has("joined") and g.has("joined"))
	var pad := "x".repeat(20000)
	for i in 60:
		g.say({"t": "gf", "n": i, "pad": pad})
		me.say({"t": "gf", "n": i, "pad": pad})
		for l in links:
			l.poll()
		relay.poll()
	var ns := func(l: Line) -> Array: return l.read().filter(func(m) -> bool: return m.get("t") == "gf").map(func(m) -> int: return int(m.n))
	var done := await until(func() -> bool: return ns.call(me).size() >= 60 and ns.call(g).size() >= 60, 15000)
	ok("bulk_complete_and_in_order", done and ns.call(me) == range(60) and ns.call(g) == range(60), "%d %d" % [ns.call(me).size(), ns.call(g).size()])


# The line drops and the client dials again with only its code and seat, as lua/lib/coop.lua does
func reconnect() -> void:
	fresh()
	var a := link(ANA, "Ana")
	var b := link(BEA, "Bea")
	await hosted(a)
	var info := await seek(b, func() -> String: return b.join_code(a.code))
	var probe := await dial(info)
	probe.tcp.disconnect_from_host()
	await until(func() -> bool: return b._out.is_empty())
	ok("silent_line_costs_no_steam_connection", net.conns.is_empty(), str(net.conns.size()))
	var g := await dial(info)
	g.say({"t": "join", "room": "%s~%s" % [room, info.key]})
	await until(func() -> bool: return g.has("joined"))
	a._in.values()[0].tunnel.close() # the connection is lost
	ok("loss_reaches_the_game", await until(func() -> bool: return not g.up()))
	var again := await dial(info)
	again.say({"t": "join", "room": room, "seat": 1})
	ok("comes_back_without_the_secret", await until(func() -> bool: return again.has("joined")), str(again.msgs))
	a.stop_host()
	ok("host_gone_drops_the_line", await until(func() -> bool: return not again.up()))
	var late := await dial(info)
	late.say({"t": "join", "room": room, "seat": 1})
	ok("nobody_there_drops_the_line", await until(func() -> bool: return not late.up()))


func invitations() -> void:
	fresh()
	var a := link(ANA, "Ana")
	var b := link(BEA, "Bea")
	a.api.friend_ids = [BEA, EVE]
	b.start()
	await hosted(a)
	var lambdas: Array = []
	for sig in b.api.get_signal_list(): # Steam outlives GDScript at exit: a lambda left on one of its signals crashed the app there
		for c in b.api.get_signal_connection_list(sig.name):
			if c.callable.is_custom():
				lambdas.append(sig.name)
	ok("only_methods_on_steams_signals", lambdas.is_empty() and b.api.get_signal_connection_list("join_requested").size() == 1, str(lambdas))
	ok("friends_online_only", a.friends() == [{"id": str(BEA), "name": "Bea"}], str(a.friends()))
	var got: Array = []
	b.invited.connect(func(from: String, lobby: int, accepted: bool): got.append([from, lobby, accepted]))
	b.api._queue.append(func(): b.api.lobby_invite.emit(EVE, net.id(), 480)) # another Spacewar program's
	ok("invite_sent", a.invite(str(BEA)))
	ok("invite_arrives", await until(func() -> bool: return not got.is_empty()) and got.size() == 1 and got[0][0] == "Ana" and got[0][2] == false, str(got))
	var info := await seek(b, func() -> String: return b.join_lobby(got[0][1]))
	ok("invited_friend_needs_no_code", info.get("room") == room, str(info))
	a.stop_host()
	await hosted(a, [str(BEA)])
	info = await seek(b, func() -> String: return b.join_host(str(ANA)))
	ok("remembered_partner_needs_no_code", info.get("room") == room, str(info))
	ok("invitation_to_a_closed_game", (await seek(b, func() -> String: return b.join_lobby(1))).get("why") == "not_found")


func page(l: SteamLink, setup: Callable) -> LocalGame:
	var s := LocalGame.new()
	s.margins_override = [0, 0, 0, 0]
	s.find_port = 0
	s.poll_s = 0.05
	s.steam = l
	setup.call(s)
	s.setup(func() -> String: return "", func(_i): pass, "")
	root.add_child(s)
	return s


func screens() -> void:
	fresh()
	var a := link(ANA, "Ana")
	var b := link(BEA, "Bea")
	a.api.friend_ids = [BEA]
	var host := page(a, func(s: LocalGame):
		s.host_only = true
		s.reserve_room = func() -> String: return room
		s.room_key_of = relay.room_key
		s.steam_open = func(_c: String) -> String: return a.host(answer, relay))
	await process_frame
	host._show_room_host("", "", "192.168.1.2:7777")
	var open := host.find_child("steam_host", true, false) as Button
	ok("host_page_offers_steam", open != null and a.api.inits == 0)
	open.pressed.emit()
	await until(func() -> bool: return host.find_child("steam_code", true, false) != null)
	var shown := host.find_child("steam_code", true, false) as Label
	ok("host_page_shows_the_code", shown != null and shown.text == a.code and host.find_child("steam_invite", true, false) != null and host.find_child("host_start", true, false) != null)

	var played: Array = []
	var guest := page(b, func(s: LocalGame):
		s.join_only = true
		s.my_name = "Bea")
	var paired: Array = []
	guest.on_pair = func(p: Dictionary): paired.append(p)
	guest.play.connect(func(server: String, r: String): played.append([server, r]))
	guest.room_edit.text = a.code
	guest._join_typed()
	ok("typed_code_searches_steam", guest.wait_title.text.contains(a.code) and guest.wait_box.visible, guest.wait_title.text)
	ok("guest_waits_for_the_host", await until(func() -> bool: return guest.waiting and str(guest._last_look.get("state", "")) == "waiting"), str(guest._last_look))
	ok("no_search_on_the_wifi", guest._find == null and guest.wait_host.text == "Steam", guest.wait_host.text)
	var me := Line.new(relay.port())
	await until(me.up)
	me.say({"t": "join", "room": room})
	ok("join_button_when_the_host_is_in", await until(func() -> bool: return guest.host_ready) and guest.join_game.visible)
	ok("run_port_is_not_a_pairing", paired.is_empty(), str(paired))
	guest._enter()
	await until(func() -> bool: return not played.is_empty())
	ok("play_gets_the_local_port", played.size() == 1 and str(played[0][0]).begins_with("127.0.0.1:") and played[0][1] == "%s~%s" % [room, relay.room_key(room)] and b.joined(), str(played))
	guest.queue_free()

	var back := page(b, func(s: LocalGame): s.join_only = true)
	back.room_edit.text = "ZZZZZZZZ"
	back._join_typed()
	ok("unknown_code_is_said", await until(func() -> bool: return back.look_again.visible) and back.wait_note.text.contains("Steam"), back.wait_note.text)
	back.request_back()
	ok("back_to_the_code", back.main_box.visible and not b.joined())
	back.queue_free()

	a.stop_host()
	await hosted(a, [str(BEA)])
	var cont := page(b, func(s: LocalGame):
		s.join_only = true
		s.continue_guest = true
		s.continue_plan = {"role": "guest", "partner": "Ana", "pair": "0a1b2c3d", "addr": "", "hotspot": false, "game": "", "steam": str(ANA)})
	ok("continue_finds_the_host_on_steam", await until(func() -> bool: return cont.host_ready), "%s / %s" % [cont.wait_title.text, cont.wait_note.text])
	ok("continue_keeps_the_steam_id", str(cont.join_target.get("steam", "")) == str(ANA))
	cont.queue_free()
	b.leave()
	a.stop_host()
	var nobody := page(b, func(s: LocalGame):
		s.join_only = true
		s.continue_guest = true
		s.continue_plan = {"role": "guest", "partner": "Ana", "pair": "0a1b2c3d", "addr": "", "hotspot": false, "game": "", "steam": str(ANA)})
	ok("continue_gives_up", await until(func() -> bool: return nobody.look_again.visible) and nobody.wait_title.text == JoinGame.not_found_title("Ana"), nobody.wait_title.text)
	nobody.queue_free()

	var plain := page(null, func(s: LocalGame): s.join_only = true)
	plain.room_edit.text = "ABCDEFGH"
	plain._join_typed()
	ok("steam_code_without_steam", plain.main_box.visible and plain.join_status.text.contains("Steam"), plain.join_status.text)
	plain.queue_free()
	host.queue_free()


func records() -> void:
	ok("plan_carries_the_steam_id", JoinGame.continue_plan({"role": "guest", "steam": "123"}).steam == "123" and JoinGame.continue_plan({}).steam == "")


# The shell's side on the real main scene: asked for nothing until used, the partner kept on the save file, invitations over the lobby only
func shell() -> void:
	if OS.get_environment("COOP_PORTAL_CFG") == "":
		print("STEAM shell checks skipped: COOP_PORTAL_CFG is not set")
		return
	fresh()
	var a := link(ANA, "Ana")
	await hosted(a)
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var api := FakeSteam.new(net, BEA, "Bea")
	main.steam_ctl.start(api)
	await process_frame
	ok("steam_untouched_until_used", api.inits == 0 and not main.cfg.has_section_key("steam", "on"))
	main.steam_ctl.link.start()
	await process_frame
	await process_frame
	ok("first_use_is_remembered", api.inits == 1 and main.cfg.get_value("steam", "on", false) == true)
	a.invite(str(BEA))
	ok("invitation_over_the_lobby", await until(func() -> bool: return root.find_child("SteamInvite", true, false) != null))
	var join := root.find_child("steam_join", true, false) as Button
	if join != null:
		join.pressed.emit()
	ok("accepting_opens_the_join_screen", await until(func() -> bool: return main.join_screen != null and main.join_screen.join_target.get("steam", "") == str(ANA)))
	if main.join_screen != null:
		main.join_screen.request_back()
		main.join_screen.request_back()
	# hosting: the room of this device's relay, then the partner on the save file
	var sha := "f3ae088181bf583e55daf962a92bb46f4f1d07b7"
	main.selected_rom = sha
	main.library.saves_dir = OS.get_environment("COOP_PORTAL_CFG").get_base_dir().path_join("saves")
	DirAccess.make_dir_recursive_absolute(main.library.saves_dir)
	var store = main.roms_ctl._slot_store()
	store.create(sha, "together", 1, {}, {"role": "host"}, main.cfg)
	a.stop_host()
	main.relay = Relay.new()
	main.relay.single_room_join = true
	main.relay.listen(0, "127.0.0.1")
	var code: String = main.relay.reserve_room()
	main.hosted[code] = {"game": "", "name": "Bea", "pair": "0a1b2c3d", "gname": "Run"}
	ok("room_opens_on_steam", main.steam_ctl.open_room(code, 1) == "" and await until(func() -> bool: return main.steam_ctl.link.code != ""))
	var info := await seek(a, func() -> String: return a.join_code(main.steam_ctl.link.code))
	ok("partner_learns_the_room", info.get("room") == code and info.get("key") == main.relay.room_key(code) and info.get("gname") == "Run", str(info))
	if info.has("server"):
		var g := await dial(info)
		g.say({"t": "join", "room": "%s~%s" % [code, info.key]})
		await until(func() -> bool: return g.has("joined"))
		main.steam_ctl.note_guest(sha, 1)
		ok("save_file_keeps_the_partner", store.get_slot(sha, 1, main.cfg).get("steam") == str(ANA), str(store.get_slot(sha, 1, main.cfg)))
		a.leave()
		main.steam_ctl.close_room()
		main.steam_ctl.open_room(code, 1)
		await until(func() -> bool: return main.steam_ctl.link.code != "")
		ok("next_time_needs_no_code", (await seek(a, func() -> String: return a.join_host(str(BEA)))).get("room") == code)
	main.steam_ctl.game_left()
	ok("leaving_closes_the_lobby", net.lobbies.is_empty() and main.steam_ctl.link.code == "")
	var j: Dictionary = JoinGame.join(store, main.cfg, sha, "Emerald", {"server": "127.0.0.1:4000", "steam": str(ANA), "pair": "0a1b2c3e", "name": "Ana"}, func(n: int, kind: String) -> String: return str(store.create(sha, kind, n, {}, {}, main.cfg).get("error", "")))
	var rec: Dictionary = store.get_slot(sha, int(j.get("slot", 0)), main.cfg)
	ok("guest_file_keeps_the_host_not_the_port", rec.get("steam") == str(ANA) and rec.get("role") == "guest" and not rec.has("addr"), str(rec))
	main.queue_free()
	await process_frame
