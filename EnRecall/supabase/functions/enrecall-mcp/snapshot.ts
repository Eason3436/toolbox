// Snapshot computation for EnRecall iOS v3 (DEPLOY-3.md §2–§3.1).
//
// Pure logic only — no Deno or npm imports — so it can be exercised with
// plain Node as well. All dates are converted to the snapshot's time_zone
// before being split into days.

export interface SnapshotDeck {
  id: string;
  name: string;
  kind?: string;
  mode?: string;
  level?: number;
  daily_new_limit?: number;
  total: number;
  new: number;
  learning?: number;
  review?: number;
  mastered: number;
}

export interface SnapshotCard {
  id: string;
  deck: string;
  /** All decks this card belongs to (DEPLOY-5 §2); absent on old snapshots. */
  decks?: string[];
  word: string;
  pos?: string;
  zh?: string;
  source?: string;
  state: string;
  due?: string | null;
  stability?: number | null;
  difficulty?: number | null;
  reps: number;
  lapses: number;
  last_review?: string | null;
}

export interface SnapshotLog {
  c: string;
  r: number;
  s: string;
  t: string;
  d?: number;
}

export interface SnapshotPayload {
  v: number;
  generated_at?: string;
  app_version?: string;
  time_zone?: string;
  daily_new_limit?: number;
  decks: SnapshotDeck[];
  cards: SnapshotCard[];
  logs: SnapshotLog[];
  /** All card ids in the App, including unlearned library words (DEPLOY-5 §2). */
  card_ids?: string[];
}

export interface SnapshotRow {
  payload: SnapshotPayload;
  updated_at: string;
}

const DEFAULT_TZ = "Asia/Taipei";

export function snapshotTz(payload: SnapshotPayload): string {
  return payload.time_zone ?? DEFAULT_TZ;
}

const fmtCache = new Map<string, Intl.DateTimeFormat>();

/** ISO timestamp -> YYYY-MM-DD in the given time zone. */
export function tzDate(iso: string, tz: string): string {
  let f = fmtCache.get(tz);
  if (!f) {
    f = new Intl.DateTimeFormat("en-CA", {
      timeZone: tz,
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
    });
    fmtCache.set(tz, f);
  }
  return f.format(new Date(iso));
}

export function todayInTz(tz: string, nowMs: number): string {
  return tzDate(new Date(nowMs).toISOString(), tz);
}

export function addDays(dateStr: string, n: number): string {
  const [y, m, d] = dateStr.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d + n)).toISOString().slice(0, 10);
}

export function dateRange(from: string, to: string): string[] {
  const out: string[] = [];
  let cur = from;
  while (cur <= to) {
    out.push(cur);
    cur = addDays(cur, 1);
  }
  return out;
}

/** FSRS-5 recall probability (§3.1). new cards have no R. */
export function recallR(card: SnapshotCard, nowMs: number): number | null {
  if (card.state === "new") return null;
  const s = card.stability;
  const lr = card.last_review;
  if (s == null || !lr) return null;
  const tDays = Math.max(0, (nowMs - Date.parse(lr)) / 86400000);
  return Math.pow(1 + (19 / 81) * (tDays / s), -0.5);
}

export function round2(x: number): number {
  return Math.round(x * 100) / 100;
}

export function roundRecall(r: number | null): number | null {
  return r == null ? null : round2(r);
}

/** Memory dots (§3.1): ceil(R*5), at least 1. No R -> "新字". */
export function memoryDots(r: number | null): string {
  if (r == null) return "新字";
  const n = Math.max(1, Math.min(5, Math.ceil(r * 5)));
  return "●".repeat(n) + "○".repeat(5 - n);
}

/** Accuracy: r >= 2 share, excluding s = new. null when nothing eligible. */
export function accuracyOf(logs: SnapshotLog[]): number | null {
  const eligible = logs.filter((l) => l.s !== "new");
  if (eligible.length === 0) return null;
  const ok = eligible.filter((l) => l.r >= 2).length;
  return round2(ok / eligible.length);
}

export function deckMaps(payload: SnapshotPayload): {
  byId: Map<string, SnapshotDeck>;
  byName: Map<string, SnapshotDeck>;
} {
  const byId = new Map<string, SnapshotDeck>();
  const byName = new Map<string, SnapshotDeck>();
  for (const d of payload.decks ?? []) {
    byId.set(d.id, d);
    byName.set(d.name, d);
  }
  return { byId, byName };
}

export function findDeck(
  payload: SnapshotPayload,
  nameOrId: string,
): SnapshotDeck | undefined {
  const { byId, byName } = deckMaps(payload);
  return byId.get(nameOrId) ?? byName.get(nameOrId);
}

