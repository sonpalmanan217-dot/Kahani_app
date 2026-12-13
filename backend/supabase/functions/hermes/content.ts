import { boolEnv } from "../_shared/env.ts";
import { pgrstValue } from "../_shared/rest.ts";
import {
  ApiError,
  changed,
  confirmation,
  type Context,
  type Field,
  first,
  flag,
  id,
  ids,
  integer,
  invalid,
  kind,
  list,
  oneOf,
  pagination,
  type Row,
  type Scope,
  text,
  timestamp,
  type Tool,
  tool,
} from "./contract.ts";

const status = oneOf("pending_review", "published", "rejected");
const title = {
  title: { ...text(256), pattern: "\\S", description: "Hindi title or primary title." },
  title_en: text(),
};
const url: Field = { ...text(2048, "HTTPS URL. Empty string clears the field."), format: "uri" };
const tags: Field = { type: "array", items: text(80), maxItems: 40 };
const media = {
  ...title,
  poster_url: url,
  video_url: { ...url, description: "Legacy public HTTPS playback only. Prefer request_upload for protected video." },
  duration_sec: integer(),
  publish_at: timestamp,
  featured: flag,
};
const genres = { ...title, art: url, sort_order: integer() };
const series = {
  ...title,
  genre: id,
  description: text(5000),
  description_en: text(5000),
  poster_url: url,
  trailer_url: url,
  total_episodes: integer(),
  app_only: flag,
  new_ep_daily: flag,
  tags,
  sort_order: integer(),
  exclusive: flag,
  hidden: flag,
};
const episodes: Record<string, Field> = {
  ...media,
  series_id: id,
  episode_number: integer(1),
  summary: text(5000),
  summary_en: text(5000),
  cliffhanger: text(1000),
  cliffhanger_en: text(1000),
  app_code: { type: ["string", "null"], pattern: "^K[0-9]{2,5}$" },
  part_label: text(),
  part_label_en: text(),
  access: {
    ...oneOf("free", "ad", "premium"),
    description: "Defaults to free for parts 1–2 and ad for later parts. premium only in an exclusive series " +
      "(Android has no Premium: a Premium-only part elsewhere would be a hole in the story there).",
  },
  clip_url: url,
  aspect_ratio: { type: "number", minimum: 0.3, maximum: 3 },
  tags,
  todays_pick_date: {
    type: ["string", "null"],
    format: "date",
    description: "YYYY-MM-DD, India time. Null clears it.",
  },
  instagram_part2: flag,
};
const shorts: Record<string, Field> = {
  ...media,
  series_id: id,
  episode_id: { ...id, type: ["string", "null"] },
  caption: text(5000),
  caption_en: text(5000),
};

interface Entity {
  name: string;
  table: string;
  fields: Record<string, Field>;
  required: string[];
  order: string;
  draft: boolean;
}
const entities: Entity[] = [
  { name: "genre", table: "genres", fields: genres, required: [], order: "sort_order,id", draft: false },
  { name: "series", table: "series", fields: series, required: ["genre"], order: "sort_order,id", draft: false },
  {
    name: "episode",
    table: "episodes",
    fields: episodes,
    required: ["series_id", "episode_number"],
    order: "publish_at.desc,id",
    draft: true,
  },
  { name: "short", table: "shorts", fields: shorts, required: ["series_id"], order: "publish_at.desc,id", draft: true },
];

