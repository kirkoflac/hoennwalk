# SPDX-License-Identifier: GPL-3.0-or-later

# Online play through Steam, the shell's side: one link (steam_link.gd) for the whole run, the rooms it opens, the partner it remembers on a
# save file, and the invitations that arrive while the lobby shows. Steam is asked for nothing until the player uses it once; from then on
# ([steam] on) the portal connects at its start, or a friend's invitation would reach nobody.
# A RefCounted controller owned by main.gd (the `*_ctl` members): `shell` is the main Control.
extends RefCounted

const CrashLog := preload("res://crash_log.gd")
const Lang := preload("res://lang.gd")
const SteamLink := preload("res://steam_link.gd")
const UI := preload("res://ui.gd")

var shell # main.gd: owns this controller and holds the state it works on
var link: SteamLink # null: this build has no Steam, or another window of this PC has it
var _invite := {} # {id, from, accepted}: an invitation nobody answered yet
var _told := false # the player in a game was told of it


func _init(main) -> void:
	shell = main


static func offered() -> bool:
	return SteamLink.available()


# api: the checks' stand-in for GodotSteam
func start(api: Object = null) -> void:
	if shell.seat_no() > 1 or (api == null and not SteamLink.available()):
		return
	link = SteamLink.new(api)
	link.invited.connect(_on_invited)
	var lobby := SteamLink.lobby_of_args(OS.get_cmdline_args())
	if lobby != 0:
		_invite = {"id": lobby, "from": "", "accepted": true}
	if lobby != 0 or shell.cfg.get_value("steam", "on", false) == true:
		var why := link.start()
		if why != "":
			CrashLog.note("steam", "not connected: " + why)


func poll() -> void:
	if link == null:
		return
	link.poll()
	if link.on and not shell.cfg.has_section_key("steam", "on"): # used for the first time; a player who turned it off stays off
		shell.cfg.set_value("steam", "on", true)
		shell.roms_ctl._save_cfg()
	if not _invite.is_empty():
		_offer_invite()


# Opens the room a host screen holds to a partner on Steam: "" when Steam was asked for a lobby
func open_room(room: String, slot: int) -> String:
	if link == null or shell.relay == null:
		return "error"
	var rec: Dictionary = shell.roms_ctl._slot_store().get_slot(shell.selected_rom, slot, shell.cfg)
	return link.host(func() -> Dictionary: return _answer(room), shell.relay, [str(rec.get("steam", ""))])


# What a partner who was let in learns: what the Wi-Fi's beacon tells one, and the room itself
func _answer(room: String) -> Dictionary:
	if shell.relay == null or not shell.relay.has_room(room):
		return {}
	var a: Dictionary = shell.play_ctl._hosted_answer(room)
	a["room"] = room
	return a


func close_room() -> void:
	if link != null and link.on:
		link.stop_host()


func game_left() -> void:
	if link != null and link.on:
		link.leave()
		link.stop_host()


# The partner in the room came through Steam: the save file keeps who, so Continue needs no code
func note_guest(sha1: String, slot: int) -> void:
	var id: String = link.guest_id() if link != null and link.on else ""
	if id != "":
		shell.roms_ctl._slot_store().update(sha1, slot, {"steam": id}, shell.cfg)


func _on_invited(from: String, lobby: int, accepted: bool) -> void:
	_invite = {"id": lobby, "from": from, "accepted": accepted}
	_told = false


# Only over the lobby itself: a game, a host screen or a wizard is not left because a friend invites
func _offer_invite() -> void:
	if shell.core != null:
		if not _told:
			_told = true
			shell.panels_ctl._game_notice(Lang.t("%s invites you to play. Leave this game to answer.") % _who())
		return
	if not is_instance_valid(shell.lobby) or not shell.lobby.is_visible_in_tree():
		return
	var i := _invite
	_invite = {}
	if i.accepted:
		_join(i)
		return
	UI.choice(Lang.t("Invitation from Steam"), Lang.t("%s invites you to play together through Steam.") % str(i.from), [
		{"text": Lang.t("Join"), "kind": "primary", "name": "steam_join", "on": _join.bind(i)},
		{"text": Lang.t("Not now"), "cancel": true, "on": func(): pass}], {"name": "SteamInvite"})


func _who() -> String:
	return str(_invite.from) if str(_invite.from) != "" else Lang.t("A friend")


func _join(i: Dictionary) -> void:
	shell.games_ctl._open_join({}, {}, i)
