// SPDX-License-Identifier: GPL-3.0-or-later

// Relay: every message it knows, with one place damaged (a value of another type, a missing or an extra field, a cut line), thousands of
// times over many connections, while two healthy players talk in a room of their own. Neither the relay nor their room may notice, and no
// damaged line may bring a script error out of the portal's relay.
//   node --test server/damaged-messages.test.mjs        COOP_RELAY=godot GODOT=<godot> node --test server/damaged-messages.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { startRelay } from './relay-under-test.mjs';

const ROUNDS = 160; // groups of three connections
const ODD = [null, -7, 0, 1e18, 3.5, true, false, '', 'zzz', '__proto__', 'constructor', 'x'.repeat(300), [], [1, 'a', null], {}, { a: 1 }, [[]]];
const SAMPLES = [
  { t: 'create' }, { t: 'create', n: 3 }, { t: 'create', n: 2, name: 'Ann', saved: 4, seat: 0, was: 0 },
  { t: 'ping' }, { t: 'leave' }, { t: 'pos', g: 0, m: 9, x: 3, y: 10, d: 2, e: 3, s: 1 },
  { t: 'ev', id: 'a1', b: 1, to: 1 }, { t: 'ev', id: 'a2', b: 2, echo: true, from: 1 }, { t: 'ack', n: 3 }, { t: 'saved', n: 2, f: true },
  { t: 'resume', q: 1 }, { t: 'resume', q: 1, from: 1 }, { t: 'trim', q: 1 }, { t: 'fr', w: 2, h: 2, z: 'p5d', d: 'AAAA' },
  { t: 'voice' }, { t: 'voice', off: true }, { t: 'vc', k: 'pk', seat: 1, pk: 'ab' }, { t: 'pub', off: true }];

let state = Number(process.env.COOP_SEED ?? 20261222);
const rnd = (n) => { state = (state * 1103515245 + 12345) % 2147483648; return Math.floor((state / 2147483648) * n); };
const pick = (a) => a[rnd(a.length)];

function damage(sample, code) {
  const m = { ...sample };
  const keys = Object.keys(m);
  const r = rnd(10);
  if (r < 5) m[pick(keys)] = pick(ODD);
  else if (r < 6) delete m[pick(keys)];
  else if (r < 9) m[pick(['room', 'n', 'q', 'id', 'b', 'to', 'from', 'seat', 'was', 'name', 'pub', 'key', 'f', 'off', 'echo', 'saved'])] = rnd(3) ? pick(ODD) : code;
  const s = JSON.stringify(m);
  return rnd(12) ? s : s.slice(0, rnd(s.length));
}

function connect(port) {
  return new Promise((res) => {
    const sock = net.connect(port, '127.0.0.1', () => res(c));
    const c = { sock, msgs: [], buf: '', send: (m) => { if (!sock.destroyed) sock.write((typeof m === 'string' ? m : JSON.stringify(m)) + '\n'); } };
    sock.setEncoding('utf8');
    sock.on('error', () => {});
    sock.on('data', (d) => {
      const lines = (c.buf + d).split('\n');
      c.buf = lines.pop();
      for (const l of lines) c.msgs.push(JSON.parse(l)); // whatever comes in, what goes out is whole JSON lines
    });
  });
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function until(what, fn, ms = 15000) {
  const end = Date.now() + ms;
  for (;;) {
    const v = fn();
    if (v) return v;
    if (Date.now() > end) assert.fail(`timed out: ${what}`);
    await sleep(5);
  }
}

test('damaged messages: the relay and a healthy room do not notice', { timeout: 170_000 }, async () => {
  const relay = await startRelay();
  const open = [];
  const join = async () => { const c = await connect(relay.port); open.push(c); return c; };
  try {
    const a = await join();
    a.send({ t: 'create' });
    const { room } = await until('the healthy room', () => a.msgs.find((m) => m.t === 'joined'));
    const b = await join();
    b.send({ t: 'join', room });
    await until('the healthy pair', () => b.msgs.find((m) => m.t === 'joined'));
    for (let i = 0; i < ROUNDS; i++) {
      const g = await Promise.all([connect(relay.port), connect(relay.port), connect(relay.port)]);
      g[0].send({ t: 'create', n: 2 + rnd(2) });
      const code = (await until('a room to damage', () => g[0].msgs.find((m) => m.t === 'joined'))).room;
      g[1].send({ t: 'join', room: code });
      g[2].send(rnd(2) ? { t: 'join', room: code } : { t: 'view', room: code, seat: 0, pub: true });
      for (let k = 0; k < 40; k++) pick(g).send(damage(rnd(6) ? pick(SAMPLES) : pick([{ t: 'join', room: code, name: 'B', seat: 1, was: 1 }, { t: 'view', room: code, seat: 0, pub: true }]), code));
      a.send({ t: 'pos', x: i });
      b.send({ t: 'pos', y: i });
      await until(`round ${i}: the healthy pair still talks`, () => a.msgs.some((m) => m.y === i) && b.msgs.some((m) => m.x === i));
      a.msgs.length = b.msgs.length = 0;
      for (const c of g) c.sock.destroy();
    }
    a.send({ t: 'ping' });
    await until('the last pong', () => a.msgs.find((m) => m.t === 'pong'));
    assert.deepEqual(relay.errors?.() ?? [], []);
  } finally {
    for (const c of open) c.sock.destroy();
    await relay.stop();
  }
});
