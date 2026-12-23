// SPDX-License-Identifier: GPL-3.0-or-later

// Online play through Steam, headless, with no Steam: portal/project/tests/check_steam.gd runs the link, the tunnel, the relay and the
// screens on a stand-in Steam network and prints "STEAM name=ok|FAIL" lines. Skips without Godot. The real Steam client is
// checked by hand with sh portal/steam.sh --live.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('steam');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('Steam: found by code, invitation or save file; strangers refused; bytes complete; screens', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_steam.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: { ...scratch.env, COOP_PORTAL_LANG: 'en' } });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('STEAM '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.ok(lines.length > 40, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('STEAM done (0 failed)')), lines.slice(-3).join('\n'));
});
