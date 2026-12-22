// The website's chat (#964). POST /message keeps a message and files it as an issue in a private
// repo; POST /email adds the visitor's address to it. Nothing a visitor writes is ever shown on
// the website. A message GitHub didn't take is tried again every hour.

import { PER_PERSON, PER_DAY } from './limits.js';

const HOUR = 3600e3, DAY = 24 * HOUR;

const clean = (v, max) => typeof v === 'string' ? v.replace(/\p{Cc}/gu, c => c === '\n' ? c : ' ').trim().slice(0, max).toWellFormed() : '';

/// A visitor's words, as GitHub shows them: no formatting, no links, no one mentioned.
export const plain = s => s
  .replace(/[&<>]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' })[c])
  .replace(/[\\`*_{}[\]()#+\-.!|~:/=]/g, '\\$&')
  .replace(/([@#])/g, '$1\u200b');

/// An address as it was written, so it can be copied: `ADDRESS` lets no backtick in.
const ADDRESS = /^[^\s@<>`]+@[^\s@<>`]+\.[^\s@<>`]+$/;
const code = s => '`' + s + '`';

/// One home's connection: an IPv6 address counts by its first half, which is what a home gets.
export const home = ip => {
  if (!ip.includes(':')) return ip;
  const [a, b] = ip.split('::'), left = a ? a.split(':') : [], right = b ? b.split(':') : [];
  const all = b === undefined ? left : [...left, ...Array(Math.max(0, 8 - left.length - right.length)).fill('0'), ...right];
  return all.slice(0, 4).map(g => parseInt(g, 16)).join(':');
};

export const hasLink = s => /(https?:|www\.|\b[a-z0-9-]+\.(com|net|org|io|ru|cn|xyz|top|shop|site|online|info|biz|me|co)\b)/i.test(s);

export function issue(m) {
  const link = hasLink(m.name + ' ' + m.text);
  const line = m.text.replace(/\s+/g, ' ');
  return {
    title: `${m.name}: ${line.length > 60 ? line.slice(0, 59).toWellFormed() + '…' : line}`,
    body: m.text.split('\n').map(l => '> ' + plain(l)).join('\n')
      + `\n\n**From:** ${plain(m.name)}\n**Page:** ${m.lang === 'zh' ? 'Chinese' : 'English'}`
      + (m.email ? `\n**Email:** ${code(m.email)}` : '')
      + (link ? '\n\nIt has a link, switched off here: don’t open it unless you trust it.' : ''),
    labels: link ? ['has a link'] : [],
  };
}

async function github(env, path, body) {
  const r = await fetch(`https://api.github.com/repos/${env.REPO}/${path}`, {
    method: 'POST', signal: AbortSignal.timeout(10e3), body: JSON.stringify(body),
    headers: { authorization: `Bearer ${env.GITHUB_TOKEN}`, accept: 'application/vnd.github+json', 'user-agent': 'networkmonitor-chat' },
  });
  if (!r.ok) throw new Error(`GitHub ${r.status}`);
  return r.json();
}

/// Files a message, or adds its email as a comment. A rare repeat is possible, never a loss.
async function file(env, id) {
  const m = await env.DB.prepare('SELECT * FROM messages WHERE id = ?').bind(id).first();
  if (!m) return;
  if (!m.issue) {
    // Claimed first, so two runs at once can't file it twice.
    const mine = await env.DB.prepare('UPDATE messages SET issue = -1 WHERE id = ? AND issue IS NULL').bind(id).run();
    if (!mine.meta.changes) return;
    try {
      const { number } = await github(env, 'issues', issue(m));
      await env.DB.prepare('UPDATE messages SET issue = ?, emailed = ? WHERE id = ?').bind(number, m.email ? 1 : 0, id).run();
    } catch (e) {
      await env.DB.prepare('UPDATE messages SET issue = NULL WHERE id = ?').bind(id).run();
      throw e;
    }
  } else if (m.issue > 0 && m.email && !m.emailed) {
    await github(env, `issues/${m.issue}/comments`, { body: `**Email:** ${code(m.email)}` });
    await env.DB.prepare('UPDATE messages SET emailed = 1 WHERE id = ?').bind(id).run();
  }
}
const tryFile = (env, id) => file(env, id).catch(e => console.error('kept for later:', e.message));

async function human(env, token, ip) {
  if (typeof token !== 'string' || !token || token.length > 2048) return false;
  try {
    const r = await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify', {
      method: 'POST', signal: AbortSignal.timeout(10e3),
      body: new URLSearchParams({ secret: env.TURNSTILE_SECRET, response: token, remoteip: ip }),
    });
    const v = await r.json();
    return v.success === true && env.HOSTNAMES.split(',').includes(v.hostname);
  } catch { return false; }
}

