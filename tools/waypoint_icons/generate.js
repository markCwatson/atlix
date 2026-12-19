// Generates assets/icons/waypoints/*.svg, NOTICE and lib/models/waypoint_type_data.dart
// from mapping.json.
// Usage: node tools/waypoint_icons/generate.js <dir-with-extracted-iconify-packages> [github-tree.json]
//   <dir> contains x-<prefix>/package/icons.json for every icon set the mapping uses
//   (npm pack @iconify-json/<prefix>): game-icons, ph, tabler, mdi,
//   fluent-emoji-high-contrast, temaki.
//   github-tree.json (optional) is git/trees/master?recursive=1 of game-icons/icons, used to
//   credit authors (without it the authors already credited are kept).
//
// mapping.json: id -> [label, iconRef, keywords, category]. iconRef is "<set>:<name>" or a
// composite: "badge:<set>:<name>|<set>:<letter>" (glyph with a letter badge, bottom right) or
// "ring:<set>:<name>" (glyph inside a ring) or
// "combo:<set>:<name>|<set>:<name>" (glyph with a smaller second glyph, bottom right).
const fs = require('fs');
const path = require('path');
const src = process.argv[2];
const treeFile = process.argv[3];
const root = path.resolve(__dirname, '../..');
const out = path.join(root, 'assets/icons/waypoints');
const mapping = JSON.parse(fs.readFileSync(path.join(__dirname, 'mapping.json')));
const sets = {};
function load(set) {
  return (sets[set] ||= JSON.parse(fs.readFileSync(path.join(src, 'x-' + set, 'package/icons.json'))));
}
function icon(ref) {
  const i = ref.indexOf(':');
  const set = ref.slice(0, i);
  let name = ref.slice(i + 1);
  const d = load(set);
  let ic = d.icons[name];
  if (!ic && d.aliases && d.aliases[name]) { name = d.aliases[name].parent; ic = d.icons[name]; }
  if (!ic) throw new Error('missing ' + ref);
  return {
    set, name,
    w: ic.width || d.width || 16, h: ic.height || d.height || 16,
    l: ic.left || d.left || 0, t: ic.top || d.top || 0,
    body: ic.body.replace(/currentColor/g, '#000'),
  };
}
// Places ic into the square (x, y, size) of a 24x24 canvas.
function place(ic, x, y, size) {
  const s = size / Math.max(ic.w, ic.h);
  const dx = x + (size - ic.w * s) / 2 - ic.l * s;
  const dy = y + (size - ic.h * s) / 2 - ic.t * s;
  return '<g transform="translate(' + dx.toFixed(3) + ' ' + dy.toFixed(3) + ') scale(' + s.toFixed(5) + ')">' + ic.body + '</g>';
}
const authors = {};
const credit = new Set();
if (treeFile) {
  for (const e of JSON.parse(fs.readFileSync(treeFile)).tree) {
    const m = e.path.match(/^([^/]+)\/([^/]+)\.svg$/);
    if (m && m[1] !== 'icons') (authors[m[2]] ||= []).push(m[1]);
  }
} else {
  const prev = fs.readFileSync(path.join(root, 'lib/models/waypoint_type_data.dart'), 'utf8')
    .match(/kGameIconsAuthors = \[([^\]]*)\]/);
  if (prev) for (const a of prev[1].match(/'[^']+'/g) || []) credit.add(a.slice(1, -1));
}
const used = {};
function use(ic) {
  (used[ic.set] ||= new Set()).add(ic.name);
  if (ic.set === 'game-icons' && treeFile) {
    for (const a of authors[ic.name] || ['game-icons.net contributors']) credit.add(a);
  }
}
fs.mkdirSync(out, { recursive: true });
const head = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">';
for (const [id, [, ref]] of Object.entries(mapping)) {
  let svg;
  if (ref.startsWith('badge:')) {
    const [baseRef, letterRef] = ref.slice(6).split('|');
    const base = icon(baseRef), letter = icon(letterRef);
    use(base); use(letter);
    const bold = letter.body.replace(/stroke-width="[\d.]+"/g, 'stroke-width="3.4"');
    svg = head + place(base, 0, 0, 18.5) + place({ ...letter, body: bold }, 12.5, 12.5, 11.5) + '</svg>';
  } else if (ref.startsWith('combo:')) {
    // A glyph with a smaller second glyph in the bottom right corner (same
    // layout as the letter badge, but the second glyph is not bolded).
    const [baseRef, smallRef] = ref.slice(6).split('|');
    const base = icon(baseRef), small = icon(smallRef);
    use(base); use(small);
    svg = head + place(base, 0, 0, 18.5) + place(small, 12.5, 12.5, 11.5) + '</svg>';
  } else if (ref.startsWith('ring:')) {
    const base = icon(ref.slice(5));
    use(base);
    svg = head + '<circle cx="12" cy="12" r="10.6" fill="none" stroke="#000" stroke-width="2.2"/>' +
      place(base, 5.5, 5.5, 13) + '</svg>';
  } else {
    const ic = icon(ref);
    use(ic);
    const stroke = ic.set === 'tabler' ? ' fill="none"' : '';
    svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="' + ic.l + ' ' + ic.t + ' ' + ic.w + ' ' + ic.h + '"' + stroke + '>' + ic.body + '</svg>';
  }
  fs.writeFileSync(path.join(out, id + '.svg'), svg + '\n');
}
for (const f of fs.readdirSync(out)) {
  if (f.endsWith('.svg') && !mapping[f.slice(0, -4)]) fs.unlinkSync(path.join(out, f));
}
const list = (s) => [...(used[s] || [])].sort().join(', ');
const count = (s) => (used[s] ? used[s].size : 0);
const notice = [
  'Third-party notices',
  '====================',
  '',
  'Waypoint type icons (assets/icons/waypoints/*.svg) use path data from the',
  'following open icon sets. The set used for each icon is listed in',
  'tools/waypoint_icons/mapping.json. A few icons combine two glyphs (a glyph',
  'with a letter badge, or a glyph inside a ring). Colours were changed to',
  'black so the app can tint them at draw time.',
  '',
  '1. game-icons.net  -  Creative Commons Attribution 3.0 (CC BY 3.0)',
  '   https://game-icons.net  |  https://creativecommons.org/licenses/by/3.0/',
  '   Icons by ' + [...credit].sort().join(', ') + '.',
  '   Icons used: ' + count('game-icons') + '.',
  '',
  '2. Phosphor Icons  -  MIT License',
  '   Copyright (c) 2020-present Phosphor Icons',
  '   https://github.com/phosphor-icons/core',
  '   Icons used: ' + list('ph') + '.',
  '',
  '3. Tabler Icons  -  MIT License',
  '   Copyright (c) 2020-present Paweł Kuna',
  '   https://github.com/tabler/tabler-icons',
  '   Icons used: ' + list('tabler') + '.',
  '',
  '4. Fluent Emoji (High Contrast)  -  MIT License',
  '   Copyright (c) Microsoft Corporation',
  '   https://github.com/microsoft/fluentui-emoji',
  '   Icons used: ' + list('fluent-emoji-high-contrast') + '.',
  '',
  '5. Material Design Icons  -  Apache License 2.0',
  '   Copyright (c) Pictogrammers',
  '   https://github.com/Templarian/MaterialDesign  |  https://www.apache.org/licenses/LICENSE-2.0',
  '   Icons used: ' + list('mdi') + '.',
  '',
  '6. Temaki  -  CC0 1.0 (public domain)',
  '   https://github.com/rapideditor/temaki',
  '   Icons used: ' + list('temaki') + '.',
  '',
  'MIT License (applies to Phosphor Icons, Tabler Icons and Fluent Emoji)',
  '',
  'Permission is hereby granted, free of charge, to any person obtaining a copy of',
  'this software and associated documentation files (the "Software"), to deal in',
  'the Software without restriction, including without limitation the rights to',
  'use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies',
  'of the Software, and to permit persons to whom the Software is furnished to do',
  'so, subject to the following conditions:',
  '',
  'The above copyright notice and this permission notice shall be included in all',
  'copies or substantial portions of the Software.',
  '',
  'THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR',
  'IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,',
  'FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE',
  'AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER',
  'LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,',
  'OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE',
  'SOFTWARE.',
  '',
].join('\n');
fs.writeFileSync(path.join(root, 'NOTICE'), notice);
const esc = (v) => v.replace(/\\/g, '\\\\').replace(/'/g, "\\'");
const q = (v) => "'" + esc(v) + "'";
const rows = Object.entries(mapping).map(([id, [label, , kw, cat]]) =>
  '  (' + [id, label, kw, cat].map(q).join(', ') + '),');
fs.writeFileSync(path.join(root, 'lib/models/waypoint_type_data.dart'), [
  '// GENERATED by tools/waypoint_icons/generate.js from mapping.json. Do not edit.',
  '// (id, label, search keywords, category id)',
  'const List<(String, String, String, String)> kWaypointTypeData = [',
  ...rows,
  '];',
  '',
  '/// game-icons.net authors credited under CC BY 3.0.',
  'const List<String> kGameIconsAuthors = [' + [...credit].sort().map(q).join(', ') + '];',
  '',
].join('\n'));
console.log('icons', Object.keys(mapping).length, 'credits', [...credit].join(', '));
