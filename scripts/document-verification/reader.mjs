// Reads text from an uploaded loan document on this server with Tesseract OCR.
// Files are not sent to any outside service.
import path from "node:path";
import { createRequire } from "node:module";
import { pathToFileURL } from "node:url";
import { createCanvas, loadImage } from "@napi-rs/canvas";
import { createWorker } from "tesseract.js";
import { classify } from "./classifier.mjs";

const require = createRequire(import.meta.url);
const languagePath = path.join(path.dirname(require.resolve("@tesseract.js-data/eng/package.json")), "4.0.0_best_int");

export const imageTypes = new Set(["image/jpeg", "image/png", "image/webp"]);
export const supportedTypes = new Set([...imageTypes, "application/pdf"]);

/** The file itself is unusable (corrupt, unsupported). The member must re-upload. */
export class UnreadableFileError extends Error {}

let engine = null;
async function ocr() {
  engine ??= createWorker("eng", 1, { langPath: languagePath, gzip: true, cacheMethod: "none", logger: () => {} });
  return engine;
}
export async function closeReader() {
  if (engine) { const worker = await engine; engine = null; await worker.terminate(); }
}

function prepare(source, rotation) {
  const longest = Math.max(source.width, source.height);
  const scale = longest > 2200 ? 2200 / longest : longest < 1200 ? 1200 / longest : 1;
  const w = Math.max(1, Math.round(source.width * scale)), h = Math.max(1, Math.round(source.height * scale));
  const turned = rotation === 90 || rotation === 270;
  const canvas = createCanvas(turned ? h : w, turned ? w : h);
  const context = canvas.getContext("2d");
  context.fillStyle = "#fff";
  context.fillRect(0, 0, canvas.width, canvas.height);
  context.translate(canvas.width / 2, canvas.height / 2);
  context.rotate((rotation * Math.PI) / 180);
  context.drawImage(source, -w / 2, -h / 2, w, h);
  return canvas.toBuffer("image/png");
}

async function recognize(png) {
  const { data } = await (await ocr()).recognize(png);
  return { text: data.text ?? "", confidence: typeof data.confidence === "number" ? data.confidence : null };
}

// Phone photos are often sideways, so a weak first read is retried rotated.
async function readPicture(source, expectedKind) {
  let best = null;
  for (const rotation of [0, 90, 270, 180]) {
    const read = await recognize(prepare(source, rotation));
    const result = classify(read.text, expectedKind, { confidence: read.confidence });
    const strength = result.scores[expectedKind === "coMakerId" ? "validId" : expectedKind]?.score ?? 0;
    const candidate = { ...read, result, strength, rotation };
    if (!best || strength > best.strength) best = candidate;
    if (result.outcome === "verified") return candidate;
  }
  return best;
}

let pdfjs = null;
async function loadPdf(bytes) {
  if (!pdfjs) {
    pdfjs = await import("pdfjs-dist/legacy/build/pdf.mjs");
    pdfjs.GlobalWorkerOptions.workerSrc = pathToFileURL(require.resolve("pdfjs-dist/legacy/build/pdf.worker.mjs")).href;
  }
  try {
    return await pdfjs.getDocument({ data: new Uint8Array(bytes), isEvalSupported: false, disableFontFace: true, verbosity: 0 }).promise;
  } catch {
    throw new UnreadableFileError("The PDF could not be opened.");
  }
}

async function readPdf(bytes, expectedKind) {
  const pdf = await loadPdf(bytes);
  try {
    const pages = Math.min(pdf.numPages, 3);
    const embedded = [];
    for (let number = 1; number <= pages; number++) {
      const content = await (await pdf.getPage(number)).getTextContent();
      embedded.push(content.items.map(item => ("str" in item ? item.str : "")).join(" "));
    }
    const text = embedded.join(" ").trim();
    if (text.length >= 40) {
      const result = classify(text, expectedKind);
      if (result.outcome === "verified") return { text, confidence: null, result, source: "pdf-text" };
    }
    // Scanned PDF, or embedded text that did not match: read the page images.
    let best = null;
    for (let number = 1; number <= Math.min(pages, 2); number++) {
      const page = await pdf.getPage(number);
      const base = page.getViewport({ scale: 1 });
      const viewport = page.getViewport({ scale: Math.min(3, 2000 / Math.max(base.width, base.height)) });
      const canvas = createCanvas(Math.ceil(viewport.width), Math.ceil(viewport.height));
      await page.render({ canvasContext: canvas.getContext("2d"), viewport }).promise;
      const read = await readPicture(canvas, expectedKind);
      const combined = classify(`${text} ${read.text}`, expectedKind, { confidence: read.confidence });
      const candidate = { text: `${text} ${read.text}`.trim(), confidence: read.confidence, result: combined, source: `pdf-page-${number}` };
      if (combined.outcome === "verified") return candidate;
      best ??= candidate;
    }
    return best ?? { text, confidence: null, result: classify(text, expectedKind), source: "pdf-text" };
  } finally {
    await pdf.destroy();
  }
}

export async function readDocument(bytes, contentType, expectedKind) {
  if (contentType === "application/pdf") return readPdf(bytes, expectedKind);
  if (!imageTypes.has(contentType)) throw new UnreadableFileError("Unsupported file type.");
  let picture;
  try { picture = await loadImage(bytes); } catch { throw new UnreadableFileError("The image could not be opened."); }
  const read = await readPicture(picture, expectedKind);
  return { text: read.text, confidence: read.confidence, result: read.result, source: `image-rotated-${read.rotation}` };
}
