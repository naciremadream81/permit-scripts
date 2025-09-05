#!/usr/bin/env node
/**
 * CSV -> grouped JSON -> POST /api/admin/checklists/import (with cookie auth)
 *
 * Usage:
 *   node csv2checklists_import.mjs \
 *     --csv ./charlotte_checklists.csv \
 *     --base http://localhost:80 \
 *     --email admin@local \
 *     --password 'admin123!' \
 *     [--dry]
 *
 * Requirements: Node 20+ (built-in fetch), csv-parse
 *   npm i csv-parse@^5 --save-dev  # or globally for tools
 */

import { createReadStream } from 'node:fs';
import { promises as fs } from 'node:fs';
import { parse } from 'csv-parse';
import path from 'node:path';

// --- tiny arg parser ---
const args = process.argv.slice(2);
function pick(flag, def = undefined) {
  const i = args.indexOf(flag);
  return i >= 0 ? args[i + 1] : def;
}
const CSV_PATH = pick('--csv');
const BASE = pick('--base', 'http://localhost');
const EMAIL = pick('--email', 'admin@local');
const PASSWORD = pick('--password', 'admin123!');
const DRY_RUN = args.includes('--dry');

if (!CSV_PATH) {
  console.error('Usage: node csv2checklists_import.mjs --csv <file.csv> --base <http://host> --email <user> --password <pass> [--dry]');
  process.exit(1);
}

const toBool = v => {
  const s = String(v ?? '').trim().toLowerCase();
  return s === 'true' || s === '1' || s === 'yes' || s === 'y';
};
const toInt = v => {
  const n = parseInt(String(v ?? '').trim(), 10);
  return Number.isFinite(n) ? n : 0;
};

// 1) Parse CSV into groups { county, permitType, templateTitle } -> payload
async function parseCsv(inputPath) {
  const groups = new Map();
  await new Promise((resolve, reject) => {
    createReadStream(inputPath)
      .pipe(parse({ columns: true, skip_empty_lines: true, trim: true }))
      .on('data', row => {
        const county = row.county?.trim();
        const permitType = row.permitType?.trim();
        const templateTitle = row.templateTitle?.trim();
        const itemLabel = row.itemLabel?.trim();
        const required = toBool(row.required);
        const order = toInt(row.order);
        if (!county || !permitType || !templateTitle || !itemLabel) {
          console.warn('Skipping row (missing fields):', row);
          return;
        }
        const key = `${county}||${permitType}||${templateTitle}`;
        if (!groups.has(key)) {
          groups.set(key, {
            version: 1,
            county,
            permitType,
            templates: [{ title: templateTitle, order: 0, items: [] }]
          });
        }
        groups.get(key).templates[0].items.push({ label: itemLabel, required, order });
      })
      .on('end', resolve)
      .on('error', reject);
  });

  // Sort items by order for consistency
  for (const g of groups.values()) {
    g.templates[0].items.sort((a, b) => a.order - b.order);
  }
  return groups;
}

// 2) Login to API to obtain cookie
async function loginAndGetCookie(base, email, password) {
  const url = new URL('/api/auth/login', base).toString();
  const res = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    // NOTE: server sets Set-Cookie in response headers
    body: JSON.stringify({ email, password })
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Login failed (${res.status}): ${text}`);
  }

  // Node fetch exposes only the last Set-Cookie by headers.get; but we only need the 'token=' cookie.
  // If multiple cookies arrive, we attempt to extract token=...; otherwise we use the entire header.
  const setCookieHeader = res.headers.get('set-cookie') || '';
  const tokenMatch = setCookieHeader.match(/(^|;\s*)token=[^;]+/i);
  const cookie = tokenMatch ? tokenMatch[0].trim() : setCookieHeader.trim();

  if (!cookie) throw new Error('Login OK but no Set-Cookie header returned (check server)');
  return cookie;
}

// 3) POST one payload
async function postChecklist(base, cookie, payload) {
  const url = new URL('/api/admin/checklists/import', base).toString();
  const res = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'Cookie': cookie },
    body: JSON.stringify(payload)
  });
  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Import failed (${res.status}) for [${payload.county} / ${payload.permitType} / ${payload.templates[0].title}]: ${text}`);
  }
  return res.json();
}

// 4) Main
(async () => {
  console.log(`Reading CSV: ${CSV_PATH}`);
  const groups = await parseCsv(CSV_PATH);
  if (groups.size === 0) {
    console.error('No valid rows found. Nothing to import.');
    process.exit(1);
  }

  // For dry-run: write JSON previews
  if (DRY_RUN) {
    const outDir = path.join(process.cwd(), './out-preview');
    await fs.mkdir(outDir, { recursive: true });
    for (const [key, payload] of groups.entries()) {
      const safe = s => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/(^-|-$)/g, '');
      const file = `${safe(payload.county)}--${safe(payload.permitType)}--${safe(payload.templates[0].title)}.json`;
      await fs.writeFile(path.join(outDir, file), JSON.stringify(payload, null, 2), 'utf8');
    }
    console.log(`DRY RUN: wrote ${groups.size} JSON files to ${outDir}`);
    return;
  }

  console.log(`Logging in to ${BASE} as ${EMAIL}...`);
  const cookie = await loginAndGetCookie(BASE, EMAIL, PASSWORD);
  console.log('Login OK, cookie acquired.');

  let ok = 0, fail = 0;
  for (const [, payload] of groups) {
    const label = `[${payload.county} / ${payload.permitType} / ${payload.templates[0].title}]`;
    try {
      await postChecklist(BASE, cookie, payload);
      console.log(`✔ Imported ${label}`);
      ok++;
    } catch (e) {
      console.error(`✖ Failed ${label}: ${(e && e.message) || e}`);
      fail++;
    }
  }
  console.log(`Done. Success: ${ok}, Failed: ${fail}.`);
  if (fail > 0) process.exit(1);
})().catch(err => {
  console.error(err);
  process.exit(1);
});