const statuses = { status, series_id: id };
function listQuery(e: Entity, args: Row) {
  const order = e.table === "episodes" && args.series_id ? "episode_number,id" : e.order;
  const filters = ["select=*", "order=" + order];
  for (const key of ["series_id", "status", "genre", "app_code"]) {
    if (args[key] !== undefined) filters.push(key + "=eq." + pgrstValue(String(args[key])));
  }
  if (args.search) {
    const query = String(args.search).trim();
    if (!query || /[(),%*"\\]/.test(query)) invalid("Use a plain search term");
    const term = encodeURIComponent(query.replaceAll("_", "\\_"));
    filters.push(`or=(title.ilike.*${term}*,title_en.ilike.*${term}*,id.ilike.*${term}*)`);
  }
  return filters.join("&");
}

// The UI treats K048 and K48 as the same code. Look up just those
// representations. The database still enforces uniqueness on concurrent saves.
async function codeOwner(ctx: Context, code: string) {
  const digits = String(Number(code.slice(1)));
  const variants = [];
  for (let n = Math.max(2, digits.length); n <= 5; n++) variants.push("K" + digits.padStart(n, "0"));
  return (await ctx.rest.select<Row>(
    "episodes",
    "select=id,app_code&app_code=in.(" + variants.join(",") + ")&limit=1",
  ))[0];
}

async function checkLinks(ctx: Context, entity: Entity, row: Row) {
  if (entity.table === "episodes" && row.app_code) {
    const owner = await codeOwner(ctx, String(row.app_code));
    if (owner && owner.id !== row.id) throw new ApiError(409, "code_taken");
    if (!String(row.part_label || "").trim() && !String(row.part_label_en || "").trim()) {
      invalid("Include a part label with an app code");
    }
  }
  if (entity.table === "shorts" && row.episode_id) {
    const matches = await ctx.rest.select(
      "episodes",
      `select=id&id=eq.${row.episode_id}&series_id=eq.${row.series_id}`,
    );
    if (!matches.length) invalid("Episode must belong to this series");
  }
}

/**
 * Premium-only parts live only in Exclusive series (Android v1 has no Premium, and the
 * server never opens a Premium part with an ad). PREMIUM_PARTS_ALLOWED=true lifts this
 * once every platform sells Premium. Checked only when a part becomes Premium-only in a
 * series (created so, access changed to premium, or a Premium row moved to another series),
 * like the database trigger check_premium_placement: an older Premium row can still be edited.
 */
async function checkPremiumPlacement(ctx: Context, access: unknown, seriesId: unknown) {
  if (access !== "premium" || boolEnv(ctx.env, "PREMIUM_PARTS_ALLOWED", false)) return;
  const [s] = await ctx.rest.select<{ exclusive?: boolean }>(
    "series",
    "select=exclusive&id=eq." + pgrstValue(String(seriesId ?? "")),
  );
  if (s?.exclusive !== true) {
    invalid("Premium-only parts belong in an exclusive series. Use access 'ad' here (Android has no Premium).");
  }
}

function operations(e: Entity): Tool[] {
  const { name, table, fields, draft } = e;
  const writer: Scope = draft ? "drafts.write" : "catalog.edit";
  const filters: Record<string, Field> = { ...pagination, search: text(100) };
  if (draft) Object.assign(filters, statuses);
  if (table === "series") filters.genre = id;
  if (table === "episodes") filters.app_code = { type: "string", pattern: "^K[0-9]{2,5}$" };
  return [
    tool(
      "list_" + table,
      "catalog.read",
      `List ${table} in pages. Use next_offset for the next page.`,
      filters,
      [],
      (ctx, a) => list(ctx.rest, table, listQuery(e, a), a),
    ),
    tool(
      "get_" + name,
      "catalog.read",
      `Read a ${name}, including its current updated_at version.`,
      { id },
      ["id"],
      async (ctx, a) => first(await ctx.rest.select(table, "select=*&id=eq." + a.id)),
    ),
    tool(
      "create_" + name,
      writer,
      `Create a ${name}. ` +
        (draft ? "Starts pending review. Save before uploading a video." : "This can affect the public catalog."),
      { id, ...fields },
      ["id", "title", ...e.required],
      async (ctx, a) => {
        await checkLinks(ctx, e, a);
        if (table === "episodes") await checkPremiumPlacement(ctx, a.access, a.series_id);
        const row: Row = draft ? { ...a, source: "hermes", status: "pending_review" } : a;
        if (table === "episodes" && !row.access) row.access = Number(row.episode_number) <= 2 ? "free" : "ad";
        return first(await ctx.rest.insert(table, row));
      },
      "write",
    ),
    tool(
      "update_" + name,
      writer,
      `Patch only supplied ${name} fields. Send expected_updated_at from get_${name} to reject stale edits.` +
        (draft ? " Pending drafts only unless review.write is also granted." : ""),
      { id, ...fields, expected_updated_at: timestamp },
      ["id"],
      async (ctx, a) => {
        const { id, expected_updated_at, ...values } = a;
        if (!Object.keys(values).length) invalid("Provide fields to update");
        const pendingOnly = draft && !ctx.agent.scopes.includes("review.write");
        let filter = "id=eq." + id;
        if (pendingOnly) filter += "&status=eq.pending_review";
        const before = first(await ctx.rest.select<Row>(table, "select=*&" + filter));
        await checkLinks(ctx, e, { ...before, ...values });
        if (table === "episodes") {
          const access = values.access ?? before.access;
          const seriesId = values.series_id ?? before.series_id;
          if (access === "premium" && (before.access !== "premium" || seriesId !== before.series_id)) {
            await checkPremiumPlacement(ctx, access, seriesId);
          }
        }
        // The same conditional PATCH enforces both the permission and version
        // if an editor approves or edits between the read and the write.
        filter += "&updated_at=eq." + encodeURIComponent(String(expected_updated_at ?? before.updated_at));
        return changed(await ctx.rest.mutate(table, filter, values));
      },
      "write",
    ),
    tool(
      "delete_" + name,
      "content.delete",
      `Permanently delete a ${name}. ` +
        (table === "series" ? "Also deletes its episodes and shorts. " : "") + "Repeat id in confirm_id.",
      { id, confirm_id: confirmation, expected_updated_at: timestamp },
      ["id", "confirm_id"],
      async (ctx, a) => {
        if (a.confirm_id !== a.id) invalid("confirm_id must match id");
        let filter = "id=eq." + a.id;
        if (a.expected_updated_at) filter += "&updated_at=eq." + encodeURIComponent(String(a.expected_updated_at));
        changed(await ctx.rest.mutate(table, filter, null));
        return { deleted: a.id };
      },
      "destructive",
    ),
  ];
}

export const contentTools: Tool[] = [
  ...entities.flatMap(operations),
  tool(
    "reorder_genres",
    "catalog.edit",
    "Set genre order atomically. Supply every genre ID once.",
    { ids },
    ["ids"],
    (ctx, a) => ctx.rest.rpc("admin_reorder", { p_ids: a.ids, p_series_id: null }),
    "write",
  ),
  tool(
    "renumber_episodes",
    "review.write",
    "Number all episodes of one series from 1 in the requested order. Supply every episode ID once.",
    { series_id: id, ids },
    ["series_id", "ids"],
    (ctx, a) => ctx.rest.rpc("admin_reorder", { p_ids: a.ids, p_series_id: a.series_id }),
    "write",
  ),
  tool(
    "review_content",
    "review.write",
    "Approve, reject or return a batch of episodes or shorts to review. Published items are visible after publish_at and catalog refresh.",
    { kind, ids, status },
    ["kind", "ids", "status"],
    (ctx, a) => ctx.rest.rpc("admin_review", { p_kind: a.kind, p_ids: a.ids, p_status: a.status }),
    "destructive",
  ),
  tool(
    "check_app_code",
    "catalog.read",
    "Check an Instagram K-code or omit app_code for a suggested new code. Suggestions are not reservations.",
    { app_code: { type: "string", pattern: "^K[0-9]{2,5}$" } },
    [],
    async (ctx, a) => {
      if (a.app_code) {
        const owner = await codeOwner(ctx, String(a.app_code));
        return { app_code: a.app_code, available: !owner, episode_id: owner?.id ?? null };
      }
      const codes = await ctx.rest.selectAll<{ app_code: string }>(
        "episodes",
        "select=id,app_code&app_code=not.is.null&order=id",
      );
      const used = new Set(codes.map((c) => Number(c.app_code.slice(1))));
      let next = 100;
      for (const n of used) if (n >= next) next = n + 1;
      if (next > 99999) next = 100;
      while (used.has(next) && next <= 99999) next++;
      if (next > 99999) throw new ApiError(409, "no_free_code");
      return { suggestion: "K" + next };
    },
  ),
];
