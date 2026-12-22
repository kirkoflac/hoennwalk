// SPDX-License-Identifier: GPL-3.0-or-later

// How many rooms one relay carries. Starts a relay in its own process on a free loopback port, fills it with rooms of two
// players who send position lines, and prints for each size the delay from one player to the other and the relay's CPU and memory.
//   node server/load.mjs [rooms ...]      default: 50 200 500
//   RATE=<lines a player sends a second>  default 10, the rate of a player who never stops walking (a real pair sends less)
// Local only: it never connects to another host. The clients share this process, so past a few thousand lines a second the
// delay counts this script's own queue too: read it as an upper bound.
import net from 'node:net';
import { fork } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const SECONDS = 8;
const RATE = Number(process.env.RATE ?? 10);

if (process.argv[2] === '--relay') {
  const { createServer } = await import('./server.mjs');
  const { server } = createServer({ maxRooms: 5000 });
  server.listen(0, '127.0.0.1', () => process.send({ port: server.address().port }));
  process.on('message', () => process.send({ rss: process.memoryUsage.rss(), cpu: process.cpuUsage() }));
} else {
  const sizes = process.argv.slice(2).map(Number).filter((n) => n > 0);
  for (const rooms of sizes.length ? sizes : [50, 200, 500]) await measure(rooms);
}

/** One player's connection: its lines go to `onLine`. */
function player(port, onLine) {
  const s = net.connect(port, '127.0.0.1');
  s.setNoDelay(true);
  let rest = '';
  s.on('data', (d) => {
    const parts = (rest + d).split('\n');
    rest = parts.pop();
    for (const p of parts) onLine(JSON.parse(p));
  });
  s.on('error', (e) => { console.error(`connection: ${e.message}`); process.exitCode = 1; });
  return s;
}

async function measure(rooms) {
  const relay = fork(fileURLToPath(import.meta.url), ['--relay']);
  const answer = () => new Promise((ok) => { relay.once('message', ok); });
  const { port } = await answer();
  const delays = [];
  let sent = 0;
  let refused = 0;
  const socks = [];
  const take = (m) => {
    if (m.t === 'pos') delays.push(performance.now() - m.at);
    else if (m.t === 'error') refused++;
  };
  for (let i = 0; i < rooms; i++) {
    await new Promise((ok) => {
      const host = player(port, (m) => {
        if (m.t === 'joined') {
          const guest = player(port, (g) => { if (g.t === 'joined') ok(); else take(g); });
          guest.write(`${JSON.stringify({ t: 'join', room: m.room })}\n`);
          socks.push(guest);
        } else take(m);
      });
      host.write('{"t":"create"}\n');
      socks.push(host);
    });
  }
  const ask = () => { const a = answer(); relay.send('usage'); return a; };
  const before = await ask();
  const t0 = performance.now();
  // each player on its own beat, so the lines do not all leave together
  const timers = socks.map((s, i) => setTimeout(function beat() {
    s.write(`${JSON.stringify({ t: 'pos', g: 0, m: 9, x: i % 40, y: 11, f: 1, e: 3, sp: 1, at: performance.now() })}\n`);
    sent++;
    timers[i] = setTimeout(beat, 1000 / RATE);
  }, Math.random() * (1000 / RATE)));
  await new Promise((ok) => { setTimeout(ok, SECONDS * 1000); });
  const secs = (performance.now() - t0) / 1000;
  const after = await ask();
  timers.forEach(clearTimeout);
  await new Promise((ok) => { setTimeout(ok, 300); });
  socks.forEach((s) => s.destroy());
  relay.kill();
  delays.sort((a, b) => a - b);
  const at = (p) => (delays[Math.floor(delays.length * p)] ?? NaN).toFixed(1);
  const cpu = (after.cpu.user + after.cpu.system - before.cpu.user - before.cpu.system) / 1e4 / secs;
  console.log(`${String(rooms).padStart(5)} rooms  ${Math.round(sent / secs)} lines/s  delay ms p50 ${at(0.5)} p99 ${at(0.99)} max ${at(1 - 1e-12)}  ` +
    `relay cpu ${cpu.toFixed(0)} % of a core  ${Math.round(after.rss / 1048576)} MB  lost ${sent - delays.length}  refused ${refused}`);
  if (delays.length < sent || refused) process.exitCode = 1;
}
