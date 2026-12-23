<div align="center">

# Hoennwalk

### Two players. Two games. One story, played together.

[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue?style=flat-square)](LICENSE)
[![Status: experimental](https://img.shields.io/badge/status-experimental-orange?style=flat-square)](docs/stability.md)
[![Built with Godot 4](https://img.shields.io/badge/built%20with-Godot%204-478cbf?style=flat-square&logo=godotengine&logoColor=white)](https://godotengine.org)

[**Steam play**](docs/steam.md) · [**Docs**](docs/README.md) · [**The original: Tetherwalk**](https://github.com/tetherwalk/tetherwalk)

</div>

> [!IMPORTANT]
> **Hoennwalk is an unofficial, modified version of [Tetherwalk](https://github.com/tetherwalk/tetherwalk)**, a free, open-source co-op mod for Game Boy
> Advance adventures. It is not made, endorsed or supported by Tetherwalk's author. Please report Hoennwalk's problems
> [here](https://github.com/kirkoflac/hoennwalk/issues), not to Tetherwalk.
>
> **What was changed (since 22 December 2026, by kirkoflac):** online play through Steam on PC was added, and the app was renamed. Everything else
> is Tetherwalk's work, as of its version 0.1.0-alpha.1 and the changes after it listed in the [changelog](CHANGELOG.md).
>
> **It is alpha software.** Nobody has finished a full co-op game with it, and Steam play has not been tried between two homes yet.
>
> **There is no download, only source code.** Steam's library is proprietary and is not in this repository. Please do not share a build that
> contains it: see [Licence](docs/steam.md#licence). For a ready-made app, get the [official Tetherwalk](https://github.com/tetherwalk/tetherwalk/releases), which has no Steam play.

## What it is

- **Real co-op through the story.** Two players play the same adventure together, each on their own device, instead of side by side with one of them carrying the story.
- **Faithful to the original games.** The aim is to stay as close as possible to what makes the games what they are. What would spoil that is put to the community.
- **Your own ROM, untouched.** You bring a ROM dumped from a cartridge you own. Nothing of the games is shipped, and the ROM file is never modified: the mod is applied in memory while the game runs.

## The portal

Recorded in the original Tetherwalk; only the name differs here.

<p align="center">
  <img src="docs/assets/demo-pairing.gif" alt="Two devices pairing in the Tetherwalk portal" width="800">
</p>
<p align="center">
  <img src="docs/assets/demo-story.gif" alt="Continuing a shared game and waiting for the partner in the Tetherwalk portal" width="800">
</p>
<p align="center">
  <img src="docs/assets/demo-battle.gif" alt="Portal settings: partner indicator and overlays" width="800">
</p>

## Quick start

1. **Build** the app from this source, on Windows or Linux: [docs/steam.md](docs/steam.md#add-it-to-your-build). What you need first is in [CONTRIBUTING](CONTRIBUTING.md#prerequisites).
2. **Verify your ROM.** Dump it yourself from a cartridge you own; the app checks it against the [supported games](#supported-games) when you pick it.
3. **Pair.** On one device create a room; on the other join with the code or the QR. Both devices need the same app version, and either the same network or [Steam](docs/steam.md#play) on both PCs.
4. **Play.** The [player's guide](docs/guide.md) walks through the first game; every option is in [settings](docs/settings.md).

> [!NOTE]
> Uninstalling the Android app deletes your saves, and this version cannot export them: see the [release notes](RELEASE-alpha.md) and the [guide](docs/guide.md).

## Supported games

| Game | Language | Status |
|---|---|---|
| Emerald | English | **Beta** |
| FireRed (revision 0) | English | **Beta** |
| LeafGreen (revision 0) | English | **Beta** |
| Radical Red 4.1 (a ROM hack of FireRed that you patch yourself) | English | **Beta**, with known gaps |
| Emerald, FireRed and LeafGreen | Spanish, French, German, Italian | **Experimental** (French, German and Italian are machine translated) |
| FireRed and LeafGreen, revision 1 | English | **Experimental** |

**Beta** means the game passes all the automated tests and has no known softlock on the main story, but no person has played it start to finish yet.
**Experimental** means it works in the tests we have, which are partial, so a bug may block your progress; please report it.
The exact ROM dumps are in [`lua/data/roms.lua`](lua/data/roms.lua) and explained in the [architecture](docs/architecture.md#supported-rom-codes). More on the labels: [stability](docs/stability.md) and [testing](docs/testing.md).

## Features

| Feature | Status |
|---|---|
| Two players through one story, with challenge rules and profiles | Beta |
| Soul Link, leash (tether), solo games and save slots | Beta |
| Three players | Experimental |
| Phone as a controller (from its browser) | Experimental |
| One-window view | Experimental |
| Achievements | Experimental |
| Game controllers | Experimental |
| OBS view and streamer panel | Experimental |
| Extreme+ difficulty | Experimental |
| Randomizer, voice chat (PC only for now), speed x2-x4 | Experimental |
| Android build | Experimental |
| Online play through Steam (PC, [added to your own build](docs/steam.md)) | Experimental |
| Online rooms | Not offered yet |

## FAQ

<details>
<summary><strong>Is this legal? Do I need a ROM?</strong></summary>

Hoennwalk ships no ROM, no game patch and no save file. You bring a ROM you dumped yourself from a cartridge you own. The project does not condone piracy and does not help find ROMs. Radical Red is not included or linked either: you apply its patch to your own FireRed.
</details>

<details>
<summary><strong>Does it modify my ROM file?</strong></summary>

No. The file on disk is only read. The mod writes its code into the in-memory copy of the ROM that mGBA holds while the game runs, and refuses to install if the original bytes at any site do not match. See [how runtime patching works](docs/architecture.md#how-runtime-patching-works).
</details>

<details>
<summary><strong>Can we play over the internet?</strong></summary>

On PC, yes: a build of your own can [play through Steam](docs/steam.md) (experimental, not yet tried between two homes). Otherwise the two devices connect over a local network, a phone's own hotspot or the same Wi-Fi.
</details>

<details>
<summary><strong>What does it run on?</strong></summary>

[mGBA](https://mgba.io), built into the portal (MPL-2.0). Every third-party licence is listed in `portal/NOTICE.txt`.
</details>

<details>
<summary><strong>What do the app and the relay know about me?</strong></summary>

See [PRIVACY](PRIVACY.md).
</details>

<details>
<summary><strong>Was this made with AI?</strong></summary>

Yes, with assistance. See [Who made it](#who-made-it).
</details>

## More to read

What is proven today, with figures: [testing](docs/testing.md). Why things are the way they are: [decisions](docs/design-principles.md). How it got here: the [changelog](CHANGELOG.md), the [development log](docs/devlog.md) and the [design decisions](docs/design-decisions/README.md).

## How it is built

Four languages cooperate: a Lua mod that runs inside mGBA, Thumb code written in C that the mod loads into the game, a Godot 4 app that embeds mGBA, and a Node room relay.
The diagram, the data flow of a session and the folder map are in [docs/architecture.md](docs/architecture.md). The network protocol is in [docs/protocol.md](docs/protocol.md).

## Who made it

Tetherwalk is designed and directed by its author, Mackyw: the product design, the co-op rules, the architecture and the test strategy. Its code is
written with AI assistance under the author's review. The Steam play added in Hoennwalk was also written with AI
([Claude](https://claude.com/claude-code)), directed by kirkoflac.

## Contributing and community

- **Found a bug?** [Open an issue](https://github.com/kirkoflac/hoennwalk/issues/new/choose).
- **Is it also in the original Tetherwalk,** without Steam? Then its author would like to know: [Tetherwalk's issues](https://github.com/tetherwalk/tetherwalk/issues/new/choose).
- **Code?** Read [CONTRIBUTING](CONTRIBUTING.md).

## Credits

- [Tetherwalk](https://github.com/tetherwalk/tetherwalk) by Mackyw and contributors, which this is a modified version of.
- [GodotSteam](https://godotsteam.com), which connects Godot to Steam (MIT; downloaded when you build, not included).
- [mGBA](https://mgba.io) by endrift and contributors, the emulator at the core of the portal.
- [Godot](https://godotengine.org), the engine of the app.
- [pret](https://github.com/pret) decompilations, used as a reference for addresses and structures; no code is copied.
- Radical Red is made by Soupercell and the Radical Red team. They are not affiliated with Hoennwalk; they only gave permission for Tetherwalk to support the hack. Hoennwalk does not include, host or link to Radical Red or its patch.

Third-party components and their licences: `portal/NOTICE.txt`.

## Licence

Copyright (C) 2026 Mackyw and the Tetherwalk contributors; changes in Hoennwalk copyright (C) 2026 kirkoflac. Free software under the **GNU General Public License, version 3 or (at your option) any later version** (`GPL-3.0-or-later`): see [LICENSE](LICENSE).
Bundled third-party components (mGBA, Lua, libopus, Monocypher, godot-cpp, Godot, the ZXing 3.5.3 and zxing-android-embedded 4.3.0 QR reader bundled in the APK, two fonts) keep their own licences; the licence texts ship in the app's `licenses/` folder.

## Disclaimer

Hoennwalk is a fan project, not affiliated with or endorsed by Nintendo, Game Freak, Creatures or The Pokémon Company. Game names are used only to say what the mod works with. See [DISCLAIMER](DISCLAIMER.md).

Release notes and known bugs of the Tetherwalk release this is based on: [RELEASE-alpha.md](RELEASE-alpha.md).
