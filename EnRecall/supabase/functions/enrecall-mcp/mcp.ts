// MCP tools for EnRecall iOS (DEPLOY-2.md §5, DEPLOY-3.md §3, DEPLOY-4.md §4,
// DEPLOY-5.md §3: one card in several decks).
//
// Transport and pairing-code resolution live in index.ts; this module only
// builds the server. One fresh McpServer is built per request (stateless),
// so no state is shared between calls. The word-library index is cached at
// module level inside library.ts.

import { McpServer } from "@modelcontextprotocol/server";
import * as z from "zod/v4";
import type { SupabaseClient } from "@supabase/supabase-js";
import {
  getLibraryIndex,
  normalize,
  fetchCatalog,
  fetchRawWords,
  fetchRawPhrases,
  buildSimilarIndex,
  type LibraryEntry,
  type StoreAccess,
} from "./library.ts";
import { PDF_HANDOUT, PATTERN_GUIDE } from "./docs.ts";
import {
  normalizeAnchors,
  keyForAnchors,
  idForKey,
  validateDetail,
} from "./patterns.ts";
import {
  computeOverview,
  computeAnalyze,
  computeListWords,
  progressFor,
  type SnapshotRow,
  type SnapshotPayload,
  type SnapshotCard,
} from "./snapshot.ts";

export interface Pairing {
  patternEditor?: boolean;
  /** Code format valid AND found in ios_devices. */
  valid: boolean;
  codeHash: string | null;
  /** The device lookup itself failed (DB unreachable). */
  dbError: boolean;
}

export const PAIRING_ERROR_TEXT =
  "配對碼無效，請在 EnRecall App 的設定頁重新複製連接器網址。";
const DB_ERROR_TEXT = "暫時無法確認配對碼，請稍後再試。";
const STORE_ERROR_TEXT = "單字庫暫時讀不到，請稍後再試。";
const INBOX_WRITE_ERROR_TEXT = "暫時無法寫入收件匣，請稍後再試。";
const INBOX_READ_ERROR_TEXT = "暫時無法讀取收件匣，請稍後再試。";
const NO_SNAPSHOT_TEXT =
  "還沒收到學習紀錄。請打開 EnRecall App（設定 › Claude 連接器 › 分享學習紀錄要打開），回到前景後會自動上傳。";
const SNAPSHOT_READ_ERROR_TEXT = "學習紀錄暫時讀不到，請稍後再試。";
const PATTERN_READ_ERROR_TEXT = "句型庫暫時讀不到，請稍後再試。";
const PATTERN_WRITE_ERROR_TEXT = "句型庫暫時寫不進去，請稍後再試。";

const INSTRUCTIONS = `你可以幫使用者做三件事：

一、把單字加進 EnRecall App 的牌組：
1. 從使用者提供的圖片或文字辨識出英文單字與片語。
2. 一律轉成原形（ran→run、studies→study、children→child），片語保留原樣（不要加 sb/sth）。
3. 先呼叫 lookup_words。found 的字直接使用回傳資料，不要自己寫例句或改中文。
4. 只有 not_found 的字才由你撰寫：詞性、繁體中文解釋、一句適合高中生程度的英文例句與中文翻譯。
5. 呼叫 add_words 送出（found 的字帶上 library_word_id）。完成後告訴使用者：共幾個字、幾個來自單字庫、幾個是你寫的，並提醒打開 EnRecall App 匯入。
單字庫的一個字是一張卡，裡面已經包含所有詞性與字義，不用挑。

二、把句型做成句型卡（使用者說「句型」、或圖片是雜誌文章並要求整理句型時）：
1. 先 read_docs("pattern-guide") 看格式。
2. 從文章找出值得背的句型（固定結構、可以套用在寫作的），每個句型列出 anchors（固定不變的英文字，原形）。
3. 呼叫 lookup_patterns。found 的直接用 id；similar 的自己判斷是不是同一個句型；not_found 的才照格式完整整理（雜誌原句當第一句例句並寫出處）。
4. 呼叫 add_patterns 送出。完成後告訴使用者：幾個句型、幾個是庫裡現成的、幾個是新整理的，並提醒打開 App 匯入。
單字和句型可以同一次一起做：單字用 add_words，句型用 add_patterns。

三、看學習成效、做複習講義：
- 問最近背得怎樣：先 overview，要細節再 analyze_learning。用數字和短句回答，建議具體、一兩點就好。資料是 App 上次上傳的（看 snapshot_at），太舊就請使用者打開 App。
- 要講義／自測卷／速查表 PDF：先 read_docs("pdf-handout")，照文件挑字、用 get_words 拿完整內容，排成 HTML 再轉 PDF。不要自己編字義或例句。`;

function toolError(text: string) {
  return { content: [{ type: "text" as const, text }], isError: true };
}

function pairingError(pairing: Pairing) {
  return toolError(pairing.dbError ? DB_ERROR_TEXT : PAIRING_ERROR_TEXT);
}

function nullIfEmpty(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const t = v.trim();
  return t === "" ? null : t;
}

function publicEntry(e: LibraryEntry) {
  return {
    library_word_id: e.library_word_id,
    word: e.word,
    pos: e.pos,
    zh: e.zh,
    example: e.example,
    example_zh: e.example_zh,
  };
}

