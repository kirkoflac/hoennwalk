# SPDX-License-Identifier: GPL-3.0-or-later

## Online play through Steam (docs/protocol.md "Online play through Steam"). Steam replaces only the wire: the host's game keeps its own relay
## (relay.gd) and the guest's client keeps dialing a TCP address, here a port of this device whose bytes travel over Steam's peer-to-peer
## network, which gets through home routers.
##
##   Hosting: host() opens an invisible lobby, which is how a partner finds this device, and a listen socket. The code on the screen has two
##   halves: the first is in the lobby (anybody can search it), the second never leaves this device except as a yes or no to a partner who sent
##   it. A partner enters with the whole code, by an invitation of this session, or as the partner a save file remembers: Steam proves who
##   a connection comes from, so a remembered Steam id is enough.
##   Joining: join_code / join_host / join_lobby find the host, ask it about its game (`found` carries it) and open the local port.
##
## GodotSteam (the `Steam` singleton, portal/steam.sh) is optional: without it available() is false and the portal shows no Steam control.
## The singleton is only ever reached through `api`, so the checks run on a stand-in (tests/fake_steam.gd). Call poll every frame.
extends RefCounted

const Relay := preload("res://relay.gd")
const SteamTunnel := preload("res://steam_tunnel.gd")

signal hosting_ready # the lobby is open: `code` is the one to show
signal failed(why: String) # hosting or joining did not work: a code for LocalSteam.why_text
signal found(info: Dictionary) # {server, room, key, pair, name, game, gname, steam}: JoinGame.found() plus the host's Steam id (text)
signal invited(from: String, lobby: int, accepted: bool) # accepted: the player already said yes in Steam itself

const APP_ID := 480 # Spacewar, Valve's public test application, until the project has its own (project setting or COOP_STEAM_APPID)
const VERSION := 1 # of the greeting below
const PORT := 7 # the virtual port of the listen socket
const HALF := 4 # letters in each half of a code
const CODE_LEN := HALF * 2
const KEY_MARK := "tetherwalk" # lobby data; also what tells our lobbies from everybody else's under Spacewar
const KEY_CODE := "tw_code"
const KEY_HOST := "tw_host"
const LOBBY_INVISIBLE := 3 # searches find it, friends' lists do not show it
const LOBBY_SEATS := 16 # nobody needs to enter the lobby; a stranger who does must not fill it (a full lobby is not found)
const DISTANCE_WORLDWIDE := 3
const FRIEND_IMMEDIATE := 4
const STATE_CONNECTING := 1
const STATE_CONNECTED := 3
const STATE_CLOSED_BY_PEER := 4
const STATE_PROBLEM := 5
const SEND_FLAGS := 9
const MAX_GREETING := 2048
const MAX_WAITING := 16 # connections that have not greeted yet
const MAX_WRONG := 5 # wrong codes from one Steam account
const MAX_WRONG_ALL := 60 # and from all of them: past it only invited and remembered partners get in

var api: Object
var app_id := APP_ID
var on := false # Steam answered: callbacks run
var code := "" # the code of the game being hosted, "" while there is none
var my_name := "" # what a host is told about this guest
var search_ms := 20000
var retry_ms := 1000 # a lobby made a moment ago takes a second or so to be found
var greet_ms := 20000 # a first connection may need Steam to find a route
var allow_self := false # only for the live check, which has one account

var _hosting := false
var _lobby := 0
var _socket := 0
var _answer: Callable # -> Dictionary: what a partner is told of the game (room, key, pair, name, game, gname); {} = no game now
var _relay: Object # the relay the lines go to
var _trusted := {} # Steam ids that need no code
var _wrong := {}
var _wrong_all := 0
var _in := {} # connection -> {id, at, tcp, tunnel}: the partners' connections of a host
var _search := {} # {filters, until, next, busy, secret}
var _ask := {} # {conn, host, secret, until}: the question about the host's game
var _host := 0 # the host this device joined
var _secret := ""
var _door: TCPServer # the local port the game dials
var _out: Array[Dictionary] = [] # {tcp, conn, tunnel, at}: the lines of the game that go to the host
var _crypto := Crypto.new()