/** All deck ids a card belongs to (DEPLOY-5 §2). Old snapshots lack `decks`. */
export function cardDecks(card: SnapshotCard): string[] {
  if (Array.isArray(card.decks) && card.decks.length > 0) return card.decks;
  return [card.deck];
}

/** A card's decks as display names, in snapshot order. */
export function cardDeckNames(
  payload: SnapshotPayload,
  card: SnapshotCard,
): string[] {
  const { byId } = deckMaps(payload);
  return cardDecks(card).map((id) => byId.get(id)?.name ?? id);
}

export function progressFor(card: SnapshotCard | undefined, nowMs: number): {
  recall: number | null;
  memory: string;
  lapses: number;
  state: string;
} {
  if (!card) return { recall: null, memory: "新字", lapses: 0, state: "new" };
  const r = recallR(card, nowMs);
  return {
    recall: roundRecall(r),
    memory: memoryDots(r),
    lapses: card.lapses,
    state: card.state,
  };
}

// ---------------------------------------------------------------- overview

export function computeOverview(snap: SnapshotRow, nowMs: number) {
  const payload = snap.payload;
  const tz = snapshotTz(payload);
  const today = todayInTz(tz, nowMs);
  const logs = payload.logs ?? [];
  const cards = payload.cards ?? [];
  const decks = payload.decks ?? [];

  const logDate = (l: SnapshotLog) => tzDate(l.t, tz);
  const todayLogs = logs.filter((l) => logDate(l) === today);
  const todayNew = new Set(
    todayLogs.filter((l) => l.s === "new").map((l) => l.c),
  ).size;

  const dueDate = (c: SnapshotCard) => (c.due ? tzDate(c.due, tz) : null);
  const dueCards = cards.filter((c) => c.state !== "new" && dueDate(c) !== null);
  const dueToday = dueCards.filter((c) => dueDate(c)! <= today).length;
  const dueTomorrow = dueCards.filter(
    (c) => dueDate(c)! === addDays(today, 1),
  ).length;
  const dueNext7 = dueCards.filter(
    (c) => dueDate(c)! <= addDays(today, 7),
  ).length;

  const activeDates = new Set(logs.map((l) => logDate(l)));
  let streak = 0;
  let d = activeDates.has(today) ? today : addDays(today, -1);
  while (activeDates.has(d)) {
    streak++;
    d = addDays(d, -1);
  }

  const from7 = addDays(today, -6);
  const last7Logs = logs.filter((l) => {
    const dt = logDate(l);
    return dt >= from7 && dt <= today;
  });
  const last7New = new Set(
    last7Logs.filter((l) => l.s === "new").map((l) => l.c),
  ).size;
  const last7Active = new Set(last7Logs.map((l) => logDate(l))).size;

  const deckOut = decks.map((dk) => ({
    name: dk.name,
    mode: dk.mode ?? "",
    total: dk.total,
    learned: dk.total - dk.new,
    mastered: dk.mastered,
    new_left: dk.new,
  }));

  return {
    snapshot_at: snap.updated_at,
    app_version: payload.app_version ?? "",
    today: {
      reviews: todayLogs.length,
      new_learned: todayNew,
      accuracy: accuracyOf(todayLogs),
      minutes_est: Math.round((todayLogs.length * 8) / 60),
    },
    due: { today: dueToday, tomorrow: dueTomorrow, next_7_days: dueNext7 },
    streak_days: streak,
    last_7_days: {
      reviews: last7Logs.length,
      new_learned: last7New,
      accuracy: accuracyOf(last7Logs),
      active_days: last7Active,
    },
    decks: deckOut,
    // Totals count distinct cards, not summed deck numbers: a card linked
    // into several decks (DEPLOY-5) must not be counted twice. For
    // single-deck snapshots this equals the summed deck numbers.
    totals: {
      learned: cards.filter((c) => c.state !== "new").length,
      mastered: cards.filter(
        (c) => c.state === "review" && (c.stability ?? 0) >= 21,
      ).length,
    },
  };
}

// ------------------------------------------------------------ analyze_learning

