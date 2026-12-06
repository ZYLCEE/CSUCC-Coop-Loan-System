// Identifies which loan requirement a document's OCR text belongs to.
// Each category has "strong" phrases (a title that names the document) worth
// three points and supporting phrases worth one point each. A category is
// detected at three points, or two for IDs, which carry little text and are
// often photographed.

const kinds = {
  validId: {
    label: "Valid ID",
    threshold: 2,
    strong: [
      /\bpass\s?port\b/, /\bpasaporte\b/,
      /\bdriver'?s?\s*licen[cs]e\b/, /\bnon[- ]?professional\b/, /\bland transportation office\b/, /\blto\b/,
      /\bumid\b/, /\bunified multi[- ]?purpose\b/,
      /\bphil\s?sys\b/, /\bphilippine identification\b/, /\bnational id\b/, /\bephil\s?id\b/, /\bpambansang pagkakakilanlan\b/,
      /\bsocial security system\b/, /\bsss\s*(id|card|number|no)\b/, /\bgsis\b/,
      /\bprofessional regulation commission\b/, /\bprc\s*(id|card)\b/,
      /\bpostal\s*(id|identity)\b/, /\bphilpost\b/,
      /\bvoter'?s?\s*(id|identification|certificate)\b/, /\bcommission on elections\b/, /\bcomelec\b/,
      /\btin\s*(id|card)\b/, /\btaxpayer identification\b/,
      /\bphil\s?health\s*(id|card|identification)\b/, /\bpag-?ibig\s*(id|loyalty|card)\b/, /\bhdmf\s*(id|card)\b/,
      /\bsenior citizen\b/, /\bpwd\s*(id|card)?\b/, /\bpersons? with disabilit/,
      /\bbarangay\s*(id|identification)\b/, /\b(student|school)\s*id\b/, /\b(employee|company|office)\s*id(entification)?\s*card\b/,
      /\bnbi clearance\b/, /\bnational bureau of investigation\b/, /\bpolice clearance\b/,
      /\bowwa\b/, /\bofw\s*(id|e-?card)\b/, /\bseaman'?s book\b/, /\bintegrated bar\b/,
      /\bidentification card\b/, /\bidentity card\b/, /\bid card\b/, /\bvalid id\b/,
    ],
    supporting: [
      /republic of the philippines/, /republika ng pilipinas/,
      /date of birth|birth\s*date|\bdob\b|petsa ng kapanganakan/,
      /\bsex\b|kasarian/, /nationality|citizenship/, /\bsignature\b|lagda/,
      /valid until|expir|date of issue|issued on|date issued/,
      /\bid\s*(no|number|#)|card\s*(no|number)|license\s*(no|number)/,
      /blood type/, /surname|last name|given name|first name|middle name|apelyido/,
      /\bheight\b|\bweight\b/, /civil status/, /\baddress\b|tirahan/,
    ],
  },
  payslip: {
    label: "Pay Slip",
    threshold: 3,
    strong: [/\bpay\s?slip\b/, /\bpayroll\s*(slip|statement|register|period)\b/, /\bsalary\s*slip\b/, /\bpay\s*stub\b/, /\b(earnings|pay)\s*statement\b/, /\bstatement of earnings\b/],
    supporting: [
      /gross\s*(pay|income|earnings|salary)/, /net\s*(pay|income|salary|amount)/, /basic\s*(pay|salary)/,
      /total\s*deductions?|\bdeductions?\b/, /pay\s*(period|date)|cut-?off/, /withholding\s*tax/,
      /\bsss\b.*contribution|contribution/, /phil\s?health/, /pag-?ibig|hdmf/, /overtime/, /allowance/, /take\s*home/, /\bearnings\b/,
    ],
  },
  employerCertification: {
    label: "Employer Certification",
    threshold: 3,
    strong: [/certificat(e|ion) of employment/, /employment certificat(e|ion)/, /\bcoe\b/, /this is to certify that[\s\S]{0,200}\bemployed\b/],
    supporting: [
      /this is to certify/, /currently employed|is employed|has been employed|employed (with|by|at|as)/,
      /\bposition\b|designation/, /date hired|since\b|from .{0,30} to present/, /employment status|permanent|regular employee|contractual/,
      /human resources?|\bhr\b|personnel/, /issued (upon|at) the request|upon (his|her|the) request/, /for whatever (legal )?purpose/,
      /monthly (salary|compensation|income)/, /\bemployer\b/,
    ],
  },
  collateral: {
    label: "Collateral Document",
    threshold: 3,
    strong: [
      /(transfer|original) certificate of title/, /certificate of title/, /\b(tct|oct)\s*(no|number)/, /land title/,
      /tax declaration/, /deed of (absolute )?sale/, /deed of (real estate |chattel )?mortgage/, /real estate mortgage/, /chattel mortgage/,
      /certificate of registration/, /condominium certificate/, /\bor\s*\/\s*cr\b/,
    ],
    supporting: [
      /\blot\s*(no|number)?\b/, /\bblock\b/, /square meters|sq\.?\s*m/, /registered owner/, /\bproperty\b/, /assessed value|market value/,
      /plate\s*(no|number)/, /chassis/, /engine\s*(no|number)/, /motor vehicle/, /technical description/, /registry of deeds/, /\bcollateral\b/, /\bsurvey\b/,
    ],
  },
};
kinds.coMakerId = { ...kinds.validId, label: "Co-maker Valid ID" };

export const documentLabels = Object.fromEntries(Object.entries(kinds).map(([key, value]) => [key, value.label]));
export const checkedKinds = new Set(Object.keys(kinds));

export function scoreText(text) {
  const clean = String(text ?? "").toLowerCase().replace(/[‘’`]/g, "'").replace(/\s+/g, " ").trim();
  const scores = {};
  for (const [key, entry] of Object.entries(kinds)) {
    if (key === "coMakerId") continue;
    const strong = entry.strong.filter(pattern => pattern.test(clean)).length;
    const supporting = entry.supporting.filter(pattern => pattern.test(clean)).length;
    scores[key] = { strong, supporting, score: strong * 3 + supporting, detected: strong * 3 + supporting >= entry.threshold };
  }
  return { clean, scores };
}

// Returns { outcome: "verified" | "needs_replacement", detectedKind, reason, scores }.
export function classify(text, expectedKind, { confidence = null } = {}) {
  const expected = expectedKind === "coMakerId" ? "validId" : expectedKind;
  const label = kinds[expectedKind]?.label ?? "document";
  const { clean, scores } = scoreText(text);
  const ranked = Object.entries(scores).sort(([, a], [, b]) => b.score - a.score || b.strong - a.strong);
  const [bestKind, best] = ranked[0];
  const mine = scores[expected];
  const detectedKind = best.detected ? bestKind : null;

  if (mine?.detected && (mine.strong > 0 || mine.score >= best.score)) {
    return { outcome: "verified", detectedKind: expected, reason: null, scores };
  }
  if (detectedKind && detectedKind !== expected) {
    const found = kinds[detectedKind].label;
    return {
      outcome: "needs_replacement", detectedKind, scores,
      reason: `This file looks like a ${found}, not a ${label}. Please upload the ${label}.`,
    };
  }
  const unreadable = clean.length < 25 || (confidence !== null && confidence < 40);
  return {
    outcome: "needs_replacement", detectedKind: null, scores,
    reason: unreadable
      ? `We could not read this file clearly. Please upload a clear, well-lit photo or PDF of the ${label} with all text visible.`
      : `We could not recognize this file as a ${label}. Please upload a clear copy of the ${label}.`,
  };
}
