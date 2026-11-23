#!/usr/bin/env node
// eOTP account API quickstart for Node.js 18+ (built-in fetch, no dependencies).
//
//   EOTP_ACCOUNT_TOKEN=eo_acct_... EOTP_DOMAIN=example.com node examples/node/quickstart.mjs
//   node examples/node/quickstart.mjs --project PRJ-XXXXXX --submit
//   node examples/node/quickstart.mjs --project PRJ-XXXXXX --credentials
//
// Steps: read the account, create a project (or use --project), read the project,
// submit it for review (only with --submit), get the API key + a new API secret (only with --credentials,
// approved projects; if the project already has a secret, the previous secret stops working).
// --credentials writes EOTP_API_KEY / EOTP_API_SECRET to .env (mode 600) or --keys-file PATH.

import { existsSync, writeFileSync } from 'node:fs';

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const option = (name) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : undefined;
};

if (flag('-h') || flag('--help')) {
  console.log('Usage: node quickstart.mjs [--project REF] [--submit] [--no-wait] [--credentials] [--keys-file PATH]');
  process.exit(0);
}

const token = process.env.EOTP_ACCOUNT_TOKEN;
const domain = process.env.EOTP_DOMAIN;
const base = (process.env.EOTP_BASE || 'https://eotp.com.vn').replace(/\/+$/, '');
let ref = option('--project');

if (!token) {
  console.error('Set EOTP_ACCOUNT_TOKEN to your account token (Profile > Account token > Turn on account token).');
  process.exit(2);
}
if (!ref && !domain) {
  console.error('Set EOTP_DOMAIN (e.g. example.com) to create a project, or pass --project REF.');
  process.exit(2);
}

class ApiError extends Error {
  constructor(step, status, body) {
    super(`${step} failed (HTTP ${status}): ${body.error || 'unknown'} - ${body.message || ''}`);
    this.body = body;
  }
}

async function api(method, path, body) {
  const res = await fetch(`${base}/api/v1${path}`, {
    method,
    headers: {
      Authorization: `Bearer ${token}`,
      Accept: 'application/json',
      ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}),
    },
    body: body !== undefined ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(90_000),
  });
  let data;
  try {
    data = await res.json();
  } catch {
    data = { ok: false, error: 'invalid_response', message: 'Response is not JSON.' };
  }
  if (!data.ok) throw new ApiError(`${method} ${path}`, res.status, data);
  return data;
}

async function main() {
  console.log('== Account');
  const { account, wallets } = await api('GET', '/account');
  console.log(`  ${account.email}  currency: ${account.currency}  tier: ${account.tier_name ?? 'none'}`);
  for (const w of wallets) console.log(`  wallet ${w.currency}: ${w.balance_minor} (minor units)${w.active ? ', active' : ''}`);

  if (!ref) {
    console.log(`== Create a web project for ${domain}`);
    const { project } = await api('POST', '/account/projects', {
      type: 'web',
      name: process.env.EOTP_PROJECT_NAME || `Quickstart ${domain}`,
      description: process.env.EOTP_PROJECT_DESCRIPTION
        || `Website ${domain}. We send a one-time code to confirm the phone number when a user signs up and when they sign in from a new device.`,
      domain,
      privacy_url: process.env.EOTP_PRIVACY_URL || `https://${domain}/privacy`,
      terms_url: process.env.EOTP_TERMS_URL || `https://${domain}/terms`,
    });
    ref = project.code;
    console.log(`  created ${ref} (status: ${project.status})`);
  }

  console.log(`== Project ${ref}`);
  let detail = await api('GET', `/account/projects/${encodeURIComponent(ref)}`);
  console.log(`  ${detail.project.name}  status: ${detail.project.status}`);
  for (const r of detail.requirements) console.log(`  [${r.ok ? 'x' : ' '}] ${r.label}`);
  const v = detail.verification;
  if (!v.verified && v.dns) {
    console.log(`  Domain ownership: TXT ${v.dns.name} = ${v.dns.value}`);
    console.log(`  or file ${v.file.urls[0]} containing ${v.file.body.trim()}`);
  }

  if (flag('--submit')) {
    if (detail.project.status !== 'draft') {
      console.log(`== Submit skipped: the project is not a draft (status: ${detail.project.status})`);
    } else {
      const wait = !flag('--no-wait');
      console.log(`== Submit for review (wait: ${wait})`);
      const { review } = await api('POST', `/account/projects/${encodeURIComponent(ref)}/submit`, { wait });
      console.log(`  review ran: ${review.ran}  status: ${review.status}`);
      for (const reason of review.reasons) console.log(`  reason: ${reason}`);
      detail = await api('GET', `/account/projects/${encodeURIComponent(ref)}`);
    }
  } else {
    console.log(`== Review skipped (dry run). Add --submit to send ${ref} for review.`);
  }

  if (flag('--credentials')) {
    if (detail.project.status !== 'approved') {
      console.log(`== Credentials skipped: the project must be approved (status: ${detail.project.status})`);
    } else {
      const envFile = option('--keys-file') || '.env';
      if (existsSync(envFile)) throw new Error(`${envFile} already exists. Remove it or pass --keys-file PATH.`);
      console.log('== API key + API secret');
      const c = await api('POST', `/account/projects/${encodeURIComponent(ref)}/api_credentials`);
      // The secret is shown only once: save it right away (mode 600, never overwrite an existing file).
      writeFileSync(envFile, `EOTP_API_KEY=${c.api_key}\nEOTP_API_SECRET=${c.api_secret}\n`, { mode: 0o600, flag: 'wx' });
      console.log(`  api_key: ${c.api_key}`);
      console.log(`  api_secret: ${c.api_secret.slice(0, 11)}... (saved with the key to ${envFile})`);
      if (c.rotated) console.log('  Note: a new secret was issued; the previous secret no longer works.');
    }
  }
}

main().catch((err) => {
  console.error(err.message);
  if (err.body?.fields) console.error(`  fields: ${err.body.fields.join(', ')}`);
  for (const item of err.body?.items ?? []) if (!item.ok) console.error(`  missing: ${item.label} (${item.key})`);
  if (err.body?.retry_in) console.error(`  retry in ${err.body.retry_in} s`);
  process.exit(1);
});
