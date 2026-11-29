const signals = {
  validId: { label: 'Valid ID', strong: [/\bpassport\b/i,/\bdriver'?s license\b/i,/\b(umid|philsys|national id)\b/i,/\b(valid id|identification card|identity card)\b/i,/\b(philippine identification|unified multi.?purpose id)\b/i,/\b(sss|gsis)\b/i,/\bprofessional regulation commission\b/i,/\b(prc|tin)\s*(id|card|identification)\b/i], patterns: [/republic of the philippines/i,/date of birth/i,/date of issue/i,/date of expiry/i] },
  payslip: { label: 'Pay Slip', strong: [/\bpay\s*slip\b/i,/\bpayslip\b/i,/\bpayroll statement\b/i], patterns: [/gross pay/i,/net pay/i,/earnings/i,/deductions/i,/pay period/i,/salary/i] },
  employerCertification: { label: 'Employer Certification', strong: [/certificate of employment/i,/employment certification/i], patterns: [/currently employed/i,/position/i,/date hired/i,/human resources/i,/employment status/i] },
  collateral: { label: 'Collateral Document', strong: [/land title/i,/tax declaration/i,/certificate of title/i,/vehicle registration/i,/official receipt/i], patterns: [/collateral/i,/title number/i,/property description/i,/lot number/i,/registered owner/i] },
};

function classify(text, expected) {
  const clean = text.replace(/\s+/g, ' ').trim();
  const ranked = Object.entries(signals).map(([key, entry]) => ({ key, label: entry.label, strong: entry.strong.some(pattern => pattern.test(clean)), count: entry.patterns.filter(pattern => pattern.test(clean)).length })).sort((a, b) => Number(b.strong) - Number(a.strong) || b.count - a.count);
  const best = ranked[0];
  const expectedLabel = signals[expected]?.label;
  if (!best || (!best.strong && best.count < 1)) return { message: clean.length < 20 ? 'Could not read enough text' : 'Document type is unclear', detail: 'No recognizable document type was detected. Please inspect the original.', tone: 'warning' };
  if (best.key === expected && (best.strong || clean.length >= 20 && best.count >= 2)) return { message: `Looks consistent with ${expectedLabel}`, detail: 'The document category matched the selected requirement.', tone: 'success' };
  if (!best.strong && (clean.length < 20 || best.count < 2)) return { message: 'Document type is uncertain', detail: `Some text resembles ${best.label}; inspect the original to confirm it meets the ${expectedLabel ?? 'document'} requirement.`, tone: 'warning' };
  return { message: `May be a ${best.label}`, detail: `This does not appear to match the ${expectedLabel ?? 'expected'} requirement. Inspect the original; OCR can misread documents.`, tone: 'warning' };
}

export async function checkDocumentType(url, expectedKind) {
  const response = await fetch(url, { cache: 'no-store' });
  if (!response.ok) throw new Error('Could not load the document for an automatic check.');
  const blob = await response.blob();
  const mime = response.headers.get('content-type') || blob.type;
  if (!mime.startsWith('image/') && mime !== 'application/pdf') throw new Error('Automatic checking supports image and PDF documents. Review this file manually.');
  let text = '';
  let confidence = null;
  if (mime === 'application/pdf' || blob.type === 'application/pdf') {
    const pdfjs = await import('/document-check/pdf.mjs');
    pdfjs.GlobalWorkerOptions.workerSrc = '/document-check/pdf.worker.min.mjs';
    const pdf = await pdfjs.getDocument({ data: await blob.arrayBuffer() }).promise;
    const pageText = [];
    const pages = [];
    for (let pageNumber = 1; pageNumber <= Math.min(pdf.numPages, 3); pageNumber++) {
      const page = await pdf.getPage(pageNumber);
      pageText.push((await page.getTextContent()).items.map(item => 'str' in item ? item.str : '').join(' '));
      pages.push(page);
    }
    text = pageText.join(' ').trim();
    if (text.length < 40) {
      const { createWorker } = await import('/document-check/tesseract.esm.min.js');
      const worker = await createWorker('eng', 1, { workerPath: '/document-check/worker.min.js', langPath: '/document-check/lang', corePath: '/document-check/core' });
      try {
        const chunks = [];
        const confidences = [];
        for (const page of pages) {
          const base = page.getViewport({ scale: 1 });
          const viewport = page.getViewport({ scale: Math.min(2, 1600 / base.width) });
          const canvas = document.createElement('canvas');
          canvas.width = Math.ceil(viewport.width); canvas.height = Math.ceil(viewport.height);
          await page.render({ canvas, canvasContext: canvas.getContext('2d'), viewport }).promise;
          const result = await worker.recognize(canvas);
          chunks.push(result.data.text); confidences.push(result.data.confidence);
          canvas.width = 0; canvas.height = 0;
        }
        text = chunks.join(' ');
        confidence = confidences.reduce((sum, value) => sum + value, 0) / confidences.length;
      } finally { await worker.terminate(); }
    }
  } else {
    const { createWorker } = await import('/document-check/tesseract.esm.min.js');
    const worker = await createWorker('eng', 1, { workerPath: '/document-check/worker.min.js', langPath: '/document-check/lang', corePath: '/document-check/core' });
    try {
      const image = await createImageBitmap(blob);
      const canvas = document.createElement('canvas');
      const scale = Math.min(1, 2200 / Math.max(image.width, image.height));
      canvas.width = Math.round(image.width * scale); canvas.height = Math.round(image.height * scale);
      canvas.getContext('2d').drawImage(image, 0, 0, canvas.width, canvas.height);
      image.close();
      const result = await worker.recognize(canvas);
      text = result.data.text; confidence = result.data.confidence;
      canvas.width = 0; canvas.height = 0;
    } finally { await worker.terminate(); }
  }
  const result = classify(text, expectedKind);
  if (confidence !== null && confidence < 35 && result.tone !== 'success') {
    result.message = 'Text is difficult to read';
    result.detail = 'OCR confidence is low. Review the original manually; the automatic check cannot determine whether it is correct.';
    result.tone = 'warning';
  }
  return JSON.stringify(result);
}
