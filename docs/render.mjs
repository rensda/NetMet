// Zeichnet architecture.drawio als architecture.drawio.svg: ein Bild für GitHub, das draw.io auch bearbeiten kann.
// Aufruf: node render.mjs [vorschau.png]
import { readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);
// Die Pakete dürfen neben dem Skript, im aktuellen Ordner oder global (NODE_PATH) liegen.
const find = (name) => require.resolve(name, { paths: [process.cwd(), here] });
const { chromium } = require(find('playwright'));

const xml = readFileSync(join(here, 'architecture.drawio'), 'utf8');
const target = join(here, 'architecture.drawio.svg');
const margin = 10;

const browser = await chromium.launch();
try {
  const page = await browser.newPage({ viewport: { width: 900, height: 900 } });
  page.on('pageerror', (error) => { throw error; });
  await page.setContent('<!DOCTYPE html><body></body>');
  await page.evaluate(() => { window.mxLoadResources = false; window.mxLoadStylesheets = false; });
  await page.addScriptTag({ path: find('mxgraph/javascript/mxClient.min.js') });

  const { width, height, drawing } = await page.evaluate(({ xml, margin }) => {
    const source = mxUtils.parseXml(xml);
    if (source.querySelector('parsererror')) throw new Error('architecture.drawio ist kein gültiges XML');
    const model = source.querySelector('mxGraphModel');
    if (!model) throw new Error('architecture.drawio ist komprimiert. In draw.io unkomprimiert speichern.');
    for (const cell of model.querySelectorAll('mxCell')) {
      if (/(^|;)html=1/.test(cell.getAttribute('style') ?? '')) {
        throw new Error(`Zelle ${cell.id}: html=1 wird nicht unterstützt, bitte html=0 verwenden`);
      }
    }

    const container = document.body.appendChild(document.createElement('div'));
    const graph = new mxGraph(container);
    graph.foldingEnabled = false;
    new mxCodec(source).decode(model, graph.getModel());
    graph.refresh();

    const bounds = graph.getGraphBounds();
    const width = Math.ceil(bounds.width + 2 * margin);
    const height = Math.ceil(bounds.height + 2 * margin);
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    document.body.appendChild(svg); // Im Dokument, damit sich Texte messen lassen.
    const canvas = new mxSvgCanvas2D(svg, false);
    canvas.foEnabled = false;
    canvas.translate(Math.round(margin - bounds.x), Math.round(margin - bounds.y));
    new mxImageExport().drawState(graph.getView().getState(graph.getModel().getRoot().getChildAt(0)), canvas);

    svg.querySelectorAll('defs:empty').forEach((element) => element.remove());
    svg.querySelectorAll('[font-family]').forEach((element) => element.setAttribute('font-family', 'Helvetica, Arial, sans-serif'));
    const serializer = new XMLSerializer();
    const drawing = [...svg.childNodes].map((node) => serializer.serializeToString(node).replaceAll(' xmlns="http://www.w3.org/2000/svg"', '')).join('\n');
    return { width, height, drawing };
  }, { xml, margin });

  const escaped = xml.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll('\n', '&#10;');
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" role="img" style="background-color: #ffffff; color-scheme: light;" content="${escaped}">
<title>Architektur von NetMet</title>
<rect width="${width}" height="${height}" fill="#ffffff"/>
${drawing}
</svg>
`;

  // Gegenprobe: Das eingebettete Diagramm muss die Quelle unverändert enthalten.
  const embedded = await page.evaluate((text) => {
    const root = new DOMParser().parseFromString(text, 'image/svg+xml').documentElement;
    if (root.localName !== 'svg' || root.querySelector('parsererror, foreignObject, image, script')) return null;
    return root.getAttribute('content');
  }, svg);
  if (embedded !== xml) throw new Error('Das SVG ist ungültig oder enthält ein anderes Diagramm als die Quelle');
  writeFileSync(target, svg);
  console.log(`${target} (${width} × ${height})`);

  if (process.argv[2]) {
    await page.setContent(`<body style="margin:0"><img style="display:block;width:900px" src="data:image/svg+xml;base64,${Buffer.from(svg).toString('base64')}">`);
    await page.locator('img').screenshot({ path: process.argv[2] });
  }
} finally {
  await browser.close();
}