export function computeAnalyze(
  snap: SnapshotRow,
  nowMs: number,
  days: number,
  top: number,
  deckFilter?: string,
) {
  const payload = snap.payload;
  const tz = snapshotTz(payload);
  const today = todayInTz(tz, nowMs);
  const from = addDays(today, -(days - 1));
  const logs = payload.logs ?? [];
  const cards = payload.cards ?? [];

  const notes: string[] = [];
  let deckId: string | undefined;
  if (deckFilter) {
    const dk = findDeck(payload, deckFilter);
    if (!dk) {
      notes.push(`找不到牌組「${deckFilter}」`);
    } else {
      deckId = dk.id;
    }
  }

  const cardById = new Map(cards.map((c) => [c.id, c]));
  // One review counts into every deck the card belongs to (DEPLOY-5 §3).
  const logInDeck = (l: SnapshotLog) => {
    if (deckId === undefined) return true;
    const card = cardById.get(l.c);
    return card !== undefined && cardDecks(card).includes(deckId);
  };
  const logInRange = (l: SnapshotLog) => {
    const dt = tzDate(l.t, tz);
    return dt >= from && dt <= today;
  };
  const rangeLogs = logs.filter((l) => logInRange(l) && logInDeck(l));

  const daily = dateRange(from, today).map((date) => {
    const dayLogs = rangeLogs.filter((l) => tzDate(l.t, tz) === date);
    const newLearned = new Set(
      dayLogs.filter((l) => l.s === "new").map((l) => l.c),
    ).size;
    return {
      date,
      reviews: dayLogs.length,
      new_learned: newLearned,
      accuracy: accuracyOf(dayLogs),
    };
  });

  const ratings: Record<string, number> = { "1": 0, "2": 0, "3": 0, "4": 0 };
  for (const l of rangeLogs) {
    if (l.r >= 1 && l.r <= 4) ratings[String(l.r)]++;
  }

  const reviewLogs = rangeLogs.filter((l) => l.s === "review");
  const learningLogs = rangeLogs.filter(
    (l) => l.s === "learning" || l.s === "relearning",
  );
  const acc = {
    review: accuracyOf(reviewLogs),
    learning: accuracyOf(learningLogs),
  };

  const deckCards = deckId
    ? cards.filter((c) => cardDecks(c).includes(deckId))
    : cards;
  const withR = deckCards.map((c) => ({ card: c, r: recallR(c, nowMs) }));
  const mostForgotten = [...withR]
    .sort((a, b) => {
      if (b.card.lapses !== a.card.lapses) return b.card.lapses - a.card.lapses;
      return (a.r ?? 1) - (b.r ?? 1);
    })
    .slice(0, top)
    .map(({ card, r }) => ({
      id: card.id,
      word: card.word,
      zh: card.zh ?? "",
      lapses: card.lapses,
      recall: roundRecall(r),
      memory: memoryDots(r),
      decks: cardDeckNames(payload, card),
    }));
  const fading = withR
    .filter(
      ({ card, r }) => card.state === "review" && r != null && r < 0.9,
    )
    .sort((a, b) => (a.r ?? 1) - (b.r ?? 1))
    .slice(0, top)
    .map(({ card, r }) => ({
      id: card.id,
      word: card.word,
      zh: card.zh ?? "",
      recall: roundRecall(r),
      due: card.due ? tzDate(card.due, tz) : null,
      memory: memoryDots(r),
    }));

  const decksOut = (deckId
    ? decksOf(payload, deckId)
    : (payload.decks ?? [])
  ).map((dk) => {
    const dkLogs = rangeLogs.filter((l) => {
      const card = cardById.get(l.c);
      return card !== undefined && cardDecks(card).includes(dk.id);
    });
    const learnedInRange = new Set(
      dkLogs.filter((l) => l.s === "new").map((l) => l.c),
    ).size;
    return {
      name: dk.name,
      reviews: dkLogs.length,
      accuracy: accuracyOf(dkLogs),
      learned_in_range: learnedInRange,
    };
  });

  // Notes: facts only, no advice (§3.3).
  const missingDays = daily.filter((d) => d.reviews === 0).length;
  if (missingDays > 0) {
    notes.push(`這 ${days} 天有 ${missingDays} 天沒複習`);
  }
  const accDecks = decksOut.filter(
    (d) => d.accuracy != null && d.reviews >= 5,
  );
  if (accDecks.length >= 2) {
    const sorted = [...accDecks].sort((a, b) => a.accuracy! - b.accuracy!);
    const lowest = sorted[0];
    const others = sorted.slice(1);
    const othersMean =
      others.reduce((a, b) => a + b.accuracy!, 0) / others.length;
    const diffPct = Math.round((othersMean - lowest.accuracy!) * 100);
    if (diffPct >= 5) {
      notes.push(`${lowest.name} 的答對率比其他牌組低 ${diffPct}%`);
    }
  }
  const totalRatings = rangeLogs.length;
  const r1 = ratings["1"];
  if (totalRatings > 0 && r1 > 0) {
    notes.push(
      `評分「不會」（1 分）的比例是 ${Math.round((r1 / totalRatings) * 100)}%`,
    );
  }

  return {
    snapshot_at: snap.updated_at,
    range: { from, to: today, days },
    daily,
    ratings,
    accuracy: acc,
    most_forgotten: mostForgotten,
    fading,
    decks: decksOut,
    notes,
  };
}

