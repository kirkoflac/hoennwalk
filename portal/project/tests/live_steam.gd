# SPDX-License-Identifier: GPL-3.0-or-later

# The real Steam client, by hand: sh portal/steam.sh --live (Steam running and signed in; it shows you as playing Spacewar meanwhile).
# One account plays both sides, so Steam joins them inside this process: this proves the lobby, the search, the listen socket, the
# connection and the tunnel against Steam itself, not the route between two homes. That takes two accounts (docs/steam.md).
extends SceneTree

const SteamLink := preload("res://steam_link.gd")
const Relay := preload("res://relay.gd")
const Probe := preload("res://local_game.gd").Probe

var host: SteamLink
var guest: SteamLink
var relay := Relay.new()
var failed := 0


func ok(name: String, cond: bool, detail := "") -> void:
	print("LIVE %s=%s %s" % [name, "ok" if cond else "FAIL", detail])
	if not cond:
		failed += 1


func until(done: Callable, ms := 25000) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		if host.on:
			host.poll()
		if guest.on:
			guest.poll()
		relay.poll()
		if done.call():
			return true
		await process_frame
	return false


func _initialize() -> void:
	await _run()
	print("LIVE done (%d failed)" % failed)
	quit(1 if failed > 0 else 0)


func _run() -> void:
	ok("godotsteam_loaded", SteamLink.available())
	if not SteamLink.available():
		return
	host = SteamLink.new()
	guest = SteamLink.new()
	guest.allow_self = true
	relay.single_room_join = true
	relay.listen(0, "127.0.0.1")
	var room := relay.reserve_room()
	var why := host.host(func() -> Dictionary: return {"room": room, "key": relay.room_key(room), "pair": "0a1b2c3d", "name": "Live", "game": "", "gname": "Live"}, relay)
	ok("steam_answers", why == "", "%s (AppID %d)" % [why, host.app_id])
	if why != "":
		return
	var bad := []
	host.failed.connect(func(w: String): bad.append(w))
	guest.failed.connect(func(w: String): bad.append(w))
	var t := Time.get_ticks_msec()
	ok("lobby_opens", await until(func() -> bool: return host.code != ""), "%d ms" % (Time.get_ticks_msec() - t))
	var info := {}
	guest.found.connect(func(i: Dictionary): info.merge(i))
	t = Time.get_ticks_msec()
	guest.join_code(host.code)
	ok("found_by_code", await until(func() -> bool: return not info.is_empty() or not bad.is_empty()) and info.get("room") == room, "%d ms %s" % [Time.get_ticks_msec() - t, bad])
	if info.is_empty():
		return
	var port := int(str(info.server).get_slice(":", 1))
	t = Time.get_ticks_msec()
	var look := Probe.new("127.0.0.1", port, "%s~%s" % [room, info.key], 15000, "Live guest")
	await until(func() -> bool:
		look.poll()
		return not look.result.is_empty())
	ok("relay_reached_through_steam", look.result.get("state") == "waiting" and relay.guest_name(room) == "Live guest", "%d ms %s" % [Time.get_ticks_msec() - t, look.result])
	# 1 MB through the tunnel, answered by the relay line by line
	var line := StreamPeerTCP.new()
	line.connect_to_host("127.0.0.1", port)
	await until(func() -> bool:
		line.poll()
		return line.get_status() == StreamPeerTCP.STATUS_CONNECTED)
	var out := PackedByteArray()
	for i in 1000:
		out.append_array(("{\"t\":\"ping\",\"p\":\"%s\"}\n" % "x".repeat(1000)).to_utf8_buffer())
	var left := [out] # in arrays: a lambda keeps its own copy of a plain local
	var back := [PackedByteArray()]
	t = Time.get_ticks_msec()
	var all := await until(func() -> bool:
		line.poll()
		if not left[0].is_empty():
			left[0] = left[0].slice(line.put_partial_data(left[0])[1])
		if line.get_available_bytes() > 0:
			back[0].append_array(line.get_data(line.get_available_bytes())[1])
		return back[0].count(10) >= 1000)
	var kinds := {}
	for l in back[0].get_string_from_utf8().split("\n", false):
		kinds[l] = int(kinds.get(l, 0)) + 1
	ok("a_megabyte_arrives", all and kinds == {"{\"t\":\"pong\"}": 1000}, "%s in %d ms" % [kinds, Time.get_ticks_msec() - t])
	guest.leave()
	host.stop_host()
	await until(func() -> bool: return false, 500)
	relay.stop()