func _init(steam: Object = null) -> void:
	api = steam if steam != null else (Engine.get_singleton("Steam") if available() else null)
	app_id = int(ProjectSettings.get_setting("tetherwalk/steam_app_id", APP_ID))
	var env := OS.get_environment("COOP_STEAM_APPID")
	if env.is_valid_int() and int(env) > 0:
		app_id = int(env)


static func available() -> bool:
	return Engine.has_singleton("Steam")


## A code this file made, as typed: tells it from the four letters of a local game's room
static func is_code(text: String) -> bool:
	return text.length() == CODE_LEN


## The lobby Steam asks a freshly started app to join ("+connect_lobby <id>"), 0 for none
static func lobby_of_args(args: PackedStringArray) -> int:
	var i := args.find("+connect_lobby")
	return int(args[i + 1]) if i >= 0 and i + 1 < args.size() and args[i + 1].is_valid_int() else 0


## Connects to the Steam client. "" when it is there and signed in, else "no_steam", "offline" or "error".
func start() -> String:
	if api == null:
		return "no_steam"
	if not on:
		var r: Dictionary = api.steamInitEx(app_id, false)
		if int(r.get("status", 1)) != 0:
			return "no_steam" if int(r.get("status", 1)) == 2 or not api.isSteamRunning() else "error"
		on = true
		api.lobby_created.connect(_on_lobby_created)
		api.lobby_match_list.connect(_on_lobbies)
		api.lobby_data_update.connect(_on_lobby_data)
		api.lobby_invite.connect(_on_invite)
		api.join_requested.connect(_on_join_requested) # a method, as the others: a lambda here outlives GDScript at exit and crashes there
		api.network_connection_status_changed.connect(_on_connection)
		api.initRelayNetworkAccess() # the routes are measured now, not when the first partner connects
	return "" if api.loggedOn() else "offline"


func my_id() -> int:
	return int(api.getSteamID()) if on else 0


func poll() -> void:
	if not on:
		return
	api.run_callbacks()
	var now := Time.get_ticks_msec()
	_poll_search(now)
	_poll_ask(now)
	_poll_in(now)
	_poll_out(now)


# ---- hosting ------------------------------------------------------------------------------------------------------------------------


## Opens this device's game to a partner. answer: see _answer; relay: relay.gd, listening; known: Steam ids (text) a save file remembers.
## "" when it started (hosting_ready or failed follows), else start's reason.
func host(answer: Callable, relay: Object, known: Array = []) -> String:
	var why := start()
	if why != "":
		return why
	stop_host()
	_socket = int(api.createListenSocketP2P(PORT, {}))
	if _socket == 0:
		return "error"
	_hosting = true
	_answer = answer
	_relay = relay
	for id in known:
		if str(id).is_valid_int() and int(str(id)) != 0:
			_trusted[int(str(id))] = true
	api.createLobby(LOBBY_INVISIBLE, LOBBY_SEATS)
	return ""


func hosting() -> bool:
	return _hosting


func stop_host() -> void:
	for h: int in _in.keys():
		_drop_in(h)
	if _lobby != 0:
		api.leaveLobby(_lobby)
	if _socket != 0:
		api.closeListenSocket(_socket)
	_lobby = 0
	_socket = 0
	_hosting = false
	code = ""
	_trusted = {}
	_wrong = {}
	_wrong_all = 0


## The partner playing through Steam now, "" when none
func guest_id() -> String:
	for h: int in _in:
		if _in[h].tunnel != null:
			return str(_in[h].id)
	return ""


## Friends who are signed in: [{id (text), name}], by name
func friends() -> Array:
	var out: Array = []
	if not on:
		return out
	for i in int(api.getFriendCount(FRIEND_IMMEDIATE)):
		var id := int(api.getFriendByIndex(i, FRIEND_IMMEDIATE))
		if int(api.getFriendPersonaState(id)) != 0:
			out.append({"id": str(id), "name": str(api.getFriendPersonaName(id))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.name).naturalnocasecmp_to(str(b.name)) < 0)
	return out


## Sends a friend an invitation to the game being hosted; that friend then needs no code
func invite(id: String) -> bool:
	if _lobby == 0 or not id.is_valid_int() or not api.inviteUserToLobby(_lobby, int(id)):
		return false
	_trusted[int(id)] = true
	return true


