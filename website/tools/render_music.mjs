// Engraves the pictures of music on the website with Verovio (the same engraver as
// the app) from a piece bundled with Large Score. Run: npm install, then
// node tools/render_music.mjs. Writes public/img/music/*.svg.
import createVerovioModule from 'verovio/wasm';
import { VerovioToolkit } from 'verovio/esm';
import fs from 'fs';
import path from 'path';
import { fileURLToPath } from 'url';

const here = path.dirname(fileURLToPath(import.meta.url));
const out = path.join(here, '..', 'public', 'img', 'music');
const piece = fs.readFileSync(path.join(here, '..', '..', 'LargeScore', 'Resources', 'Samples', 'evening-air.musicxml'), 'utf8');
fs.mkdirSync(out, { recursive: true });

const tk = new VerovioToolkit(await createVerovioModule());
const base = { breaks: 'auto', svgViewBox: true, svgRemoveXlink: true, footer: 'none', header: 'none',
  pageMarginTop: 30, pageMarginBottom: 30, pageMarginLeft: 30, pageMarginRight: 30, adjustPageHeight: true };
// Large Score's bold lines.
const bold = { staffLineWidth: 0.3, stemWidth: 0.4, barLineWidth: 0.5, ledgerLineThickness: 0.35 };

function render(name, xml, options, bars) {
  tk.setOptions({ ...base, ...options });
  tk.loadData(xml);
  if (bars) { tk.select({ measureRange: bars }); tk.redoLayout(); }
  // Stray ids make each file unique; the pictures are used as masks, so they're dropped.
  const svg = tk.renderToSVG(1).replace(/<desc>[^<]*<\/desc>/, '');
  fs.writeFileSync(path.join(out, name + '.svg'), svg);
  const box = svg.match(/viewBox="0 0 (\d+) (\d+)"/);
  console.log(name, box[1] + 'x' + box[2], Math.round(svg.length / 1024) + ' kB');
}

// The part as an A4 page prints it: five bars a line, title at the top.
// The bundled piece names its composer "Test piece"; the page shows its title only.
render('printed', piece.replace(/<creator[^>]*>[^<]*<\/creator>/g, ''), { pageWidth: 2100, pageHeight: 2970, adjustPageHeight: false, header: 'auto', pageMarginTop: 90 });
// The same part in Large Score: two or three bars a line, bold lines.
render('large', piece, { pageWidth: 700, ...bold }, '1-5');
// Key reminders: the key's flat printed on every B.
const reminded = piece.replace(/(<note>(?:(?!<\/note>)[\s\S])*?<step>B<\/step>(?:(?!<\/note>)[\s\S])*?)(<type>[^<]*<\/type>)/g,
  (all, head, type) => all.includes('<accidental>') ? all : head + type + '<accidental>flat</accidental>');
render('reminders-off', piece, { pageWidth: 860, ...bold }, '1-2');
render('reminders-on', reminded, { pageWidth: 860, ...bold }, '1-2');
// A short excerpt for the colours.
render('excerpt', piece, { pageWidth: 720, ...bold }, '9-10');
