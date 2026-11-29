import { copyFile, mkdir, readdir } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const publicRoot = path.join(root, "public", "document-check");
const coreRoot = path.join(root, "node_modules", "tesseract.js-core");
const languageRoot = path.join(root, "node_modules", "@tesseract.js-data", "eng", "4.0.0_best_int");
await mkdir(path.join(publicRoot, "core"), { recursive: true });
await mkdir(path.join(publicRoot, "lang"), { recursive: true });
await copyFile(path.join(root, "node_modules", "tesseract.js", "dist", "worker.min.js"), path.join(publicRoot, "worker.min.js"));
await copyFile(path.join(root, "node_modules", "tesseract.js", "dist", "tesseract.esm.min.js"), path.join(publicRoot, "tesseract.esm.min.js"));
for (const name of await readdir(coreRoot)) {
  if (/^tesseract-core(?:-|\.)/.test(name)) {
    await copyFile(path.join(coreRoot, name), path.join(publicRoot, "core", name));
  }
}
await copyFile(path.join(languageRoot, "eng.traineddata.gz"), path.join(publicRoot, "lang", "eng.traineddata.gz"));
await copyFile(path.join(root, "node_modules", "pdfjs-dist", "build", "pdf.worker.min.mjs"), path.join(publicRoot, "pdf.worker.min.mjs"));
await copyFile(path.join(root, "node_modules", "pdfjs-dist", "build", "pdf.mjs"), path.join(publicRoot, "pdf.mjs"));