async function who(env, ip, now) {
  const day = Math.floor(now / DAY);
  const h = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`${day} ${env.TURNSTILE_SECRET} ${home(ip)}`));
  return [...new Uint8Array(h)].slice(0, 16).map(b => b.toString(16).padStart(2, '0')).join('');
}

async function message(b, request, env, ctx) {
  const name = clean(b.name, 80).replace(/\s+/g, ' '), text = clean(b.text, 1000);
  if (!name || !text) return [400, { error: 'empty' }];
  // The trap: a field people never see. A bot that fills it is told all went well.
  if (b.website) return [200, { id: crypto.randomUUID() }];
  const ip = request.headers.get('CF-Connecting-IP') ?? '', now = Date.now();
  if (!await human(env, b.token, ip)) return [403, { error: 'check' }];
  const me = await who(env, ip, now);
  const n = await env.DB.prepare('SELECT COUNT(*) AS everyone, SUM(who = ? AND at > ?) AS mine FROM sent WHERE at > ?').bind(me, now - HOUR, now - DAY).first();
  if (n.mine >= PER_PERSON || n.everyone >= PER_DAY) return [429, { error: 'many' }];
  const id = crypto.randomUUID();
  await env.DB.batch([
    env.DB.prepare('INSERT INTO sent (who, at) VALUES (?, ?)').bind(me, now),
    env.DB.prepare('INSERT INTO messages (id, at, name, text, lang) VALUES (?, ?, ?, ?, ?)').bind(id, now, name, text, b.lang === 'zh' ? 'zh' : 'en'),
  ]);
  ctx.waitUntil(tryFile(env, id));
  return [200, { id }];
}

async function email(b, env, ctx) {
  const address = clean(b.email, 254);
  if (!ADDRESS.test(address) || typeof b.id !== 'string') return [400, { error: 'email' }];
  // Only its sender knows the id; once, while the message is still here.
  const r = await env.DB.prepare('UPDATE messages SET email = ? WHERE id = ? AND email IS NULL AND at > ?').bind(address, b.id, Date.now() - DAY + HOUR).run();
  if (r.meta.changes) { ctx.waitUntil(tryFile(env, b.id)); return [200, {}]; }
  // Sent twice, when the first answer got lost: all is well.
  const had = await env.DB.prepare('SELECT 1 FROM messages WHERE id = ? AND email = ?').bind(b.id, address).first();
  return had ? [200, {}] : [410, { error: 'late' }];
}

export default {
  async fetch(request, env, ctx) {
    const origin = request.headers.get('Origin'), path = new URL(request.url).pathname;
    const headers = { 'Access-Control-Allow-Origin': env.SITE, 'Access-Control-Allow-Headers': 'content-type', 'Access-Control-Max-Age': '86400', Vary: 'Origin', 'Cache-Control': 'no-store' };
    if (origin !== env.SITE || !['/message', '/email'].includes(path)) return new Response('Not found', { status: 404 });
    if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers });
    if (request.method !== 'POST') return new Response('Not found', { status: 404 });
    let b;
    try {
      const raw = await request.text();
      if (raw.length > 12e3) throw 0;
      b = JSON.parse(raw);
      if (!b || typeof b !== 'object') throw 0;
    } catch { return Response.json({ error: 'empty' }, { status: 400, headers }); }
    try {
      const [status, out] = path === '/message' ? await message(b, request, env, ctx) : await email(b, env, ctx);
      return Response.json(out, { status, headers });
    } catch (e) {
      console.error(e.message);
      return Response.json({ error: 'down' }, { status: 500, headers });
    }
  },

  async scheduled(_, env, ctx) {
    const now = Date.now();
    ctx.waitUntil((async () => {
      await env.DB.prepare('DELETE FROM sent WHERE at < ?').bind(now - DAY).run();
      // A claim left by a run that was cut off.
      await env.DB.prepare('UPDATE messages SET issue = NULL WHERE issue = -1 AND at < ?').bind(now - HOUR).run();
      const { results } = await env.DB.prepare('SELECT id FROM messages WHERE issue IS NULL OR (email IS NOT NULL AND emailed = 0 AND issue > 0) ORDER BY at LIMIT 20').all();
      for (const m of results) await tryFile(env, m.id);
      // Filed on GitHub: this copy isn't needed any more.
      await env.DB.prepare('DELETE FROM messages WHERE issue > 0 AND (email IS NULL OR emailed = 1) AND at < ?').bind(now - DAY).run();
    })());
  },
};
