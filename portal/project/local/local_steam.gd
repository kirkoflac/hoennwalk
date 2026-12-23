# SPDX-License-Identifier: GPL-3.0-or-later

# Online play through Steam on the Local game screen: the host's "Play online with Steam" with its code and the friends to invite, and the
# guest's search by that code, by an invitation, or by the host a save file remembers. Created by local_game.gd, which keeps the state;
# steam_link.gd does the work. Without Steam in the build (scr.steam null) nothing here shows.
extends RefCounted

const CrashLog := preload("res://crash_log.gd")
const JoinGame := preload("res://join_game.gd")
const Lang := preload("res://lang.gd")
const SteamLink := preload("res://steam_link.gd")
const UI := preload("res://ui.gd")

const FRIENDS_SHOWN := 12
const REACH_MS := 15000 # a first look at the host may wait for Steam to find a route
const SEARCH_S := 60.0 # steam_link.gd ends a search itself, sooner; this only keeps the Wi-Fi's shorter limit away from it

var scr # the screen this helper works for
var box: VBoxContainer # the host page's Steam section
var looking := false # a search of this screen is under way


func _init(screen) -> void:
	scr = screen


# Methods, not lambdas: Godot drops their connections when this helper goes with its screen
func listen() -> void:
	if scr.steam == null:
		return
	scr.steam.hosting_ready.connect(_fill)
	scr.steam.failed.connect(_on_failed)
	scr.steam.found.connect(_on_found)


static func why_text(why: String) -> String:
	match why:
		"no_steam":
			return Lang.t("Steam is not running. Start Steam, sign in and try again.")
		"offline":
			return Lang.t("Steam is not connected. Check that Steam is signed in and online.")
		"no_lobby":
			return Lang.t("Steam did not open the game to your partner. Try again.")
		"not_found":
			return Lang.t("Nobody is hosting that game on Steam right now. Check the code, and that your partner still has the game open.")
		"ambiguous":
			return Lang.t("Two games answer to that code. Ask your partner for a new one.")
		"bad_code":
			return Lang.t("The host did not accept that code. Type it again as your partner sees it.")
		"version":
			return Lang.t("Your partner has another version of the portal. Both need the same one.")
		"not_hosting":
			return Lang.t("Your partner has closed the game.")
		"no_answer":
			return Lang.t("Your partner's game did not answer through Steam. Try again in a moment.")
	return Lang.t("Steam reported an error. Restart Steam and try again.")


# ---- host ----


# The section of the host's page, under the Wi-Fi code
func build_host(parent: VBoxContainer) -> void:
	if scr.steam == null or not scr.steam_open.is_valid():
		return
	box = VBoxContainer.new()
	box.name = "steam_box"
	box.add_theme_constant_override("separation", 12)
	parent.add_child(box)
	_fill()
	if str(scr.continue_plan.get("steam", "")) != "": # this game was last played through Steam: its partner looks for it there
		_open()


func _fill(note := "") -> void:
	if box == null or not is_instance_valid(box):
		return
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	if scr.steam.hosting() and scr.steam.code != "":
		box.add_child(_centred(Lang.t("Steam code, for a partner anywhere"), "DimLabel"))
		var code := UI.label(scr.steam.code, "TitleLabel", false)
		code.name = "steam_code"
		code.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(code)
		box.add_child(_centred(Lang.t("Your partner opens Join with a code and types it, with Steam running."), "DimLabel"))
		var row := HFlowContainer.new()
		row.alignment = FlowContainer.ALIGNMENT_CENTER
		row.add_theme_constant_override("h_separation", 12)
		box.add_child(row)
		var ask := UI.button(Lang.t("Invite a Steam friend"), _pick_friend)
		ask.name = "steam_invite"
		row.add_child(ask)
		var copy := UI.button(Lang.t("Copy the code"), func(): DisplayServer.clipboard_set(scr.steam.code))
		copy.name = "steam_copy"
		row.add_child(copy)
	elif scr.steam.hosting():
		box.add_child(_centred(Lang.t("Asking Steam for a code..."), "DimLabel"))
	else:
		var b: Button = scr._button(Lang.t("Play online with Steam"), _open)
		b.name = "steam_host"
		box.add_child(b)
	if note != "":
		var l := _centred(note, "DimLabel")
		l.name = "steam_note"
		box.add_child(l)