const entrySchema = z.object({
  library_word_id: z.string(),
  word: z.string(),
  pos: z.string(),
  zh: z.string(),
  example: z.string().nullable(),
  example_zh: z.string().nullable(),
});

const lookupOutputSchema = z.object({
  found: z.array(
    z.object({ query: z.string(), entries: z.array(entrySchema) }),
  ),
  not_found: z.array(z.string()),
});

const addWordsOutputSchema = z.object({
  deck: z.string(),
  added: z.number(),
  from_library: z.number(),
  from_claude: z.number(),
  // DEPLOY-5 §3: only present when a snapshot exists; counts sent library
  // words whose id is already in the App's card_ids (will be linked, not new).
  already_in_app: z.number().optional(),
  rejected: z.array(z.object({ word: z.string(), reason: z.string() })),
  message: z.string(),
});

const checkInboxOutputSchema = z.object({
  pending: z.number(),
  decks: z.array(z.object({ deck: z.string(), count: z.number() })),
});

const overviewOutputSchema = z.object({
  snapshot_at: z.string(),
  app_version: z.string(),
  today: z.object({
    reviews: z.number(),
    new_learned: z.number(),
    accuracy: z.number().nullable(),
    minutes_est: z.number(),
  }),
  due: z.object({
    today: z.number(),
    tomorrow: z.number(),
    next_7_days: z.number(),
  }),
  streak_days: z.number(),
  last_7_days: z.object({
    reviews: z.number(),
    new_learned: z.number(),
    accuracy: z.number().nullable(),
    active_days: z.number(),
  }),
  decks: z.array(
    z.object({
      name: z.string(),
      mode: z.string(),
      total: z.number(),
      learned: z.number(),
      mastered: z.number(),
      new_left: z.number(),
    }),
  ),
  totals: z.object({ learned: z.number(), mastered: z.number() }),
});

const analyzeOutputSchema = z.object({
  snapshot_at: z.string(),
  range: z.object({
    from: z.string(),
    to: z.string(),
    days: z.number(),
  }),
  daily: z.array(
    z.object({
      date: z.string(),
      reviews: z.number(),
      new_learned: z.number(),
      accuracy: z.number().nullable(),
    }),
  ),
  ratings: z.object({
    "1": z.number(),
    "2": z.number(),
    "3": z.number(),
    "4": z.number(),
  }),
  accuracy: z.object({
    review: z.number().nullable(),
    learning: z.number().nullable(),
  }),
  most_forgotten: z.array(
    z.object({
      id: z.string(),
      word: z.string(),
      zh: z.string(),
      lapses: z.number(),
      recall: z.number().nullable(),
      memory: z.string(),
      decks: z.array(z.string()),
    }),
  ),
  fading: z.array(
    z.object({
      id: z.string(),
      word: z.string(),
      zh: z.string(),
      recall: z.number().nullable(),
      due: z.string().nullable(),
      memory: z.string(),
    }),
  ),
  decks: z.array(
    z.object({
      name: z.string(),
      reviews: z.number(),
      accuracy: z.number().nullable(),
      learned_in_range: z.number(),
    }),
  ),
  notes: z.array(z.string()),
});

const listWordsOutputSchema = z.object({
  snapshot_at: z.string(),
  total_matched: z.number(),
  words: z.array(
    z.object({
      id: z.string(),
      word: z.string(),
      pos: z.string(),
      zh: z.string(),
      deck: z.string(),
      decks: z.array(z.string()),
      state: z.string(),
      recall: z.number().nullable(),
      memory: z.string(),
      lapses: z.number(),
      reps: z.number(),
      due: z.string().nullable(),
      last_review: z.string().nullable(),
      source: z.string(),
    }),
  ),
});

const lookupPatternsOutputSchema = z.object({
  found: z.array(
    z.object({
      query: z.array(z.string()),
      id: z.string(),
      pattern: z.string(),
      zh: z.string(),
      detail: z.record(z.string(), z.unknown()),
      uses: z.number(),
    }),
  ),
  similar: z.array(
    z.object({
      query: z.array(z.string()),
      candidates: z.array(
        z.object({ id: z.string(), pattern: z.string(), zh: z.string() }),
      ),
    }),
  ),
  not_found: z.array(z.array(z.string())),
});

const addPatternsOutputSchema = z.object({
  deck: z.string(),
  added: z.number(),
  from_library: z.number(),
  saved_new: z.number(),
  updated: z.number(),
  // DEPLOY-5 §3: only present when a snapshot exists; counts sent pattern
  // ids already in the App's card_ids.
  already_in_app: z.number().optional(),
  rejected: z.array(z.object({ pattern: z.string(), reason: z.string() })),
  message: z.string(),
});

const listPatternsOutputSchema = z.object({
  total: z.number(),
  patterns: z.array(
    z.object({
      id: z.string(),
      pattern: z.string(),
      zh: z.string(),
      level: z.string().nullable(),
      uses: z.number(),
      updated_at: z.string(),
    }),
  ),
});

const INBOX_CAP = 2000;

