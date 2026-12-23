// node --experimental-sqlite Website/chat/test.mjs: the worker against a real SQLite, with
// Turnstile and GitHub stood in for. Nothing leaves this Mac.
import { DatabaseSync } from 'node:sqlite';
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import worker, { plain, issue, home } from './worker.js';
import { PER_PERSON, PER_DAY } from './limits.js';

const SITE = 'https://site.test';
function setup() {
  const db = new DatabaseSync(':memory:');
  db.exec(readFileSync(new URL('schema.sql', import.meta.url), 'utf8'));
  const stmt = (sql, args = []) => ({
    bind: (...a) => stmt(sql, a),
    first: async () => db.prepare(sql).get(...args) ?? null,
    all: async () => ({ results: db.prepare(sql).all(...args) }),
    run: async () => ({ meta: { changes: Number(db.prepare(sql).run(...args).changes) } }),
  });
  const s = { db, issues: [], comments: [], githubUp: true, human: true };
  s.env = { SITE, HOSTNAMES: 'site.test', REPO: 'k/m', TURNSTILE_SECRET: 's', GITHUB_TOKEN: 't', DB: { prepare: stmt, batch: async l => { for (const x of l) await x.run(); } } };
  globalThis.fetch = async (url, o) => {
    if (url.includes('siteverify')) return Response.json({ success: s.human, hostname: s.host ?? 'site.test' });
    if (!s.githubUp) return new Response('', { status: 503 });
    const b = JSON.parse(o.body);
    if (url.endsWith('/issues')) { s.issues.push(b); return Response.json({ number: s.issues.length }); }
    s.comments.push([url, b.body]); return Response.json({});
  };
  const waits = [], ctx = { waitUntil: p => waits.push(p) };
  s.post = async (path, body, { ip = '1.1.1.1', origin = SITE, method = 'POST' } = {}) => {
    const r = await worker.fetch(new Request('https://chat.test' + path, { method, headers: { Origin: origin, 'CF-Connecting-IP': ip }, body: method === 'POST' ? (typeof body === 'string' ? body : JSON.stringify(body)) : undefined }), s.env, ctx);
    await Promise.all(waits.splice(0)); return r;
  };
  s.cron = async () => { await worker.scheduled({}, s.env, ctx); await Promise.all(waits.splice(0)); };
  return s;
}
const hi = { text: 'Hello there', token: 'x' };
const tests = {
  async 'a message becomes one issue, and its email a comment'() {
    const s = setup(), r = await s.post('/message', hi);
    assert.equal(r.status, 200); assert.equal(s.issues[0].title, 'Hello there');
    const { id } = await r.json();
    await s.post('/email', { id, email: 'sam@example.com' });
    assert.equal((await s.post('/email', { id, email: 'sam@example.com' })).status, 200);
    assert.equal((await s.post('/email', { id, email: 'other@example.com' })).status, 410);
    assert.equal(s.comments[0][1], '**Email:** `sam@example.com`');
    assert.equal(s.comments.length, 1); assert.match(s.comments[0][0], /issues\/1\/comments$/);
    await s.cron(); assert.equal(s.issues.length, 1); assert.equal(s.comments.length, 1);
  },
  async 'GitHub down: nothing is lost, and it is filed once later'() {
    const s = setup(); s.githubUp = false;
    const r = await s.post('/message', hi); assert.equal(r.status, 200);
    await s.post('/email', { id: (await r.json()).id, email: 'sam@example.com' });
    s.githubUp = true; await s.cron(); await s.cron();
    assert.equal(s.issues.length, 1); assert.match(s.issues[0].body, /Email/); assert.equal(s.comments.length, 0);
  },
  async 'a bot is refused, and one in the trap is fooled'() {
    const s = setup(); s.human = false;
    assert.equal((await s.post('/message', hi)).status, 403);
    s.human = true; s.host = 'evil.test'; assert.equal((await s.post('/message', hi)).status, 403); s.host = undefined;
    assert.equal((await s.post('/message', { ...hi, token: undefined })).status, 403);
    assert.equal((await s.post('/message', { ...hi, website: 'x' })).status, 200);
    assert.equal(s.issues.length, 0);
  },
  async 'the limits hold, per person and for everyone'() {
    const s = setup();
    for (let i = 0; i < PER_PERSON; i++) assert.equal((await s.post('/message', hi)).status, 200);
    assert.equal((await s.post('/message', hi)).status, 429);
    assert.equal((await s.post('/message', hi, { ip: '2.2.2.2' })).status, 200);
    for (let i = PER_PERSON + 1; i < PER_DAY; i++) await s.post('/message', hi, { ip: 'n' + i });
    assert.equal((await s.post('/message', hi, { ip: '3.3.3.3' })).status, 429);
    assert.ok(!JSON.stringify(s.db.prepare('SELECT * FROM sent').all()).includes('1.1.1.1'));
  },
  async 'only the website, only well-formed'() {
    const s = setup();
    assert.equal((await s.post('/message', hi, { origin: 'https://evil.test' })).status, 404);
    assert.equal((await s.post('/other', hi)).status, 404);
    assert.equal((await s.post('/message', null, { method: 'OPTIONS' })).status, 204);
    for (const bad of ['{', 'null', '3', 'x'.repeat(13000), { text: ' ' }, { text: 5 }, {}]) assert.equal((await s.post('/message', bad)).status, 400);
    assert.equal((await s.post('/email', { id: 'x', email: 'no' })).status, 400);
    assert.equal(s.issues.length, 0);
  },
  async 'words stay words: no mention, link, picture or issue number'() {
    const p = plain('@kevin #12 https://a.com ![x](y) <img> `c`');
    assert.ok(!/@k|#1|https:\/\/|(^|[^\\])!\[|<img/.test(p));
    assert.deepEqual(issue({ text: 'see spam.shop', lang: 'en' }).labels, ['has a link']);
    assert.deepEqual(issue({ text: 'It works. Thanks', lang: 'en' }).labels, []);
  },
  async 'an email too late is refused, not lost quietly'() {
    const s = setup(), { id } = await (await s.post('/message', hi)).json();
    s.db.exec('UPDATE messages SET at = at - 86000000');
    assert.equal((await s.post('/email', { id, email: 'sam@example.com' })).status, 410);
  },
  async 'an old page that still sends a name is taken, without it'() {
    const s = setup(); assert.equal((await s.post('/message', { ...hi, name: 'Sam' })).status, 200);
    assert.ok(!JSON.stringify(s.issues).includes('Sam')); assert.ok(!JSON.stringify(s.db.prepare('SELECT * FROM messages').all()).includes('Sam'));
  },
  async 'one home is one person on IPv6'() {
    assert.equal(home('2001:db8::1'), home('2001:0db8:0:0:aaaa:1:2:3'));
    assert.notEqual(home('2001:db8:0:1::1'), home('2001:db8::1')); assert.equal(home('1.2.3.4'), '1.2.3.4');
  },
  async 'cutting never breaks an emoji'() {
    const m = issue({ text: 'x'.repeat(58) + '😀 and more words', lang: 'en' }); assert.ok(m.title.isWellFormed());
    const s = setup(); await s.post('/message', { ...hi, text: 'x'.repeat(999) + '😀' }); assert.ok(s.issues[0].body.isWellFormed());
  },
  async 'copies go a day after they are filed, and only then'() {
    const s = setup(); await s.post('/message', hi); await s.cron();
    const left = () => s.db.prepare('SELECT COUNT(*) AS n FROM messages').get().n;
    assert.equal(left(), 1); s.db.exec('UPDATE messages SET at = at - 90000000'); await s.cron(); assert.equal(left(), 0);
  },
};
for (const [name, t] of Object.entries(tests)) { await t(); console.log('ok', name); }
