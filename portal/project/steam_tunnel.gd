# SPDX-License-Identifier: GPL-3.0-or-later

## One TCP line of the game carried over one Steam connection (steam_link.gd makes and authorises it; docs/protocol.md "Online play through
## Steam"). It moves bytes both ways and knows nothing of the protocol inside. Nothing here blocks: when Steam's send buffer or the TCP
## peer is full the bytes wait here and nothing more is read from the other side, so a slow line slows its sender instead of growing.
extends RefCounted

const CHUNK := 32768 # read from the TCP side at a time; far under Steam's 512 KB limit for one message
const MAX_HELD := 262144 # bytes waiting for the TCP side before Steam's messages are left in Steam's own queue
const MESSAGES := 32 # taken from Steam per call
const SEND_FLAGS := 9 # k_nSteamNetworkingSend_ReliableNoNagle: ordered and complete, sent at once
const RESULT_OK := 1
const RESULT_LIMIT := 25 # k_EResultLimitExceeded: the send buffer is full, the same bytes are offered again later

var api: Object
var conn := 0
var tcp: StreamPeerTCP
var peer_gone := false # Steam said the other side closed: what already arrived is still delivered
var ended := false
var _up := PackedByteArray() # read from TCP, not yet taken by Steam
var _down := PackedByteArray() # received from Steam, not yet taken by TCP


func _init(steam: Object, connection: int, line: StreamPeerTCP) -> void:
	api = steam
	conn = connection
	tcp = line


func poll() -> void:
	if ended:
		return
	tcp.poll()
	var open := tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED
	if open:
		_pull()
		_push()
		open = tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED
	if not peer_gone:
		_send()
	if ended:
		return
	if not open and (_up.is_empty() or peer_gone):
		close()
	elif peer_gone and _down.is_empty() and _pull() == 0:
		close()


## Both sides are closed; Steam still delivers what it already took (linger)
func close() -> void:
	if ended:
		return
	ended = true
	tcp.disconnect_from_host()
	api.closeConnection(conn, 0, "", true)


# Steam -> _down. How many messages came.
func _pull() -> int:
	if _down.size() >= MAX_HELD:
		return -1
	var got: Array = api.receiveMessagesOnConnection(conn, MESSAGES)
	for m: Dictionary in got:
		_down.append_array(m.get("payload", PackedByteArray()))
	return got.size()


# _down -> TCP
func _push() -> void:
	if _down.is_empty():
		return
	var res := tcp.put_partial_data(_down)
	if res[0] == OK and res[1] > 0:
		_down = _down.slice(res[1])


# TCP -> Steam
func _send() -> void:
	for _i in 8:
		if _up.is_empty():
			if tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED:
				return
			var n := mini(tcp.get_available_bytes(), CHUNK)
			if n <= 0:
				return
			var got := tcp.get_data(n)
			if got[0] != OK:
				return
			_up = got[1]
		var r := int(api.sendMessageToConnection(conn, _up, SEND_FLAGS).get("result", 0))
		if r == RESULT_LIMIT:
			return
		if r != RESULT_OK: # the connection is gone
			close()
			return
		_up = PackedByteArray()
