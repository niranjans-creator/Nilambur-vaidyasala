const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const dispatch = require('./dispatch');
const vercel = require('../vercel.json');
const wrangler = JSON.parse(fs.readFileSync(path.join(__dirname, '../wrangler.jsonc'), 'utf8'));

const aliases = [
  ['/api/consultation-settings', '/api/consultation-admin?__dispatch=settings', 'settings'],
  ['/api/online-slots', '/api/online-doctors?__dispatch=slots', 'slots'],
  ['/api/verify-offline-booking-payment', '/api/verify-consultation?__dispatch=offlineBooking', 'offlineBooking']
];

assert.ok(vercel.routes.some(rule => rule.src === '^/\\.server(?:/.*)?$' && rule.status === 404), 'Internal server files must be blocked before static serving');
assert.deepEqual(
  wrangler.env.staging.triggers.crons,
  vercel.crons.map(cron => cron.schedule),
  'Cloudflare staging cron schedule must match the existing Vercel schedule'
);

for (const [source, destination, route] of aliases) {
  assert.ok(vercel.rewrites.some(rule => rule.source === source && rule.destination === destination), `Missing rewrite ${source}`);
  const req = { url: `${destination.split('?')[0]}?doctor_id=test&__dispatch=${route}`, query: { doctor_id: 'test', __dispatch: route } };
  const response = {};
  const primary = () => 'primary';
  const secondary = () => route;
  assert.equal(dispatch(req, response, { [route]: secondary }, primary), route, `${source} did not dispatch to its handler`);
}

let missingStatus;
dispatch(
  { url: '/api/online-doctors?__dispatch=constructor', query: { __dispatch: 'constructor' } },
  { status(code) { missingStatus = code; return { json() {} }; } },
  {},
  () => 'primary'
);
assert.equal(missingStatus, 404, 'Unknown or inherited dispatch routes must not fall through');

console.log(`API route compatibility passed (${aliases.length} aliases).`);