func _open() -> void:
	CrashLog.note("steam", "host")
	var why: String = scr.steam_open.call(scr.room_code)
	_fill(why_text(why) if why != "" else "")


func _pick_friend() -> void:
	var list: Array = scr.steam.friends()
	var acts: Array = []
	for f: Dictionary in list.slice(0, FRIENDS_SHOWN):
		acts.append({"text": str(f.name), "name": "steam_friend_%s" % f.id, "on": _invite.bind(str(f.id), str(f.name))})
	acts.append({"text": Lang.t("Cancel"), "cancel": true, "on": func(): pass})
	var body := Lang.t("No Steam friend is online. Send your partner the code instead.") if list.is_empty() else Lang.t("Only friends who are online are listed. They need Tetherwalk open, with Steam on.")
	UI.choice(Lang.t("Invite a Steam friend"), body, acts, {"name": "SteamFriends"})


func _invite(id: String, who: String) -> void:
	_fill(Lang.t("Invitation sent to %s.") % who if scr.steam.invite(id) else Lang.t("Steam did not send the invitation. Send the code instead."))


# ---- guest ----


func on_steam() -> bool:
	return str(scr.join_target.get("steam", "")) != ""


# A typed Steam code. False when the code is not one of Steam's (four letters: a game on this Wi-Fi).
func search(code: String) -> bool:
	if not SteamLink.is_code(code):
		return false
	if scr.steam == null:
		scr.join_status.text = Lang.t("That is a Steam code, and Steam is not part of this version of the portal.")
		return true
	scr.steam.my_name = scr.my_name
	_card(Lang.t("Looking for the game %s on Steam") % code)
	_began(scr.steam.join_code(code))
	return true


func join_lobby(lobby: int, from: String) -> void:
	if scr.steam == null:
		return
	scr.steam.my_name = scr.my_name
	_card(JoinGame.waiting_text(from))
	_began(scr.steam.join_lobby(lobby))


# Continue: the host of this save file is looked for on Steam beside the search on the Wi-Fi; whichever answers first wins
func continue_too() -> void:
	var id := str(scr.continue_plan.get("steam", ""))
	if scr.steam == null or id == "":
		return
	scr.steam.my_name = scr.my_name
	if scr.steam.join_host(id) == "":
		looking = true
		scr.wait_note.text = Lang.t("Looking for the game on this Wi-Fi and on Steam")


func _card(title: String) -> void:
	scr._stop_finding()
	scr.join_status.text = ""
	if scr.room_edit != null:
		scr.room_edit.release_focus()
	scr.wait_title.text = title
	scr.wait_note.text = ""
	scr.wait_host.text = ""
	scr.wait_dots.show()
	scr.join_game.hide()
	scr.look_again.hide()
	scr.main_box.hide()
	scr.wait_box.show()


func _began(why: String) -> void:
	looking = why == ""
	if looking:
		CrashLog.note("steam", "look for a game")
		scr.set_process(true)
	else:
		_say(why)


func _on_found(info: Dictionary) -> void:
	if not looking:
		return
	looking = false
	CrashLog.note("steam", "the host answered")
	scr.continuing = false
	scr._stop_finding()
	var i := JoinGame.found(str(info.server), str(info.room), str(info.key), str(info.pair), str(info.name), str(info.game), "", str(info.gname))
	i["steam"] = str(info.steam)
	scr._proceed(i)


func _on_failed(why: String) -> void:
	if box != null and not looking:
		_fill(why_text(why))
	if not looking:
		return
	looking = false
	CrashLog.note("steam", "no game: " + why)
	if scr.continue_guest and not scr._in_code:
		if not scr.continuing: # the Wi-Fi gave up before: now nobody is left to answer
			scr._continue_failed()
		return
	_say(why)


func _say(why: String) -> void:
	scr.wait_dots.hide()
	scr.wait_title.text = Lang.t("No game found")
	scr.wait_note.text = why_text(why)
	scr.look_again.text = Lang.t("Try again")
	scr.look_again.visible = scr._code != "" and SteamLink.is_code(scr._code)


# The join is given up: the line to the host closes with it
func cancel() -> void:
	looking = false
	if scr.steam != null and scr.steam.on:
		scr.steam.leave()


func _centred(text: String, variation: String) -> Label:
	var l: Label = scr._label(text, variation)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return l
