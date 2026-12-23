# Online play through Steam

Two players in different homes can play one game together through Steam. The host's portal shows an eight-character code; the partner types it, or
accepts an invitation. No port has to be opened on a router. Whether Steam relays the
connection or lets the two PCs reach each other directly (and so see each other's IP address) follows each player's own Steam setting.

It is **experimental**, for **Windows and Linux PCs**, and **only in a copy you build yourself** (below): there is no download.
Android has no Steam.

## Add it to your build

```sh
sh portal/build.sh --linux       # or: sh portal/build.sh (Windows)
sh portal/steam.sh               # downloads GodotSteam 4.24 (Steamworks 1.65), checks its SHA-256 and puts it in the project
godot --path portal/project      # run it, or make a package with portal/export.sh
```

`sh portal/steam.sh --remove` takes it out again. The Android export refuses to run while it is in. Nothing it downloads is committed.

## Play

Both players need Steam running and signed in, with **different Steam accounts**, the same portal version, and each their own copy of the game.

1. **Host:** create a game together, as for the Wi-Fi. On the host's screen press **Play online with Steam**.
2. Send your partner the code under "Steam code, for a partner anywhere", or press **Invite a Steam friend** (friends who are online are listed).
3. **Partner:** **Join with a code**, type the eight characters and press **Join**. Or answer the invitation, which shows over the lobby.
4. The host presses **Start the game**.

Next time both press **Continue**: the save file remembers the partner's Steam account, so no code is needed. If the connection drops, the game
reconnects by itself while the host keeps the game open.

After its first use the portal connects to Steam whenever it opens, so that invitations arrive. **Settings > Network > Connect to Steam at the
start** turns that off.

## Spacewar (AppID 480)

Every Steam program needs an application ID. Until the project has its own, the portal uses **480, Spacewar**, the one Valve offers for testing.
What that means:

- Steam shows you as playing *Spacewar*. You do not have to own or install anything; Steam may add Spacewar to your library.
- Other programs use 480 too. The portal marks its own lobbies and ignores all others, and an invitation from another program is not shown.
- An invitation accepted **in Steam itself** may start Valve's Spacewar when the portal is closed. Open the portal first, or use the code.

480 is for testing. A public release needs its own AppID from Valve: set the project setting `tetherwalk/steam_app_id`, or the environment
variable `COOP_STEAM_APPID` for one run. Both players must use the same one.

## Limits

- PC only, and no voice chat: voice is UDP, and only the game's own line crosses Steam. Use Steam's voice or another program.
- One Steam account cannot join itself. Two windows on one PC have [their own way to play](guide.md#two-players-on-one-pc).
- The code is good while the host's game is open. Each time the host opens the game to Steam there is a new one.

## Test it

| What | How | Needs |
|---|---|---|
| The link, tunnel, relay and screens on a stand-in Steam | `node --test portal/steam.test.mjs` | Godot |
| Lobby, search by code, connection and 1 MB of traffic on the real Steam | `sh portal/steam.sh --live` | Steam running |
| Two real games: join by code, 20 s of play, a dropped line | `sh portal/steam.sh --live <ROM>` | Steam running, your own dump |

The live checks use one account for both sides, inside one process, so Steam never has to find a route between two networks. **Two accounts in two
homes have not been tried yet.** To try it: two PCs on different networks (a phone's mobile data will do for one), each with its own
account; host on one, join by code on the other, walk around, fight a trainer, trade; pull the network of one for ten seconds; then close both and
**Continue** without a code. Then swap roles, and try an invitation.

## Licence

**Share the source code, not a build with Steam in it.** Hoennwalk is a modified version of [Tetherwalk](https://github.com/tetherwalk/tetherwalk), which is
GPL-3.0-or-later. GodotSteam is MIT, but Valve's `steam_api` library, which it loads, is proprietary. Building and running the two together for
yourself is fine under the GPL. **Distributing** them together would need an additional permission (GPL section 7) from Tetherwalk's copyright holder,
who was asked in December 2026 and **has not given it**. So Hoennwalk has no downloads, and each player builds their own copy. Valve's library
also comes under the Steamworks SDK Access Agreement. This is a reading of the licences, not legal advice.

How it works on the wire: [protocol.md, "Online play through Steam"](protocol.md#online-play-through-steam). What Steam learns: [PRIVACY](../PRIVACY.md).
