// Pattern (句型) key/id and detail validation (DEPLOY-4.md §2–§3).
// Pure logic, no I/O, so it can be unit-tested with plain Node.

export const PATTERN_ID_PREFIX = "pt:";

/** Normalize one anchor: lowercase, curly quotes → straight, collapse
 *  whitespace, be/do/have → base form (am/are/was/were/been → is,
 *  does/did → do, has/had → have). */
export function normalizeAnchor(raw: string): string {
  return raw
    .trim()
    .toLowerCase()
    .replace(/[’‘]/g, "'")
    .replace(/\s+/g, " ")
    .split(" ")
    .map((w) => {
      if (w === "am" || w === "are" || w === "was" || w === "were" || w === "been") return "is";
      if (w === "does" || w === "did") return "do";
      if (w === "has" || w === "had") return "have";
      return w;
    })
    .join(" ");
}

const ANCHOR_RE = /^[A-Za-z' \-]+$/;

export interface AnchorCheck {
  ok: boolean;
  anchors?: string[];
  reason?: string;
}

/** Validate raw anchors (1–6, each 1–60 chars, only letters/space/'/-). */
export function normalizeAnchors(input: unknown): AnchorCheck {
  if (!Array.isArray(input)) return { ok: false, reason: "anchors 必須是陣列" };
  if (input.length < 1 || input.length > 6) {
    return { ok: false, reason: "anchors 必須是 1–6 個" };
  }
  const out: string[] = [];
  for (const raw of input) {
    if (typeof raw !== "string") {
      return { ok: false, reason: "anchors 必須是字串陣列" };
    }
    const n = normalizeAnchor(raw);
    if (n.length < 1 || n.length > 60) {
      return { ok: false, reason: `anchor 必須是 1–60 字：「${raw}」` };
    }
    if (!ANCHOR_RE.test(n)) {
      return { ok: false, reason: `anchor 只能有英文字母、空白、'、-：「${raw}」` };
    }
    out.push(n);
  }
  return { ok: true, anchors: out };
}

export function keyForAnchors(anchors: string[]): string {
  return anchors.join("|");
}

export function idForKey(key: string): string {
  return PATTERN_ID_PREFIX + key;
}

export interface DetailCheck {
  ok: boolean;
  /** Sanitized detail: only known fields, normalized anchors. */
  detail?: Record<string, unknown>;
  reason?: string;
}

const LEVELS = new Set(["基礎", "進階", "寫作"]);

function isNonEmptyString(v: unknown): v is string {
  return typeof v === "string" && v.trim().length > 0;
}

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

/** Optional string field: returns the trimmed value, or undefined when
 *  absent/null/empty. Returns null when present but not a string. */
function optTrimmedString(v: unknown): string | undefined | null {
  if (v === undefined || v === null) return undefined;
  if (typeof v !== "string") return null;
  const t = v.trim();
  return t === "" ? undefined : t;
}

function byteLength(s: string): number {
  return new TextEncoder().encode(s).length;
}

/** Validate a pattern detail object (DEPLOY-4.md §3) and return the
 *  sanitized copy (unknown fields dropped). */
export function validateDetail(input: unknown): DetailCheck {
  if (!isRecord(input)) return { ok: false, reason: "detail 必須是物件" };

  const pattern =
    typeof input.pattern === "string" ? input.pattern.trim() : "";
  if (pattern.length < 1 || pattern.length > 120) {
    return { ok: false, reason: "pattern 必須是 1–120 字的字串" };
  }
  const zh = typeof input.zh === "string" ? input.zh.trim() : "";
  if (zh.length < 1 || zh.length > 120) {
    return { ok: false, reason: "zh 必須是 1–120 字的字串" };
  }

  const anchorCheck = normalizeAnchors(input.anchors);
  if (!anchorCheck.ok || !anchorCheck.anchors) {
    return { ok: false, reason: `anchors 不正確：${anchorCheck.reason}` };
  }
  const anchors = anchorCheck.anchors;

  // slots: 1–10, each { slot, accepts, examples 1–4 }
  // (Spec §3 table says 2–4, but the §3 example itself has a slot with
  // 1 example — and §6 acceptance sends that exact example — so the
  // minimum is 1, not 2.)
  if (!Array.isArray(input.slots) || input.slots.length < 1 || input.slots.length > 10) {
    return { ok: false, reason: "slots 至少要有 1 個、最多 10 個" };
  }
  const slots: Record<string, unknown>[] = [];
  for (let i = 0; i < input.slots.length; i++) {
    const s = input.slots[i];
    if (!isRecord(s)) return { ok: false, reason: `slots[${i}] 必須是物件` };
    if (!isNonEmptyString(s.slot)) {
      return { ok: false, reason: `slots[${i}].slot 是必填` };
    }
    if (!isNonEmptyString(s.accepts)) {
      return { ok: false, reason: `slots[${i}].accepts 是必填` };
    }
    if (
      !Array.isArray(s.examples) ||
      s.examples.length < 1 ||
      s.examples.length > 4 ||
      s.examples.some((e) => !isNonEmptyString(e))
    ) {
      return { ok: false, reason: `slots[${i}].examples 必須是 1–4 個例子` };
    }
    slots.push({
      slot: (s.slot as string).trim(),
      accepts: (s.accepts as string).trim(),
      examples: (s.examples as string[]).map((e) => e.trim()),
    });
  }

  // examples: 2–5, each { en, zh, source? }
  if (!Array.isArray(input.examples) || input.examples.length < 2 || input.examples.length > 5) {
    return { ok: false, reason: "examples 必須是 2–5 句" };
  }
  const examples: Record<string, unknown>[] = [];
  for (let i = 0; i < input.examples.length; i++) {
    const e = input.examples[i];
    if (!isRecord(e)) return { ok: false, reason: `examples[${i}] 必須是物件` };
    if (!isNonEmptyString(e.en) || !isNonEmptyString(e.zh)) {
      return { ok: false, reason: `examples[${i}] 要有 en 和 zh` };
    }
    const ex: Record<string, unknown> = {
      en: (e.en as string).trim(),
      zh: (e.zh as string).trim(),
    };
    const source = optTrimmedString(e.source);
    if (source === null) return { ok: false, reason: `examples[${i}].source 必須是字串` };
    if (source !== undefined) ex.source = source;
    examples.push(ex);
  }

  const detail: Record<string, unknown> = {
    pattern,
    zh,
    anchors,
    slots,
    examples,
  };

  if (input.level !== undefined && input.level !== null) {
    if (typeof input.level !== "string" || !LEVELS.has(input.level)) {
      return { ok: false, reason: "level 必須是 基礎／進階／寫作" };
    }
    detail.level = input.level;
  }
  const register = optTrimmedString(input.register);
  if (register === null) return { ok: false, reason: "register 必須是字串" };
  if (register !== undefined) detail.register = register;
  const explanation = optTrimmedString(input.explanation);
  if (explanation === null) return { ok: false, reason: "explanation 必須是字串" };
  if (explanation !== undefined) detail.explanation = explanation;
  const tips = optTrimmedString(input.tips);
  if (tips === null) return { ok: false, reason: "tips 必須是字串" };
  if (tips !== undefined) detail.tips = tips;

  // Array fields, each ≤ 10 items.
  const arraySpecs: {
    field: string;
    required: string[];
    optional: string[];
  }[] = [
    { field: "variations", required: ["form"], optional: ["note", "en", "zh"] },
    { field: "collocations", required: ["en"], optional: ["zh"] },
    { field: "similar", required: ["pattern"], optional: ["diff", "en", "zh"] },
    { field: "errors", required: ["wrong", "right"], optional: ["note"] },
  ];
  for (const spec of arraySpecs) {
    const v = input[spec.field];
    if (v === undefined || v === null) continue;
    if (!Array.isArray(v) || v.length > 10) {
      return { ok: false, reason: `${spec.field} 必須是陣列、最多 10 筆` };
    }
    const items: Record<string, unknown>[] = [];
    for (let i = 0; i < v.length; i++) {
      const item = v[i];
      if (!isRecord(item)) {
        return { ok: false, reason: `${spec.field}[${i}] 必須是物件` };
      }
      const out: Record<string, unknown> = {};
      for (const f of spec.required) {
        if (!isNonEmptyString(item[f])) {
          return { ok: false, reason: `${spec.field}[${i}].${f} 是必填` };
        }
        out[f] = (item[f] as string).trim();
      }
      for (const f of spec.optional) {
        const val = optTrimmedString(item[f]);
        if (val === null) {
          return { ok: false, reason: `${spec.field}[${i}].${f} 必須是字串` };
        }
        if (val !== undefined) out[f] = val;
      }
      items.push(out);
    }
    detail[spec.field] = items;
  }

  if (byteLength(JSON.stringify(detail)) > 32768) {
    return { ok: false, reason: "detail 超過 32 KB" };
  }
  return { ok: true, detail };
}