func _on_lobby_created(result: int, lobby: int) -> void:
	if not _hosting or _lobby != 0:
		if result == 1:
			api.leaveLobby(lobby) # the host left before Steam answered
		return
	if result != 1:
		stop_host()
		failed.emit("no_lobby")
		return
	_lobby = lobby
	var made := ""
	for b in _crypto.generate_random_bytes(CODE_LEN):
		made += Relay.ALPHABET[b % Relay.ALPHABET.length()]
	api.setLobbyData(lobby, KEY_MARK, str(VERSION))
	api.setLobbyData(lobby, KEY_HOST, str(my_id()))
	api.setLobbyData(lobby, KEY_CODE, made.left(HALF))
	code = made
	hosting_ready.emit()


func _poll_in(now: int) -> void:
	for h: int in _in.keys():
		var c: Dictionary = _in[h]
		if c.tunnel != null:
			c.tunnel.poll()
			if c.tunnel.ended:
				_drop_in(h)
		elif c.tcp != null:
			c.tcp.poll()
			match c.tcp.get_status():
				StreamPeerTCP.STATUS_CONNECTED:
					_say(h, {"ok": true})
					c.tunnel = SteamTunnel.new(api, h, c.tcp)
					c.tunnel.peer_gone = c.gone
				StreamPeerTCP.STATUS_ERROR, StreamPeerTCP.STATUS_NONE:
					_refuse(h, "not_hosting")
		elif c.gone or now - c.at > greet_ms:
			_drop_in(h)
		elif c.done:
			pass # answered: the partner closes, or the time above runs out
		else:
			var got: Array = api.receiveMessagesOnConnection(h, 1)
			if not got.is_empty():
				_greeted(h, c, _read(got[0]))


# The first message of a connection says who asks and what for: {"tetherwalk": 1, "want": "info" | "line", "code": the secret half, "name"}
func _greeted(h: int, c: Dictionary, msg: Dictionary) -> void:
	if int(msg.get(KEY_MARK, 0)) != VERSION:
		_refuse(h, "version")
		return
	var why := _let_in(int(c.id), str(msg.get("code", "")))
	if why != "":
		_refuse(h, why)
		return
	var info: Dictionary = _answer.call() if _answer.is_valid() else {}
	if info.is_empty():
		_refuse(h, "not_hosting")
		return
	if msg.get("want") != "line":
		c.done = true
		_say(h, {"ok": true, "info": info})
		return
	var tcp := StreamPeerTCP.new()
	# the relay must know this line for a partner's before it takes it: a line of this device needs no secret and gets the host's seat
	if tcp.bind(0, "127.0.0.1") != OK or tcp.get_local_port() <= 0:
		_refuse(h, "error")
		return
	c.tcp = tcp
	c.port = tcp.get_local_port()
	_relay.tunnels[c.port] = "steam:%d" % int(c.id)
	if tcp.connect_to_host("127.0.0.1", _relay.port()) != OK:
		_refuse(h, "not_hosting")


# "" when this account may enter. The code is only looked at for an account that is not known, and guessing it is bounded.
func _let_in(id: int, secret: String) -> String:
	if _trusted.has(id):
		return ""
	if int(_wrong.get(id, 0)) >= MAX_WRONG or _wrong_all >= MAX_WRONG_ALL:
		return "bad_code"
	if code != "" and secret == code.right(HALF):
		_trusted[id] = true
		return ""
	_wrong[id] = int(_wrong.get(id, 0)) + 1
	_wrong_all += 1
	return "bad_code"


func _refuse(h: int, why: String) -> void:
	_say(h, {"ok": false, "why": why})
	_drop_in(h)


func _drop_in(h: int) -> void:
	var c: Dictionary = _in[h]
	_in.erase(h)
	if c.tunnel != null:
		c.tunnel.close()
		return
	if c.tcp != null: # the relay may not have taken it: its port must not stay marked for whoever gets it next
		_relay.tunnels.erase(c.port)
		c.tcp.disconnect_from_host()
	api.closeConnection(h, 0, "", true)


# ---- joining ------------------------------------------------------------------------------------------------------------------------


## Looks for the game a whole code names. "" when the search started (found or failed follows), else start's reason.
func join_code(typed: String) -> String:
	return _begin_search({KEY_CODE: typed.left(HALF)}, typed.right(HALF))


## Looks for the game of a host this device played with (the Steam id its save file remembers)
func join_host(id: String) -> String:
	return _begin_search({KEY_HOST: id}, "")


