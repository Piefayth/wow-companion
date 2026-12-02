// Trial: the overlay as a TV. Announced on the Wi-Fi address given (DIAL) as
// "WoW TV"; a phone's cast launches YouTube's own TV app in the overlay
// (`video tv`) with the phone's pairing code, as a TV's DIAL server does, and
// the app plays as the phone's account (Premium too). Ends with the game. Run: node tools/tv_trial.mjs <companion exe> <address>
import { execFile, execFileSync } from 'node:child_process';
import { appendFileSync } from 'node:fs';
import http from 'node:http';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const dir = join(process.env.LOCALAPPDATA, 'wow-companion', 'cast');
const [, , exe, address] = process.argv;
const PORT = 47615, PREFIX = '/wctv';
const log = (...words) => appendFileSync(join(dir, 'tv.log'), `${new Date().toISOString()} ${words.join(' ')}\n`);
const load = (name) => import(pathToFileURL(join(dir, 'node_modules', name, 'index.js')).href);
const { default: express } = await load('express');
const { default: dial } = await load('@patrickkfkan/peer-dial');
const video = (...words) => new Promise((done) => execFile(exe, ['video', ...words], () => done()));

const youtube = { name: 'YouTube', state: 'stopped', allowStop: true, pid: null };
const app = express();
const server = new dial.Server({
  expressApp: app, port: PORT, prefix: PREFIX, friendlyName: 'WoW TV',
  manufacturer: 'WoW Companion', modelName: 'Overlay', bindToAddresses: [address],
  delegate: {
    getApp: (name) => (name === 'YouTube' ? youtube : null),
    launchApp: (name, data, callback) => {
      const query = `${data || ''}&additionalDataUrl=${encodeURIComponent(`http://${address}:${PORT}${PREFIX}/apps/YouTube/dial_data`)}`;
      log('launch', query);
      video('tv', query).then(() => {
        Object.assign(youtube, { state: 'running', pid: 'run' });
        callback('run');
      });
    },
    stopApp: (name, pid, callback) => {
      log('stop');
      Object.assign(youtube, { state: 'stopped', pid: null });
      video('quit').then(() => callback(true));
    },
  },
});
http.createServer(app).listen(PORT, address, () => { server.start(); log('announced on', address); });
setInterval(() => {
  const running = execFileSync('tasklist', ['/FI', 'IMAGENAME eq Wow.exe', '/NH']).toString().includes('Wow.exe');
  if (!running) { server.stop(); process.exit(0); }
}, 30000);
