// Word-library index for EnRecall iOS (DEPLOY-2.md §3–§4, DEPLOY-7.md §4).
//
// Reads this project's own private `packs` Storage bucket through the
// iOS backend's own credentials (SUPABASE_URL +
// SUPABASE_SERVICE_ROLE_KEY, passed in as a StoreAccess object). Only GET on
// this one bucket; never REST/RPC, upload or delete. The key lives in an
// Edge Function secret — never in code. Pure logic only — no Deno or npm
// imports — so the functions can be exercised with plain Node as well.

/**
 * Access to this project's own private `packs` bucket (DEPLOY-7.md §4).
 * Built in index.ts from the auto-provided Edge Function env;
 * library.ts never reads env.
 */
export interface StoreAccess {
  /** iOS backend API URL, e.g. https://<ref>.supabase.co */
  base: string;
  key: string;
  headers: Record<string, string>;
}

/** Headers for a GET on the private `packs` bucket. Old JWT-format keys
 *  also need Authorization; new sb_secret_ keys only need apikey. */
export function makeStoreAccess(base: string, key: string): StoreAccess {
  const headers: Record<string, string> = { apikey: key };
  if (key.startsWith("eyJ")) headers.Authorization = `Bearer ${key}`;
  return { base, key, headers };
}

const PACK_IDS = [
  "gsat-1",
  "gsat-2",
  "gsat-3",
  "gsat-4",
  "gsat-5",
  "gsat-6",
  "phrasebook",
];

const CATALOG_TTL_MS = 10 * 60 * 1000;

export interface LibraryEntry {
  library_word_id: string;
  word: string;
  pos: string;
  zh: string;
  example: string | null;
  example_zh: string | null;
  pack: string;
}

/** §4.1 */
export function normalize(s: string): string {
  return s
    .trim()
    .toLowerCase()
    .replace(/[’‘]/g, "'")
    .replace(/\s+/g, " ");
}