## An invitation: the lobby says who hosts
func join_lobby(lobby: int) -> String:
	var why := start()
	if why != "":
		return why
	leave()
	_search = {"lobby": lobby, "until": Time.get_ticks_msec() + search_ms, "next": 0, "busy": true, "secret": ""}
	api.requestLobbyData(lobby)
	return ""


## Stops a search, and closes the line to the host. What the game wrote last (its goodbye) still goes out.
func leave() -> void:
	_search = {}
	if not _ask.is_empty():
		api.closeConnection(_ask.conn, 0, "", false)
		_ask = {}
	for l in _out:
		if l.tunnel != null:
			l.tunnel.poll()
			l.tunnel.close()
		else:
			l.tcp.disconnect_from_host()
			if l.conn != 0:
				api.closeConnection(l.conn, 0, "", false)
	_out.clear()
	if _door != null:
		_door.stop()
	_door = null
	_host = 0
	_secret = ""


func joined() -> bool:
	return _door != null


func _begin_search(filters: Dictionary, secret: String) -> String:
	var why := start()
	if why != "":
		return why
	leave()
	_search = {"filters": filters, "until": Time.get_ticks_msec() + search_ms, "next": 0, "busy": false, "secret": secret}
	return ""


func _poll_search(now: int) -> void:
	if _search.is_empty():
		return
	if now > _search.until:
		_give_up("not_found")
	elif _search.has("filters") and not _search.busy and now >= _search.next:
		_search.busy = true
		api.addRequestLobbyListStringFilter(KEY_MARK, str(VERSION), 0)
		for k: String in _search.filters:
			api.addRequestLobbyListStringFilter(k, _search.filters[k], 0)
		api.addRequestLobbyListDistanceFilter(DISTANCE_WORLDWIDE) # the default only looks near this device's region
		api.requestLobbyList()


func _on_lobbies(lobbies: Array) -> void:
	if not _search.has("filters"):
		return
	_search.busy = false
	_search.next = Time.get_ticks_msec() + retry_ms
	var hosts := {}
	for l in lobbies:
		var id := _host_of(int(l))
		if id != 0:
			hosts[id] = true
	if hosts.size() == 1:
		_ask_host(hosts.keys()[0], _search.secret)
	elif hosts.size() > 1: # two games with one code: the secret half is not shown to somebody who may have copied the first one
		_give_up("ambiguous")


func _on_lobby_data(success: int, lobby: int, _member: int) -> void:
	if int(_search.get("lobby", 0)) != lobby:
		if _asked_about.has(lobby):
			_invite_checked(lobby)
		return
	var id := _host_of(lobby) if success == 1 else 0
	if id != 0:
		_ask_host(id, "")
	else:
		_give_up("not_found")


# The host a lobby of ours names; 0 for this device itself and for a lobby of another program
func _host_of(lobby: int) -> int:
	var id := str(api.getLobbyData(lobby, KEY_HOST))
	if str(api.getLobbyData(lobby, KEY_MARK)) != str(VERSION) or not id.is_valid_int() or (int(id) == my_id() and not allow_self):
		return 0
	return int(id)


func _give_up(why: String) -> void:
	leave()
	failed.emit(why)


func _ask_host(id: int, secret: String) -> void:
	_search = {}
	var h := _call(id, "info", secret)
	if h == 0:
		_give_up("no_answer")
		return
	_ask = {"conn": h, "host": id, "secret": secret, "until": Time.get_ticks_msec() + greet_ms, "gone": false}


func _call(id: int, want: String, secret: String) -> int:
	var h := int(api.connectP2P(id, PORT, {}))
	if h != 0:
		_say(h, {KEY_MARK: VERSION, "want": want, "code": secret, "name": my_name})
	return h


func _poll_ask(now: int) -> void:
	if _ask.is_empty():
		return
	var got: Array = api.receiveMessagesOnConnection(_ask.conn, 1)
	if got.is_empty():
		if _ask.gone or now > _ask.until:
			_give_up("no_answer")
		return
	var msg := _read(got[0])
	if msg.get("ok") != true or not (msg.get("info") is Dictionary):
		_give_up(str(msg.get("why", "no_answer")))
		return
	var door := TCPServer.new()
	if door.listen(0, "127.0.0.1") != OK:
		_give_up("error")
		return
	api.closeConnection(_ask.conn, 0, "", false)
	_host = _ask.host
	_secret = _ask.secret
	_ask = {}
	_door = door
	var info := {"server": "127.0.0.1:%d" % door.get_local_port(), "steam": str(_host)}
	for k in ["room", "key", "pair", "name", "game", "gname"]:
		info[k] = str(msg.info.get(k, ""))
	found.emit(info)


