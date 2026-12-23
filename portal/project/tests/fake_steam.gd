# SPDX-License-Identifier: GPL-3.0-or-later

# A stand-in for GodotSteam's `Steam` singleton: the calls steam_link.gd and steam_tunnel.gd make, between any number of accounts of one
# process. Each instance is one signed-in account; `net` is what they share. Results arrive with run_callbacks, as in Steam, and a
# connection takes only `send_limit` bytes that the other side has not read yet (then k_EResultLimitExceeded).
extends RefCounted

signal lobby_created(connect: int, lobby_id: int)
signal lobby_match_list(lobbies: Array)
signal lobby_data_update(success: int, lobby_id: int, member_id: int)
signal lobby_invite(inviter: int, lobby: int, game: int)
signal join_requested(lobby_id: int, steam_id: int)
signal network_connection_status_changed(connect_handle: int, connection: Dictionary, old_state: int)


class Net:
	var next := 1000
	var accounts := {} # id -> fake
	var lobbies := {} # id -> {owner, data}
	var sockets := {} # handle -> {owner, port}
	var conns := {} # handle -> {me, other, peer (handle), inbox, open}
	var send_limit := 524288

	func id() -> int:
		next += 1
		return next


var net: Net
var me := 0
var name_ := ""
var status := 0 # of steamInitEx
var online := true
var friend_ids: Array = []
var inits := 0
var _queue: Array[Callable] = []
var _filters := {}


func _init(n: Net, id: int, who: String) -> void:
	net = n
	me = id
	name_ = who
	net.accounts[id] = self


func steamInitEx(_app: int, _embed: bool) -> Dictionary:
	inits += 1
	return {"status": status, "verbal": ""}


func isSteamRunning() -> bool:
	return status != 2


func loggedOn() -> bool:
	return online


func initRelayNetworkAccess() -> void:
	pass


func getSteamID() -> int:
	return me


func run_callbacks() -> void:
	var now := _queue.duplicate()
	_queue.clear()
	for c: Callable in now:
		c.call()


func getFriendCount(_flags: int) -> int:
	return friend_ids.size()


func getFriendByIndex(i: int, _flags: int) -> int:
	return friend_ids[i]


func getFriendPersonaState(id: int) -> int:
	return 1 if net.accounts.has(id) and net.accounts[id].online else 0


func getFriendPersonaName(id: int) -> String:
	return net.accounts[id].name_ if net.accounts.has(id) else ""


func createLobby(_type: int, _seats: int) -> void:
	var l := net.id()
	net.lobbies[l] = {"owner": me, "data": {}}
	_queue.append(func(): lobby_created.emit(1, l))


func leaveLobby(l: int) -> void:
	net.lobbies.erase(l)


func setLobbyData(l: int, k: String, v: String) -> bool:
	net.lobbies[l].data[k] = v
	return true


func getLobbyData(l: int, k: String) -> String:
	return str(net.lobbies[l].data.get(k, "")) if net.lobbies.has(l) else ""


func requestLobbyData(l: int) -> bool:
	_queue.append(func(): lobby_data_update.emit(1 if net.lobbies.has(l) else 0, l, l))
	return true


func addRequestLobbyListStringFilter(k: String, v: String, _cmp: int) -> void:
	_filters[k] = v


func addRequestLobbyListDistanceFilter(_d: int) -> void:
	pass


func requestLobbyList() -> void:
	var want := _filters
	_filters = {}
	_queue.append(func():
		lobby_match_list.emit(net.lobbies.keys().filter(func(l: int) -> bool:
			return want.keys().all(func(k: String) -> bool: return str(net.lobbies[l].data.get(k, "")) == want[k]))))


func inviteUserToLobby(l: int, id: int) -> bool:
	if not net.accounts.has(id):
		return false
	var them = net.accounts[id]
	them._queue.append(func(): them.lobby_invite.emit(me, l, 480))
	return true


func createListenSocketP2P(port: int, _o: Dictionary) -> int:
	var s := net.id()
	net.sockets[s] = {"owner": me, "port": port}
	return s


func closeListenSocket(s: int) -> bool:
	return net.sockets.erase(s)


func connectP2P(id: int, port: int, _o: Dictionary) -> int:
	var a := net.id()
	var b := net.id()
	net.conns[a] = {"me": me, "other": id, "peer": b, "inbox": [], "open": true}
	net.conns[b] = {"me": id, "other": me, "peer": a, "inbox": [], "open": true}
	for s: int in net.sockets:
		if net.sockets[s].owner == id and net.sockets[s].port == port:
			var them = net.accounts[id]
			them._queue.append(func(): them.network_connection_status_changed.emit(b, {"connection_state": 1, "listen_socket": s, "identity": me}, 0))
			return a
	_queue.append(func(): network_connection_status_changed.emit(a, {"connection_state": 5, "listen_socket": 0, "identity": id}, 1))
	return a


func acceptConnection(_h: int) -> int:
	return 1


func closeConnection(h: int, _why: int, _text: String, _linger: bool) -> bool:
	if not net.conns.has(h):
		return false
	var other: int = net.conns[h].peer
	net.conns.erase(h)
	if net.conns.has(other):
		net.conns[other].open = false
		var them = net.accounts[net.conns[other].me]
		them._queue.append(func(): them.network_connection_status_changed.emit(other, {"connection_state": 4, "listen_socket": 0, "identity": me}, 3))
	return true


func sendMessageToConnection(h: int, bytes: PackedByteArray, _flags: int) -> Dictionary:
	if not net.conns.has(h) or not net.conns[h].open or not net.conns.has(net.conns[h].peer):
		return {"result": 3}
	var inbox: Array = net.conns[net.conns[h].peer].inbox
	if inbox.reduce(func(n: int, m: PackedByteArray) -> int: return n + m.size(), 0) + bytes.size() > net.send_limit:
		return {"result": 25}
	inbox.append(bytes.duplicate())
	return {"result": 1}


func receiveMessagesOnConnection(h: int, most: int) -> Array:
	var out: Array = []
	if net.conns.has(h):
		while not net.conns[h].inbox.is_empty() and out.size() < most:
			out.append({"payload": net.conns[h].inbox.pop_front()})
	return out