/** Read the latest snapshot for this device (service_role bypasses RLS). */
async function loadSnapshot(
  db: SupabaseClient,
  codeHash: string,
): Promise<
  | { ok: true; row: SnapshotRow }
  | { ok: false; error: string }
> {
  const { data, error } = await db
    .from("ios_snapshots")
    .select("payload, updated_at")
    .eq("code_hash", codeHash)
    .maybeSingle();
  if (error) {
    console.error("snapshot read failed");
    return { ok: false, error: SNAPSHOT_READ_ERROR_TEXT };
  }
  if (!data) return { ok: false, error: NO_SNAPSHOT_TEXT };
  return {
    ok: true,
    row: {
      payload: data.payload as SnapshotPayload,
      updated_at: data.updated_at as string,
    },
  };
}

function jsonResult(result: unknown) {
  return {
    content: [{ type: "text" as const, text: JSON.stringify(result) }],
    structuredContent: result,
  };
}

/**
 * DEPLOY-5 §3: how many of the given ids are already cards in the App
 * (snapshot card_ids). Returns undefined when there is no snapshot — never
 * guess. A snapshot read failure also yields undefined; the add itself must
 * not fail because of it.
 */
async function countAlreadyInApp(
  db: SupabaseClient,
  codeHash: string,
  ids: Iterable<string>,
): Promise<number | undefined> {
  const snap = await loadSnapshot(db, codeHash);
  if (!snap.ok) return undefined;
  // Old snapshots have no card_ids at all: omit the field, don't report 0.
  const cardIds = snap.row.payload.card_ids;
  if (cardIds === undefined) return undefined;
  const inApp = new Set(cardIds);
  let n = 0;
  for (const id of new Set(ids)) {
    if (inApp.has(id)) n++;
  }
  return n;
}

