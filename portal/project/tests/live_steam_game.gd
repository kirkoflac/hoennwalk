# SPDX-License-Identifier: GPL-3.0-or-later

# Two real games over the real Steam client, by hand: sh portal/steam.sh --live <ROM> (your own dump; Steam running and signed in).
# One process with the shell's two seats, as check_two_players_play.gd, but seat 2 knows nothing of seat 1's address: it finds the game by
# its Steam code and its client's line crosses Steam. One account plays both sides, so this is not the route between two homes (docs/steam.md).
extends SceneTree

const Seats := preload("res://seats.gd")
const TwoPlayers := preload("res://two_players.gd")
const BetaScope := preload("res://beta_scope.gd")
const Portal := preload("res://portal.gd")
const SteamLink := preload("res://steam_link.gd")

var failed := 0
var guest: SteamLink
var shell: Control


func ok(name: String, cond: bool, detail := "") -> void:
	print("LIVE %s=%s %s" % [name, "ok" if cond else "FAIL", detail.left(300)])
	if not cond:
		failed += 1


func until(done: Callable, ms: int) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		if guest != null:
			guest.poll()
		if done.call():
			return true
		await process_frame
		OS.delay_msec(4)
	return false


func in_room(i: int) -> bool:
	return shell.mains[i].status.get("in_room", false)


# A value of a seat's own Lua (run_lua only says whether the chunk ran)
func lua(i: int, expr: String) -> bool:
	return shell.mains[i].core.run_lua("assert(%s)" % expr)


func _initialize() -> void:
	BetaScope.active = false
	await _run(OS.get_cmdline_user_args())
	print("LIVE done (%d failed)" % failed)
	if guest != null:
		guest.leave()
	if shell != null:
		shell.quit_both()
	quit(1 if failed > 0 else 0)


func _run(args: PackedStringArray) -> void:
	var scratch := ProjectSettings.globalize_path("user://steam-live-%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(scratch)
	Seats.base = scratch
	Seats.proc_dir = ""
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	await process_frame
	var imported: Dictionary = first.library.import_file(args[0] if not args.is_empty() else "")
	ok("rom_accepted", imported.has("sha1"), str(imported.get("error", "")))
	ok("steam_in_this_build", first.steam_ctl.link != null)
	if failed > 0:
		return
	first.selected_rom = imported.sha1
	ok("two_seats", TwoPlayers.enter(first) == "")
	shell = TwoPlayers.active
	await process_frame
	var host: Node = shell.mains[0]
	var other: Node = shell.mains[1]
	# seat 1 hosts, as its host screen does: a reserved room, opened on Steam, then its own game in it
	host._as_seat()
	ok("relay_starts", host.start_relay() == "")
	var room: String = host.relay.reserve_room()
	host.hosted[room] = {"game": "", "name": "Host", "pair": "0a1b2c3d", "gname": "Live"}
	var why: String = host.steam_ctl.open_room(room, 1)
	ok("steam_answers", why == "", why)
	if failed > 0:
		return
	Seats.current = 0
	ok("lobby_opens", await until(func() -> bool: return host.steam_ctl.link.code != "", 25000))
	host._as_seat()
	host._play(room, "127.0.0.1:%d" % host.relay.port(), true, false)
	Seats.current = 0
	ok("host_in_its_room", await until(in_room.bind(0), 90000), str(host.status))
	# seat 2 only has the code
	guest = SteamLink.new()
	guest.allow_self = true
	guest.my_name = "Guest"
	var info := {}
	var bad := []
	guest.found.connect(func(i: Dictionary): info.merge(i))
	guest.failed.connect(func(w: String): bad.append(w))
	guest.join_code(host.steam_ctl.link.code)
	ok("found_by_code", await until(func() -> bool: return not info.is_empty() or not bad.is_empty(), 25000) and info.get("room") == room, str(bad))
	if failed > 0:
		return
	other._as_seat()
	other.selected_rom = host.selected_rom
	other._play(Portal.with_key(str(info.room), str(info.key)), str(info.server), true, false)
	Seats.current = 0
	ok("guest_in_the_room_through_steam", await until(in_room.bind(1), 90000), str(other.status))
	ok("host_knows_the_partner_is_on_steam", host.steam_ctl.link.guest_id() != "")
	if failed > 0:
		return
	for i in 2:
		lua(i, "(function() steam_n = 0; steam_cb = callbacks:add('frame', function() steam_n = steam_n + 1 end); return true end)()")
	await until(func() -> bool: return false, 20000)
	for i in 2:
		ok("seat_%d_game_runs" % (i + 1), lua(i, "steam_n > 600"))
		ok("seat_%d_still_connected" % (i + 1), in_room(i))
	# the partner's line falls, as when a connection drops: the client dials again by itself and Steam carries the new line
	guest._out[0].tunnel.close()
	ok("line_lost", await until(func() -> bool: return not in_room(1), 20000))
	ok("guest_comes_back_by_itself", await until(in_room.bind(1), 60000), str(other.status))
	ok("host_never_left", in_room(0))