/** §4.4 */
export function phraseCore(p: string): string {
  return normalize(p)
    .replace(/\([^)]*\)|（[^）]*）/g, " ")
    .replace(/\b(sb\/sth|sb|sth|one's|oneself|v-ing|v)\b/g, " ")
    .replace(/…|\.\.\./g, " ")
    .replace(/\s+/g, " ")
    .trim();
}

interface RawMeaning {
  pos: string;
  zh: string;
  examples?: { en: string; zh: string }[];
}

/** §4.3 — one word (with all its meanings) becomes one card. */
export function wordCard(
  word: string,
  meanings: RawMeaning[],
): { pos: string; zh: string; example: string | null; example_zh: string | null } {
  const posList: string[] = [];
  for (const m of meanings) {
    if (!posList.includes(m.pos)) posList.push(m.pos);
  }
  const pos = posList.join(" / ");
  const zh =
    posList.length <= 1
      ? meanings.map((m) => m.zh).join("；")
      : meanings.map((m) => `${m.pos} ${m.zh}`).join("\n");
  const withEx = meanings.find((m) => m.examples && m.examples.length > 0);
  return {
    pos,
    zh,
    example: withEx ? withEx.examples![0].en : null,
    example_zh: withEx ? withEx.examples![0].zh : null,
  };
}

export class LibraryIndex {
  byId = new Map<string, LibraryEntry>();
  byWord = new Map<string, string>();
  byPhrase = new Map<string, string>();
  byPhraseCore = new Map<string, string[]>();

  addWord(raw: { word: string; meanings: RawMeaning[] }, pack: string): void {
    const id = "w:" + normalize(raw.word);
    const card = wordCard(raw.word, raw.meanings ?? []);
    const entry: LibraryEntry = { library_word_id: id, word: raw.word, ...card, pack };
    // Fixes are added after main files, so they win on overlap (§3.2).
    this.byId.set(id, entry);
    this.byWord.set(normalize(raw.word), id);
  }

  addPhrase(
    raw: { p: string; pos: string; zh: string; ex?: string; exZh?: string },
    pack: string,
  ): void {
    const id = "p:" + normalize(raw.p);
    const entry: LibraryEntry = {
      library_word_id: id,
      word: raw.p,
      pos: raw.pos,
      zh: raw.zh,
      example: raw.ex ?? null,
      example_zh: raw.exZh ?? null,
      pack,
    };
    this.byId.set(id, entry);
    this.byPhrase.set(normalize(raw.p), id);
    const core = phraseCore(raw.p);
    const list = this.byPhraseCore.get(core) ?? [];
    if (!list.includes(id)) list.push(id);
    this.byPhraseCore.set(core, list);
  }

  /** §4.4 match order: word key, phrase full key, phrase core key. */
  lookup(query: string): LibraryEntry[] {
    const q = normalize(query);
    const wordId = this.byWord.get(q);
    if (wordId) {
      const e = this.byId.get(wordId);
      if (e) return [e];
    }
    const phraseId = this.byPhrase.get(q);
    if (phraseId) {
      const e = this.byId.get(phraseId);
      if (e) return [e];
    }
    const coreIds = this.byPhraseCore.get(phraseCore(query)) ?? [];
    const out: LibraryEntry[] = [];
    for (const id of coreIds) {
      const e = this.byId.get(id);
      if (e) out.push(e);
    }
    return out;
  }
}

interface CatalogPack {
  id: string;
  kind: string;
  level?: number;
  version: number;
  files: { name: string; path: string }[];
}

async function fetchJson(store: StoreAccess, path: string): Promise<unknown> {
  const resp = await fetch(`${store.base}/storage/v1/object/packs/${path}`, {
    headers: store.headers,
  });
  if (!resp.ok) throw new Error(`store fetch failed: ${resp.status} ${path}`);
  if (path.endsWith(".gz")) {
    const buf = await resp.arrayBuffer();
    const text = await new Response(
      new Blob([buf]).stream().pipeThrough(new DecompressionStream("gzip")),
    ).text();
    return JSON.parse(text);
  }
  return await resp.json();
}

async function buildIndex(
  store: StoreAccess,
): Promise<{ index: LibraryIndex; versions: Record<string, number> }> {
  const catalog = (await fetchJson(store, "store/catalog.json")) as {
    packs: CatalogPack[];
  };
  const versions: Record<string, number> = {};
  const index = new LibraryIndex();
  for (const pack of catalog.packs ?? []) {
    if (!PACK_IDS.includes(pack.id)) continue;
    versions[pack.id] = pack.version;
    const wanted =
      pack.kind === "phrase"
        ? ["phrasebook.json"]
        : [`level${pack.level}.json`, `fixes-level${pack.level}.json`];
    // Main files first, fixes last so fixes win on overlap.
    const files = [...(pack.files ?? [])].sort((a, b) => {
      const rank = (n: string) => (n.startsWith("fixes-") ? 1 : 0);
      return rank(a.name) - rank(b.name);
    });
    for (const f of files) {
      if (!wanted.includes(f.name)) continue;
      const data = await fetchJson(store, f.path);
      if (pack.kind === "phrase") {
        for (const item of ((data as { items?: unknown[] }).items ?? [])) {
          index.addPhrase(
            item as { p: string; pos: string; zh: string; ex?: string; exZh?: string },
            pack.id,
          );
        }
      } else {
        for (const w of ((data as { words?: unknown[] }).words ?? [])) {
          index.addWord(
            w as { word: string; meanings: RawMeaning[] },
            pack.id,
          );
        }
      }
      // Raw objects are dropped here (one file at a time, §5.3).
    }
  }
  return { index, versions };
}

let cached: { index: LibraryIndex; versions: Record<string, number> } | null = null;
let lastCatalogAt = 0;
let building: Promise<LibraryIndex> | null = null;

/** Lazily built, module-level index; catalog re-read every 10 minutes and
 *  the index rebuilt only when a pack version changed (§5.3). */
export async function getLibraryIndex(store: StoreAccess): Promise<LibraryIndex> {
  const now = Date.now();
  if (cached && now - lastCatalogAt < CATALOG_TTL_MS) return cached.index;
  if (building) return building;
  building = (async () => {
    try {
      if (cached) {
        // Cheap path: re-read only the catalog; rebuild only on change.
        const catalog = (await fetchJson(store, "store/catalog.json")) as {
          packs: CatalogPack[];
        };
        const versions: Record<string, number> = {};
        for (const pack of catalog.packs ?? []) {
          if (PACK_IDS.includes(pack.id)) versions[pack.id] = pack.version;
        }
        lastCatalogAt = Date.now();
        const same =
          Object.keys(versions).length === Object.keys(cached.versions).length &&
          Object.entries(versions).every(([k, v]) => cached!.versions[k] === v);
        if (same) return cached.index;
      }
      const built = await buildIndex(store);
      cached = built;
      lastCatalogAt = Date.now();
      return built.index;
    } finally {
      building = null;
    }
  })();
  return building;
}

export async function fetchCatalog(
  store: StoreAccess,
): Promise<CatalogPack[]> {
  const catalog = (await fetchJson(store, "store/catalog.json")) as {
    packs: CatalogPack[];
  };
  return catalog.packs ?? [];
}

function fileOf(pack: CatalogPack, name: string) {
  return (pack.files ?? []).find((f) => f.name === name);
}

/**
 * Raw word entries of one pack (levelN.json + fixes-levelN.json, fixes win).
 * One pack at a time: the parsed file is dropped after the wanted entries
 * are taken out. Returns normalize(word) -> raw entry.
 */
export async function fetchRawWords(
  store: StoreAccess,
  catalog: CatalogPack[],
  packId: string,
): Promise<Map<string, unknown>> {
  const pack = catalog.find((p) => p.id === packId);
  if (!pack) throw new Error(`pack not found: ${packId}`);
  const out = new Map<string, unknown>();
  const files = [...(pack.files ?? [])].sort((a, b) => {
    const rank = (n: string) => (n.startsWith("fixes-") ? 1 : 0);
    return rank(a.name) - rank(b.name);
  });
  for (const f of files) {
    if (!/^level\d+\.json$/.test(f.name) && !/^fixes-level\d+\.json$/.test(f.name)) {
      continue;
    }
    const data = (await fetchJson(store, f.path)) as {
      words?: { word: string }[];
    };
    for (const w of data.words ?? []) out.set(normalize(w.word), w);
  }
  return out;
}

/** Raw phrasebook entries: normalize(p) -> raw item. */
export async function fetchRawPhrases(
  store: StoreAccess,
  catalog: CatalogPack[],
): Promise<Map<string, unknown>> {
  const pack = catalog.find((p) => p.id === "phrasebook");
  if (!pack) throw new Error("phrasebook pack not found");
  const f = fileOf(pack, "phrasebook.json");
  if (!f) throw new Error("phrasebook.json not found");
  const data = (await fetchJson(store, f.path)) as {
    items?: { p: string }[];
  };
  const out = new Map<string, unknown>();
  for (const it of data.items ?? []) out.set(normalize(it.p), it);
  return out;
}

/**
 * Comparison groups indexed by word, from every level's
 * similar-levelN.json (one file at a time, dropped after scanning).
 * A pair may be filed under the other word's level, so all levels are
 * checked, not just the word's own level.
 */
export async function buildSimilarIndex(
  store: StoreAccess,
  catalog: CatalogPack[],
): Promise<Map<string, unknown[]>> {
  const out = new Map<string, unknown[]>();
  for (const pack of catalog) {
    if (pack.kind !== "word" || pack.level == null) continue;
    const f = fileOf(pack, `similar-level${pack.level}.json`);
    if (!f) continue;
    let data: { pairs?: { a?: string; b?: string }[] };
    try {
      data = (await fetchJson(store, f.path)) as typeof data;
    } catch {
      continue;
    }
    for (const pair of data.pairs ?? []) {
      for (const w of [pair.a, pair.b]) {
        const key = normalize(w ?? "");
        if (!key) continue;
        const list = out.get(key) ?? [];
        list.push(pair);
        out.set(key, list);
      }
    }
  }
  return out;
}