export function buildMcpServer(
  db: SupabaseClient,
  pairing: Pairing,
  store: StoreAccess,
): McpServer {
  const server = new McpServer(
    {
      name: "enrecall-ios",
      version: "4.1.0",
    },
    {
      instructions: INSTRUCTIONS,
    },
  );

  server.registerTool(
    "lookup_words",
    {
      description: "查單字庫裡有沒有這些字。先查再寫，found 的字直接用回傳資料。",
      inputSchema: z.object({
        words: z
          .array(z.string())
          .min(1)
          .max(200)
          .describe("原形單字或片語"),
      }),
      outputSchema: lookupOutputSchema,
      annotations: { readOnlyHint: true },
    },
    async ({ words }) => {
      if (!pairing.valid) return pairingError(pairing);
      let index;
      try {
        index = await getLibraryIndex(store);
      } catch {
        return toolError(STORE_ERROR_TEXT);
      }
      const seen = new Set<string>();
      const found: { query: string; entries: ReturnType<typeof publicEntry>[] }[] = [];
      const notFound: string[] = [];
      for (const raw of words) {
        const q = normalize(raw);
        if (seen.has(q)) continue;
        seen.add(q);
        const entries = index.lookup(raw);
        if (entries.length > 0) {
          found.push({ query: q, entries: entries.map(publicEntry) });
        } else {
          notFound.push(q);
        }
      }
      const result = { found, not_found: notFound };
      return {
        content: [{ type: "text" as const, text: JSON.stringify(result) }],
        structuredContent: result,
      };
    },
  );

  server.registerTool(
    "add_words",
    {
      description: "把單字送進 EnRecall App 的收件匣。",
      inputSchema: z.object({
        deck: z.string().describe("目標牌組名稱，不存在時 App 會自動建立"),
        words: z
          .array(
            z.object({
              word: z.string(),
              pos: z.string().optional(),
              zh: z.string().optional(),
              example: z.string().optional(),
              example_zh: z.string().optional(),
              library_word_id: z
                .string()
                .optional()
                .describe("lookup_words 回傳的 id；有就填"),
            }),
          )
          .min(1)
          .max(200),
      }),
      outputSchema: addWordsOutputSchema,
    },
    async ({ deck, words }) => {
      if (!pairing.valid) return pairingError(pairing);
      const cleanDeck = deck.trim();
      if (cleanDeck.length < 1 || cleanDeck.length > 60) {
        return toolError("牌組名稱要 1–60 個字。");
      }
      let index;
      try {
        index = await getLibraryIndex(store);
      } catch {
        return toolError(STORE_ERROR_TEXT);
      }
      const codeHash = pairing.codeHash!;
      const rows: {
        code_hash: string;
        deck_name: string;
        word: string;
        pos: string | null;
        zh: string;
        example: string | null;
        example_zh: string | null;
        source: string;
        library_word_id: string | null;
      }[] = [];
      const rejected: { word: string; reason: string }[] = [];
      const seenLibrary = new Set<string>();
      const seenClaude = new Set<string>();
      let fromLibrary = 0;
      let fromClaude = 0;
      for (const w of words) {
        const word = typeof w.word === "string" ? w.word.trim() : "";
        if (word.length === 0 || word.length > 120) {
          rejected.push({ word, reason: "單字格式不正確" });
          continue;
        }
        const libId =
          typeof w.library_word_id === "string" ? w.library_word_id.trim() : "";
        const byIdEntry = libId ? index.byId.get(libId) : undefined;
        if (byIdEntry) {
          if (seenLibrary.has(byIdEntry.library_word_id)) continue;
          seenLibrary.add(byIdEntry.library_word_id);
          rows.push({
            code_hash: codeHash,
            deck_name: cleanDeck,
            word: byIdEntry.word,
            pos: byIdEntry.pos,
            zh: byIdEntry.zh,
            example: byIdEntry.example,
            example_zh: byIdEntry.example_zh,
            source: "library",
            library_word_id: byIdEntry.library_word_id,
          });
          fromLibrary++;
          continue;
        }
        const matches = index.lookup(word);
        if (matches.length > 0) {
          for (const m of matches) {
            if (seenLibrary.has(m.library_word_id)) continue;
            seenLibrary.add(m.library_word_id);
            rows.push({
              code_hash: codeHash,
              deck_name: cleanDeck,
              word: m.word,
              pos: m.pos,
              zh: m.zh,
              example: m.example,
              example_zh: m.example_zh,
              source: "library",
              library_word_id: m.library_word_id,
            });
            fromLibrary++;
          }
          continue;
        }
        const zh = typeof w.zh === "string" ? w.zh.trim() : "";
        if (!zh) {
          rejected.push({ word, reason: "缺少中文解釋" });
          continue;
        }
        const pos = typeof w.pos === "string" ? w.pos.trim() : "";
        const dedupeKey = normalize(word) + "|" + normalize(pos);
        if (seenClaude.has(dedupeKey)) continue;
        seenClaude.add(dedupeKey);
        rows.push({
          code_hash: codeHash,
          deck_name: cleanDeck,
          word,
          pos: pos === "" ? null : pos,
          zh,
          example: nullIfEmpty(w.example),
          example_zh: nullIfEmpty(w.example_zh),
          source: "claude",
          library_word_id: null,
        });
        fromClaude++;
      }
      // DEPLOY-5 §3: already_in_app is only reported when a snapshot exists.
      const alreadyInApp = await countAlreadyInApp(
        db,
        codeHash,
        rows
          .filter((r) => r.source === "library" && r.library_word_id)
          .map((r) => r.library_word_id!),
      );
      const { count, error: countErr } = await db
        .from("ios_inbox")
        .select("*", { count: "exact", head: true })
        .eq("code_hash", codeHash);
      if (countErr) {
        console.error("count inbox failed");
        return toolError(INBOX_WRITE_ERROR_TEXT);
      }
      if ((count ?? 0) + rows.length > INBOX_CAP) {
        return toolError("收件匣已滿（2000 筆），請先打開 EnRecall App 匯入。");
      }
      if (rows.length > 0) {
        const { error: insErr } = await db.from("ios_inbox").insert(rows);
        if (insErr) {
          console.error("insert inbox failed");
          return toolError(INBOX_WRITE_ERROR_TEXT);
        }
      }
      const added = rows.length;
      const result = {
        deck: cleanDeck,
        added,
        from_library: fromLibrary,
        from_claude: fromClaude,
        ...(alreadyInApp !== undefined
          ? { already_in_app: alreadyInApp }
          : {}),
        rejected,
        message: `已送出 ${added} 個單字，請打開 EnRecall App 匯入。`,
      };
      return {
        content: [{ type: "text" as const, text: JSON.stringify(result) }],
        structuredContent: result,
      };
    },
  );

  server.registerTool(
    "check_inbox",
    {
      description: "看收件匣裡還有幾筆沒匯入，依牌組分組。",
      inputSchema: z.object({}),
      outputSchema: checkInboxOutputSchema,
      annotations: { readOnlyHint: true },
    },
    async () => {
      if (!pairing.valid) return pairingError(pairing);
      const { data, error } = await db
        .from("ios_inbox")
        .select("deck_name, created_at")
        .eq("code_hash", pairing.codeHash!)
        .order("created_at", { ascending: true });
      if (error) {
        console.error("check inbox failed");
        return toolError(INBOX_READ_ERROR_TEXT);
      }
      const counts = new Map<string, number>();
      for (const row of data ?? []) {
        counts.set(row.deck_name, (counts.get(row.deck_name) ?? 0) + 1);
      }
      const decks = [...counts.entries()].map(([deck, count]) => ({ deck, count }));
      const result = { pending: data?.length ?? 0, decks };
      return {
        content: [{ type: "text" as const, text: JSON.stringify(result) }],
        structuredContent: result,
      };
    },
  );

  server.registerTool(
    "overview",
    {
      description: "今天與近 7 天的複習成效總覽：評分數、答對率、到期數、連續天數、各牌組進度。",
      inputSchema: z.object({}),
      outputSchema: overviewOutputSchema,
      annotations: { readOnlyHint: true },
    },
    async () => {
      if (!pairing.valid) return pairingError(pairing);
      const snap = await loadSnapshot(db, pairing.codeHash!);
      if (!snap.ok) return toolError(snap.error);
      return jsonResult(computeOverview(snap.row, Date.now()));
    },
  );

  server.registerTool(
    "analyze_learning",
    {
      description: "學習成效細節：每日統計、評分分布、最常忘的字、快忘掉的字、各牌組答對率。",
      inputSchema: z.object({
        days: z.number().int().min(1).max(90).default(14),
        top: z.number().int().min(1).max(50).default(15),
        deck: z.string().optional().describe("牌組名稱或 id，選填"),
      }),
      outputSchema: analyzeOutputSchema,
      annotations: { readOnlyHint: true },
    },
    async ({ days, top, deck }) => {
      if (!pairing.valid) return pairingError(pairing);
      const snap = await loadSnapshot(db, pairing.codeHash!);
      if (!snap.ok) return toolError(snap.error);
      return jsonResult(
        computeAnalyze(snap.row, Date.now(), days, top, deck),
      );
    },
  );

  server.registerTool(
    "list_words",
    {
      description: "挑要印成講義的字：依狀態、強弱、忘的次數、複習時間排序。",
      inputSchema: z.object({
        deck: z.string().optional().describe("牌組名稱或 id，選填"),
        state: z
          .enum(["learning", "review", "mastered", "all"])
          .default("all"),
        sort: z
          .enum(["weakest", "lapses", "recent", "due", "alphabet"])
          .default("weakest"),
        min_lapses: z.number().int().min(0).default(0),
        reviewed_within_days: z
          .number()
          .int()
          .min(1)
          .optional()
          .describe("最近 N 天複習過的，選填"),
        limit: z.number().int().min(1).max(300).default(50),
      }),
      outputSchema: listWordsOutputSchema,
      annotations: { readOnlyHint: true },
    },
    async ({ deck, state, sort, min_lapses, reviewed_within_days, limit }) => {
      if (!pairing.valid) return pairingError(pairing);
      const snap = await loadSnapshot(db, pairing.codeHash!);
      if (!snap.ok) return toolError(snap.error);
      return jsonResult(
        computeListWords(snap.row, Date.now(), {
          deck,
          state,
          sort,
          min_lapses,
          reviewed_within_days,
          limit,
        }),
      );
    },
  );

  server.registerTool(
    "get_words",
    {
      description:
        "講義要用的完整內容：單字庫原樣條目（套 fixes）、similar 比較組、學習狀態。一次只解析一個包。",
      inputSchema: z.object({
        ids: z
          .array(z.string())
          .max(120)
          .optional()
          .describe("library_word_id，例如 w:absolute、p:such as"),
        words: z
          .array(z.string())
          .max(120)
          .optional()
          .describe("原形單字或片語"),
      }),
      annotations: { readOnlyHint: true },
    },
    async ({ ids, words }) => {
      if (!pairing.valid) return pairingError(pairing);
      const snap = await loadSnapshot(db, pairing.codeHash!);
      if (!snap.ok) return toolError(snap.error);
      const idList = ids ?? [];
      const wordList = words ?? [];
      if (idList.length === 0 && wordList.length === 0) {
        return toolError("請提供 ids 或 words。");
      }
      let index;
      try {
        index = await getLibraryIndex(store);
      } catch {
        return toolError(STORE_ERROR_TEXT);
      }
      const nowMs = Date.now();
      const cardById = new Map<string, SnapshotCard>(
        (snap.row.payload.cards ?? []).map((c) => [c.id, c]),
      );

      interface Req {
        id: string;
        kind: "word" | "phrase" | "claude";
        pack?: string;
        queryWord?: string;
      }
      const requests: Req[] = [];
      const notFound: string[] = [];
      const seen = new Set<string>();
      for (const rawId of idList) {
        const t = rawId.trim();
        if (!t || seen.has(t)) continue;
        seen.add(t);
        if (t.startsWith("claude:")) {
          requests.push({ id: t, kind: "claude" });
          continue;
        }
        const entry = index.byId.get(t);
        if (!entry) {
          notFound.push(t);
          continue;
        }
        requests.push({
          id: t,
          kind: t.startsWith("p:") ? "phrase" : "word",
          pack: entry.pack,
          queryWord: entry.word,
        });
      }
      for (const w of wordList) {
        const entries = index.lookup(w);
        if (entries.length === 0) {
          if (!notFound.includes(w)) notFound.push(w);
          continue;
        }
        for (const e of entries) {
          if (seen.has(e.library_word_id)) continue;
          seen.add(e.library_word_id);
          requests.push({
            id: e.library_word_id,
            kind: e.library_word_id.startsWith("p:") ? "phrase" : "word",
            pack: e.pack,
            queryWord: e.word,
          });
        }
      }

      let catalog;
      try {
        catalog = await fetchCatalog(store);
      } catch {
        return toolError(STORE_ERROR_TEXT);
      }
      let similarIndex: Map<string, unknown[]>;
      try {
        similarIndex = await buildSimilarIndex(store, catalog);
      } catch {
        return toolError(STORE_ERROR_TEXT);
      }

      const byPack = new Map<string, Req[]>();
      const claudeReqs: Req[] = [];
      for (const r of requests) {
        if (r.kind === "claude") {
          claudeReqs.push(r);
          continue;
        }
        const list = byPack.get(r.pack!) ?? [];
        list.push(r);
        byPack.set(r.pack!, list);
      }

      const outWords: Record<string, unknown>[] = [];
      for (const [packId, reqs] of byPack) {
        let rawMap: Map<string, unknown>;
        try {
          rawMap =
            packId === "phrasebook"
              ? await fetchRawPhrases(store, catalog)
              : await fetchRawWords(store, catalog, packId);
        } catch {
          return toolError(STORE_ERROR_TEXT);
        }
        for (const r of reqs) {
          const raw = rawMap.get(normalize(r.queryWord!));
          if (!raw || typeof raw !== "object") {
            notFound.push(r.id);
            continue;
          }
          const rec = raw as Record<string, unknown>;
          const wordStr =
            (rec.word as string) ?? (rec.p as string) ?? r.queryWord!;
          const similar =
            r.kind === "word"
              ? (similarIndex.get(normalize(wordStr)) ?? [])
              : [];
          outWords.push({
            ...rec,
            library_word_id: r.id,
            similar,
            progress: progressFor(cardById.get(r.id), nowMs),
          });
        }
        // Parsed pack file is dropped here before the next pack.
      }
      for (const r of claudeReqs) {
        const card = cardById.get(r.id);
        if (!card) {
          notFound.push(r.id);
          continue;
        }
        outWords.push({
          id: r.id,
          word: card.word,
          pos: card.pos ?? "",
          zh: card.zh ?? "",
          source: "claude",
          progress: progressFor(card, nowMs),
        });
      }

      const result = {
        snapshot_at: snap.row.updated_at,
        words: outWords,
        not_found: notFound,
      };
      return {
        content: [{ type: "text" as const, text: JSON.stringify(result) }],
      };
    },
  );

  server.registerTool(
    "lookup_patterns",
    {
      description:
        "整理句型前先查句型庫裡有沒有：found 是同一個句型，similar 是可能相同的候選。",
      inputSchema: z.object({
        patterns: z
          .array(
            z.object({
              pattern: z.string().optional().describe("句型公式，選填"),
              anchors: z
                .array(z.string())
                .describe("固定不變的英文字，原形"),
            }),
          )
          .min(1)
          .max(50),
      }),
      outputSchema: lookupPatternsOutputSchema,
      annotations: { readOnlyHint: true },
    },
    async ({ patterns }) => {
      if (!pairing.valid) return pairingError(pairing);
      const { data, error } = await db
        .from("ios_patterns")
        .select("id, key, pattern, zh, detail, uses")
        .order("updated_at", { ascending: false });
      if (error) {
        console.error("patterns read failed");
        return toolError(PATTERN_READ_ERROR_TEXT);
      }
      const rows = (data ?? []) as {
        id: string;
        key: string;
        pattern: string;
        zh: string;
        detail: Record<string, unknown>;
        uses: number;
      }[];
      const byKey = new Map(rows.map((r) => [r.key, r]));
      const found: {
        query: string[];
        id: string;
        pattern: string;
        zh: string;
        detail: Record<string, unknown>;
        uses: number;
      }[] = [];
      const similar: {
        query: string[];
        candidates: { id: string; pattern: string; zh: string }[];
      }[] = [];
      const notFound: string[][] = [];
      const seenKeys = new Set<string>();
      for (const q of patterns) {
        const check = normalizeAnchors(q.anchors);
        if (!check.ok || !check.anchors) {
          notFound.push(
            Array.isArray(q.anchors) ? q.anchors.map(String) : [],
          );
          continue;
        }
        const anchors = check.anchors;
        const key = keyForAnchors(anchors);
        if (seenKeys.has(key)) continue;
        seenKeys.add(key);
        const row = byKey.get(key);
        if (row) {
          found.push({
            query: anchors,
            id: row.id,
            pattern: row.pattern,
            zh: row.zh,
            detail: row.detail,
            uses: row.uses,
          });
          continue;
        }
        const candidates: { id: string; pattern: string; zh: string }[] = [];
        for (const r of rows) {
          if (candidates.length >= 5) break;
          const libAnchors = r.key.split("|");
          let hit = false;
          for (const a of anchors) {
            for (const b of libAnchors) {
              if (a.includes(b) || b.includes(a)) {
                hit = true;
                break;
              }
            }
            if (hit) break;
          }
          if (hit) {
            candidates.push({ id: r.id, pattern: r.pattern, zh: r.zh });
          }
        }
        if (candidates.length > 0) {
          similar.push({ query: anchors, candidates });
        } else {
          notFound.push(anchors);
        }
      }
      return jsonResult({ found, similar, not_found: notFound });
    },
  );

  server.registerTool(
    "add_patterns",
    {
      description:
        "把句型送進 EnRecall App 的收件匣，順便存進句型庫（有 id 用庫裡的，沒 id 驗證 detail 後存進庫裡）。",
      inputSchema: z.object({
        deck: z.string().describe("目標牌組名稱，不存在時 App 會自動建立"),
        patterns: z
          .array(
            z.object({
              id: z
                .string()
                .optional()
                .describe("lookup_patterns 找到的句型 id，只填 id 就好"),
              detail: z
                .record(z.string(), z.unknown())
                .optional()
                .describe("句型內容（第 3 節格式），沒 id 時必填"),
            }),
          )
          .min(1)
          .max(200),
        update_library: z
          .boolean()
          .default(false)
          .describe("庫裡已有這個句型時，是否用新的內容覆蓋"),
      }),
      outputSchema: addPatternsOutputSchema,
    },
    async ({ deck, patterns, update_library }) => {
      if (!pairing.valid) return pairingError(pairing);
      // Includes inserts and usage updates, not just explicit overwrites.
      if (pairing.patternEditor !== true) return toolError("此裝置未獲授權編輯共用句型庫。");
      const cleanDeck = deck.trim();
      if (cleanDeck.length < 1 || cleanDeck.length > 60) {
        return toolError("牌組名稱要 1–60 個字。");
      }
      const codeHash = pairing.codeHash!;

      interface Resolved {
        id: string;
        pattern: string;
        zh: string;
        detail: Record<string, unknown>;
        action: "existing" | "overwrite" | "new";
      }
      const resolved: Resolved[] = [];
      const rejected: { pattern: string; reason: string }[] = [];
      const seenIds = new Set<string>();
      let fromLibrary = 0;
      let savedNew = 0;
      let updated = 0;

      for (const p of patterns) {
        const idRaw = typeof p.id === "string" ? p.id.trim() : "";
        const hasDetail = p.detail !== undefined && p.detail !== null;
        if (idRaw !== "") {
          const { data, error } = await db
            .from("ios_patterns")
            .select("id, pattern, zh, detail, uses")
            .eq("id", idRaw)
            .maybeSingle();
          if (error) {
            console.error("pattern lookup failed");
            return toolError(PATTERN_READ_ERROR_TEXT);
          }
          if (data) {
            if (seenIds.has(data.id)) continue;
            seenIds.add(data.id);
            resolved.push({
              id: data.id,
              pattern: data.pattern,
              zh: data.zh,
              detail: data.detail as Record<string, unknown>,
              action: "existing",
            });
            fromLibrary++;
            continue;
          }
          if (!hasDetail) {
            rejected.push({
              pattern: idRaw,
              reason: "句型庫裡沒有這個 id，請提供 detail",
            });
            continue;
          }
          // id 不存在但有 detail：改走 detail 路線（下面會比對 id 是否一致）。
        }
        if (!hasDetail) {
          rejected.push({ pattern: idRaw, reason: "缺少 detail" });
          continue;
        }
        const check = validateDetail(p.detail);
        if (!check.ok || !check.detail) {
          const label =
            typeof (p.detail as Record<string, unknown>).pattern === "string"
              ? ((p.detail as Record<string, unknown>).pattern as string)
              : idRaw;
          rejected.push({ pattern: label, reason: check.reason! });
          continue;
        }
        const d = check.detail;
        const key = keyForAnchors(d.anchors as string[]);
        const pid = idForKey(key);
        if (idRaw !== "" && idRaw !== pid) {
          rejected.push({
            pattern: d.pattern as string,
            reason: "id 和 detail 的 anchors 不一致",
          });
          continue;
        }
        if (seenIds.has(pid)) continue;
        const { data, error } = await db
          .from("ios_patterns")
          .select("id, pattern, zh, detail, uses")
          .eq("key", key)
          .maybeSingle();
        if (error) {
          console.error("pattern lookup failed");
          return toolError(PATTERN_READ_ERROR_TEXT);
        }
        if (data) {
          seenIds.add(data.id);
          if (update_library) {
            resolved.push({
              id: data.id,
              pattern: d.pattern as string,
              zh: d.zh as string,
              detail: d,
              action: "overwrite",
            });
            updated++;
          } else {
            resolved.push({
              id: data.id,
              pattern: data.pattern,
              zh: data.zh,
              detail: data.detail as Record<string, unknown>,
              action: "existing",
            });
          }
          fromLibrary++;
        } else {
          seenIds.add(pid);
          resolved.push({
            id: pid,
            pattern: d.pattern as string,
            zh: d.zh as string,
            detail: d,
            action: "new",
          });
          savedNew++;
        }
      }

      // 收件匣 2000 筆上限：先算，寫庫之前擋下來。
      // DEPLOY-5 §3: already_in_app is only reported when a snapshot exists.
      const alreadyInApp = await countAlreadyInApp(
        db,
        codeHash,
        resolved.map((r) => r.id),
      );
      const { count, error: countErr } = await db
        .from("ios_inbox")
        .select("*", { count: "exact", head: true })
        .eq("code_hash", codeHash);
      if (countErr) {
        console.error("count inbox failed");
        return toolError(INBOX_WRITE_ERROR_TEXT);
      }
      if ((count ?? 0) + resolved.length > INBOX_CAP) {
        return toolError("收件匣已滿（2000 筆），請先打開 EnRecall App 匯入。");
      }

      // 寫句型庫：新句型 insert，舊的 uses + 1（覆蓋時也換內容）。
      for (const r of resolved) {
        if (r.action === "new") {
          const { error: insErr } = await db.from("ios_patterns").insert({
            id: r.id,
            key: keyForAnchors((r.detail.anchors as string[]) ?? []),
            pattern: r.pattern,
            zh: r.zh,
            detail: r.detail,
          });
          if (insErr) {
            console.error("pattern insert failed");
            return toolError(PATTERN_WRITE_ERROR_TEXT);
          }
        } else if (r.action === "overwrite") {
          const { data: cur, error: curErr } = await db
            .from("ios_patterns")
            .select("uses")
            .eq("id", r.id)
            .maybeSingle();
          if (curErr || !cur) {
            console.error("pattern read for update failed");
            return toolError(PATTERN_WRITE_ERROR_TEXT);
          }
          const { error: upErr } = await db
            .from("ios_patterns")
            .update({
              pattern: r.pattern,
              zh: r.zh,
              detail: r.detail,
              uses: (cur.uses as number) + 1,
              updated_at: new Date().toISOString(),
            })
            .eq("id", r.id);
          if (upErr) {
            console.error("pattern update failed");
            return toolError(PATTERN_WRITE_ERROR_TEXT);
          }
        } else {
          const { data: cur, error: curErr } = await db
            .from("ios_patterns")
            .select("uses")
            .eq("id", r.id)
            .maybeSingle();
          if (curErr || !cur) {
            console.error("pattern read for update failed");
            return toolError(PATTERN_WRITE_ERROR_TEXT);
          }
          const { error: upErr } = await db
            .from("ios_patterns")
            .update({ uses: (cur.uses as number) + 1 })
            .eq("id", r.id);
          if (upErr) {
            console.error("pattern uses update failed");
            return toolError(PATTERN_WRITE_ERROR_TEXT);
          }
        }
      }

      // 寫收件匣 kind='pattern'。
      const rows = resolved.map((r) => {
        const examples = Array.isArray(r.detail.examples)
          ? (r.detail.examples as { en?: unknown; zh?: unknown }[])
          : [];
        const first = examples[0] ?? {};
        return {
          code_hash: codeHash,
          deck_name: cleanDeck,
          kind: "pattern",
          word: r.pattern,
          pos:
            typeof r.detail.level === "string" ? r.detail.level : null,
          zh: r.zh,
          example: typeof first.en === "string" ? first.en : null,
          example_zh: typeof first.zh === "string" ? first.zh : null,
          source: "library",
          library_word_id: r.id,
          detail: r.detail,
        };
      });
      if (rows.length > 0) {
        const { error: insErr } = await db.from("ios_inbox").insert(rows);
        if (insErr) {
          console.error("insert inbox failed");
          return toolError(INBOX_WRITE_ERROR_TEXT);
        }
      }
      const added = rows.length;
      const result = {
        deck: cleanDeck,
        added,
        from_library: fromLibrary,
        saved_new: savedNew,
        updated,
        ...(alreadyInApp !== undefined
          ? { already_in_app: alreadyInApp }
          : {}),
        rejected,
        message: `已送出 ${added} 個句型，請打開 EnRecall App 匯入。`,
      };
      return jsonResult(result);
    },
  );

  server.registerTool(
    "list_patterns",
    {
      description: "看句型庫裡存了哪些句型，最近更新的在前。",
      inputSchema: z.object({
        query: z
          .string()
          .optional()
          .describe("選填，比對 pattern／zh／key"),
        limit: z.number().int().min(1).max(100).default(30),
      }),
      outputSchema: listPatternsOutputSchema,
      annotations: { readOnlyHint: true },
    },
    async ({ query, limit }) => {
      if (!pairing.valid) return pairingError(pairing);
      const { data, error } = await db
        .from("ios_patterns")
        .select("id, key, pattern, zh, detail, uses, updated_at")
        .order("updated_at", { ascending: false });
      if (error) {
        console.error("patterns list failed");
        return toolError(PATTERN_READ_ERROR_TEXT);
      }
      const q = typeof query === "string" ? query.trim().toLowerCase() : "";
      const all = (data ?? []) as {
        id: string;
        key: string;
        pattern: string;
        zh: string;
        detail: Record<string, unknown>;
        uses: number;
        updated_at: string;
      }[];
      const filtered =
        q === ""
          ? all
          : all.filter(
              (r) =>
                r.pattern.toLowerCase().includes(q) ||
                r.zh.includes(q) ||
                r.key.toLowerCase().includes(q),
            );
      const patterns = filtered.slice(0, limit).map((r) => ({
        id: r.id,
        pattern: r.pattern,
        zh: r.zh,
        level:
          typeof r.detail.level === "string" ? r.detail.level : null,
        uses: r.uses,
        updated_at: r.updated_at,
      }));
      return jsonResult({ total: filtered.length, patterns });
    },
  );

  server.registerTool(
    "read_docs",
    {
      description:
        "讀文件：pdf-handout（講義 PDF 製作）或 pattern-guide（句型格式與整理規則）。",
      inputSchema: z.object({
        name: z.string().describe("文件名稱，例如 pdf-handout、pattern-guide"),
      }),
      annotations: { readOnlyHint: true },
    },
    async ({ name }) => {
      if (!pairing.valid) return pairingError(pairing);
      if (name === "pdf-handout") {
        return {
          content: [{ type: "text" as const, text: PDF_HANDOUT }],
        };
      }
      if (name === "pattern-guide") {
        return {
          content: [{ type: "text" as const, text: PATTERN_GUIDE }],
        };
      }
      const result = { available: ["pdf-handout", "pattern-guide"] };
      return {
        content: [{ type: "text" as const, text: JSON.stringify(result) }],
      };
    },
  );

  return server;
}