function decksOf(
  payload: SnapshotPayload,
  deckId: string,
): SnapshotDeck[] {
  return (payload.decks ?? []).filter((d) => d.id === deckId);
}

// ---------------------------------------------------------------- list_words

export type ListState = "learning" | "review" | "mastered" | "all";
export type ListSort = "weakest" | "lapses" | "recent" | "due" | "alphabet";

export interface ListWordsOpts {
  deck?: string;
  state: ListState;
  sort: ListSort;
  min_lapses: number;
  reviewed_within_days?: number;
  limit: number;
}

export function computeListWords(
  snap: SnapshotRow,
  nowMs: number,
  opts: ListWordsOpts,
) {
  const payload = snap.payload;
  const { byId } = deckMaps(payload);
  let deckId: string | undefined;
  if (opts.deck) {
    const dk = findDeck(payload, opts.deck);
    if (dk) deckId = dk.id;
    else return { snapshot_at: snap.updated_at, total_matched: 0, words: [] };
  }

  const isMastered = (c: SnapshotCard) =>
    c.state === "review" && (c.stability ?? 0) >= 21;
  let filtered = (payload.cards ?? []).filter((c) => {
    // Deck filter matches any deck the card belongs to (DEPLOY-5 §3).
    if (deckId !== undefined && !cardDecks(c).includes(deckId)) return false;
    if (opts.state === "learning" && c.state !== "learning") return false;
    if (opts.state === "review" && c.state !== "review") return false;
    if (opts.state === "mastered" && !isMastered(c)) return false;
    if (c.lapses < opts.min_lapses) return false;
    if (opts.reviewed_within_days !== undefined) {
      if (!c.last_review) return false;
      const daysAgo = (nowMs - Date.parse(c.last_review)) / 86400000;
      if (daysAgo > opts.reviewed_within_days) return false;
    }
    return true;
  });

  const rOf = new Map<string, number | null>(
    filtered.map((c) => [c.id, recallR(c, nowMs)]),
  );
  const rVal = (c: SnapshotCard) => rOf.get(c.id) ?? null;
  const timeOf = (s?: string | null) => (s ? Date.parse(s) : null);
  filtered = [...filtered].sort((a, b) => {
    switch (opts.sort) {
      case "weakest": {
        const ra = rVal(a);
        const rb = rVal(b);
        if (ra == null && rb == null) return b.lapses - a.lapses;
        if (ra == null) return 1;
        if (rb == null) return -1;
        if (ra !== rb) return ra - rb;
        return b.lapses - a.lapses;
      }
      case "lapses": {
        if (b.lapses !== a.lapses) return b.lapses - a.lapses;
        const ra = rVal(a) ?? 1;
        const rb = rVal(b) ?? 1;
        return ra - rb;
      }
      case "recent": {
        const ta = timeOf(a.last_review);
        const tb = timeOf(b.last_review);
        if (ta == null && tb == null) return 0;
        if (ta == null) return 1;
        if (tb == null) return -1;
        return tb - ta;
      }
      case "due": {
        const ta = timeOf(a.due);
        const tb = timeOf(b.due);
        if (ta == null && tb == null) return 0;
        if (ta == null) return 1;
        if (tb == null) return -1;
        return ta - tb;
      }
      case "alphabet":
        return a.word.toLowerCase() < b.word.toLowerCase()
          ? -1
          : a.word.toLowerCase() > b.word.toLowerCase()
            ? 1
            : 0;
    }
  });

  const total = filtered.length;
  const words = filtered.slice(0, opts.limit).map((c) => {
    const r = rVal(c);
    return {
      id: c.id,
      word: c.word,
      pos: c.pos ?? "",
      zh: c.zh ?? "",
      deck: byId.get(c.deck)?.name ?? c.deck,
      decks: cardDeckNames(payload, c),
      state: c.state,
      recall: roundRecall(r),
      memory: memoryDots(r),
      lapses: c.lapses,
      reps: c.reps,
      due: c.due ?? null,
      last_review: c.last_review ?? null,
      source: c.source ?? "library",
    };
  });
  return { snapshot_at: snap.updated_at, total_matched: total, words };
}
