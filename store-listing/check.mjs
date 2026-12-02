import fs from 'fs';
const j = JSON.parse(fs.readFileSync(new URL('./listing.json', import.meta.url), 'utf8'));
const lim = { name: 30, subtitle: 30, promotionalText: 170, description: 4000, keywords: 100 };
const want = ['en-GB','en-US','de-DE','fr-FR','es-ES','es-MX','it','pt-PT','pt-BR','nl-NL','pl','tr','ru','ja','ko','zh-Hans','zh-Hant'];
let bad = 0;
for (const loc of want) {
  const v = j[loc];
  if (!v) { console.log('MISSING', loc); bad++; continue; }
  const parts = [];
  for (const [f, max] of Object.entries(lim)) {
    const s = v[f];
    if (!s) { console.log(loc, f, 'EMPTY'); bad++; continue; }
    const n = [...s].length;
    if (n > max) { console.log(loc, f, n, '>', max); bad++; }
    parts.push(`${f}=${n}`);
  }
  if (/, /.test(v.keywords || '')) { console.log(loc, 'keywords have space after comma'); bad++; }
  if (!/^Stowaway/.test(v.name)) { console.log(loc, 'name lacks Stowaway'); bad++; }
  console.log(loc.padEnd(8), parts.join(' '));
}
console.log(bad ? `FAIL: ${bad} problem(s)` : 'OK: all locales within limits');
process.exit(bad ? 1 : 0);