func _poll_out(now: int) -> void:
	if _door == null:
		return
	while _door.is_connection_available():
		var tcp := _door.take_connection()
		tcp.set_no_delay(true)
		_out.append({"tcp": tcp, "conn": 0, "tunnel": null, "at": now, "gone": false})
	for l: Dictionary in _out.duplicate():
		if l.tunnel != null:
			l.tunnel.poll()
			if l.tunnel.ended:
				_out.erase(l)
			continue
		l.tcp.poll()
		if l.tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_end_out(l)
		elif l.conn == 0:
			if l.tcp.get_available_bytes() > 0: # reach_probe.gd opens and closes a line without a word: Steam is not asked for it
				l.at = now
				l.conn = _call(_host, "line", _secret)
				if l.conn == 0:
					_end_out(l)
		else:
			var got: Array = api.receiveMessagesOnConnection(l.conn, 1)
			if not got.is_empty():
				if _read(got[0]).get("ok") == true:
					l.tunnel = SteamTunnel.new(api, l.conn, l.tcp)
					l.tunnel.peer_gone = l.gone
				else:
					_end_out(l)
			elif l.gone or now - l.at > greet_ms:
				_end_out(l) # the game sees its line drop and dials again, as on a network


func _end_out(l: Dictionary) -> void:
	l.tcp.disconnect_from_host()
	if l.conn != 0:
		api.closeConnection(l.conn, 0, "", false)
	_out.erase(l)


# ---- invitations --------------------------------------------------------------------------------------------------------------------

var _asked_about := {} # lobby -> who invited: under Spacewar an invitation may be any program's, so its lobby is read first


func _on_join_requested(lobby: int, friend: int) -> void:
	invited.emit(str(api.getFriendPersonaName(friend)), lobby, true)


func _on_invite(inviter: int, lobby: int, _game: int) -> void:
	if _asked_about.size() >= 16:
		_asked_about.clear()
	_asked_about[lobby] = inviter
	api.requestLobbyData(lobby)


func _invite_checked(lobby: int) -> void:
	var from: int = _asked_about[lobby]
	_asked_about.erase(lobby)
	if _host_of(lobby) == from:
		invited.emit(str(api.getFriendPersonaName(from)), lobby, false)


# ---- both sides ---------------------------------------------------------------------------------------------------------------------


func _on_connection(h: int, info: Dictionary, _old: int) -> void:
	var state := int(info.get("connection_state", 0))
	if state == STATE_CONNECTING and _socket != 0 and int(info.get("listen_socket", 0)) == _socket:
		var waiting := _in.values().filter(func(c: Dictionary) -> bool: return c.tunnel == null).size()
		if waiting >= MAX_WAITING or int(api.acceptConnection(h)) != 1:
			api.closeConnection(h, 0, "", false)
			return
		_in[h] = {"id": int(info.get("identity", 0)), "at": Time.get_ticks_msec(), "tcp": null, "port": 0, "tunnel": null, "gone": false, "done": false}
	elif state == STATE_CLOSED_BY_PEER or state == STATE_PROBLEM:
		if _in.has(h):
			_mark_gone(_in[h])
		elif int(_ask.get("conn", 0)) == h:
			_ask.gone = true
		else:
			for l in _out:
				if l.conn == h:
					_mark_gone(l)


func _mark_gone(line: Dictionary) -> void:
	line.gone = true
	if line.tunnel != null:
		line.tunnel.peer_gone = true


func _say(h: int, msg: Dictionary) -> void:
	api.sendMessageToConnection(h, JSON.stringify(msg).to_utf8_buffer(), SEND_FLAGS)


func _read(m: Dictionary) -> Dictionary:
	var raw: PackedByteArray = m.get("payload", PackedByteArray())
	var j := JSON.new()
	if raw.size() > MAX_GREETING or j.parse(raw.get_string_from_utf8()) != OK or not (j.data is Dictionary):
		return {}
	return j.data
