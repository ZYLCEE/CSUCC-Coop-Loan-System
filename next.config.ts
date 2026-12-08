import type { NextConfig } from "next";

// The member document check (/api/member/document-check) loads its OCR reader
// from scripts/document-verification at runtime, so the build cannot detect
// those files by itself. List them so hosted deployments (for example Vercel)
// include the reader, its packages, their dependencies and the language data.
const documentCheckFiles = [
  "./scripts/document-verification/**",
  "./node_modules/tesseract.js/**",
  "./node_modules/tesseract.js-core/**",
  "./node_modules/@tesseract.js-data/eng/package.json",
  "./node_modules/@tesseract.js-data/eng/4.0.0_best_int/**",
  "./node_modules/@napi-rs/canvas/**",
  "./node_modules/@napi-rs/canvas-*/**",
  "./node_modules/pdfjs-dist/package.json",
  "./node_modules/pdfjs-dist/legacy/build/**",
  ...["bmp-js", "idb-keyval", "is-url", "node-fetch", "opencollective-postinstall", "regenerator-runtime",
    "tr46", "wasm-feature-detect", "webidl-conversions", "whatwg-url", "zlibjs"].map(name => `./node_modules/${name}/**`),
];

// The on-demand verification run (/api/automation/run) loads the whole worker,
// which also imports the Supabase client by itself.
const automationFiles = [
  ...documentCheckFiles,
  "./scripts/document-verification-worker.mjs",
  "./node_modules/@supabase/**",
  "./node_modules/tslib/**",
  "./node_modules/iceberg-js/**",
];

const nextConfig: NextConfig = {
  outputFileTracingIncludes: {
    "/api/member/document-check": documentCheckFiles,
    "/api/automation/run": automationFiles,
  },
  async headers() {
    const publicAssetCache = [{
      key: "Cache-Control",
      value: "public, max-age=3600, stale-while-revalidate=86400",
    }];
    return [
      { source: "/images/:path*", headers: publicAssetCache },
      { source: "/prototype/:path*", headers: publicAssetCache },
      { source: "/:file.svg", headers: publicAssetCache },
    ];
  },
};

export default nextConfig;
