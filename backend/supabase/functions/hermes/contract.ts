// Single source for tool discovery and validation. Both transports use these
// same bounded, flat JSON objects. No caller supplies a table, filter or RPC.
import type { EnvGet } from "../_shared/env.ts";
import type { Rest } from "../_shared/rest.ts";

export type Scope =
  | "catalog.read"
  | "drafts.write"
  | "media.upload"
  | "media.preview"
  | "catalog.edit"
  | "review.write"
  | "catalog.publish"
  | "content.delete"
  | "analytics.read"
  | "users.read"
  | "premium.write"
  | "team.manage";

export interface Agent {
  id: string;
  name: string;
  expires_at: string;
  scopes: Scope[];
}
export interface Dependencies {
  rest: Rest;
  env: EnvGet;
  fetchFn?: typeof fetch;
  now?: () => Date;
}
export interface Context extends Dependencies {
  agent: Agent;
  now: () => Date;
}
export type Row = Record<string, unknown>;
export interface Field {
  type: string | string[];
  description?: string;
  enum?: string[];
  format?: "date" | "date-time" | "uuid" | "uri";
  pattern?: string;
  maxLength?: number;
  minimum?: number;
  maximum?: number;
  items?: Field;
  uniqueItems?: boolean;
  minItems?: number;
  maxItems?: number;
}
export interface Tool {
  name: string;
  description: string;
  inputSchema: { type: "object"; properties: Record<string, Field>; required: string[]; additionalProperties: false };
  annotations: { readOnlyHint: boolean; destructiveHint: boolean; openWorldHint: boolean };
  scope: Scope | null;
  run: (ctx: Context, input: Row) => unknown;
}

export function tool(
  name: string,
  scope: Scope | null,
  description: string,
  properties: Record<string, Field>,
  required: string[],
  run: Tool["run"],
  effect: "read" | "write" | "destructive" = "read",
): Tool {
  return {
    name,
    scope,
    description,
    inputSchema: { type: "object", properties, required, additionalProperties: false },
    annotations: { readOnlyHint: effect === "read", destructiveHint: effect === "destructive", openWorldHint: false },
    run,
  };
}
export const text = (maxLength = 256, description?: string): Field => ({ type: "string", maxLength, description });
export const integer = (minimum = 0, maximum = 2147483647): Field => ({ type: "integer", minimum, maximum });
export const oneOf = (...values: string[]): Field => ({ type: "string", enum: values });
export const flag: Field = { type: "boolean" };
export const id: Field = { type: "string", pattern: "^[a-zA-Z0-9_-]{1,100}$" };
export const ids: Field = { type: "array", items: id, minItems: 1, maxItems: 1000, uniqueItems: true };
export const uuid: Field = { type: "string", format: "uuid" };
export const timestamp: Field = {
  type: "string",
  format: "date-time",
  description: "ISO 8601 including Z or a timezone offset such as +05:30.",
};
export const pagination = { limit: integer(1, 100), offset: integer(0, 1000000) };
export const confirmation: Field = { ...id, description: "Repeat the exact target ID to confirm permanent removal." };
export const kind = oneOf("episode", "short");

export class ApiError extends Error {
  constructor(public status: number, public code: string, detail?: string) {
    super(detail ?? code);
  }
}
export function requireScope(agent: Agent, scope: Scope | null) {
  if (scope && !agent.scopes.includes(scope)) throw new ApiError(403, "forbidden", "Requires " + scope);
}
export function record(v: unknown): v is Row {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}
export function invalid(detail: string): never {
  throw new ApiError(400, "invalid_input", detail);
}

function validFormat(value: string, format: Field["format"]) {
  if (format === "uuid") return /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(value);
  if (format === "uri") {
    if (value === "") return true; // explicitly clear optional metadata
    try {
      const url = new URL(value);
      return url.protocol === "https:" && !url.username && !url.password && value.startsWith("https://");
    } catch {
      return false;
    }
  }
  const day = value.slice(0, 10);
  if (
    !/^\d{4}-\d\d-\d\d$/.test(day) || !Number.isFinite(Date.parse(day)) ||
    new Date(day).toISOString().slice(0, 10) !== day
  ) return false;
  if (format === "date") return value === day;
  return /^\d{4}-\d\d-\d\dT(?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d(?:\.\d+)?)?(?:Z|[+-]\d\d:\d\d)$/.test(value) &&
    Number.isFinite(Date.parse(value));
}

function check(field: Field, value: unknown, name: string) {
  const types = Array.isArray(field.type) ? field.type : [field.type];
  if (value === null && types.includes("null")) return;
  if (typeof value === "string" && types.includes("string")) {
    if (
      value.includes("\0") || value.length > (field.maxLength ?? 4096) ||
      (field.pattern && !new RegExp(field.pattern).test(value)) || (field.enum && !field.enum.includes(value)) ||
      (field.format && !validFormat(value, field.format))
    ) invalid("Invalid " + name + (field.format ? " (" + field.format + ")" : ""));
    return;
  }
  if (
    typeof value === "number" && Number.isFinite(value) &&
    (types.includes("number") || (types.includes("integer") && Number.isSafeInteger(value))) &&
    value >= (field.minimum ?? -Infinity) && value <= (field.maximum ?? Infinity)
  ) return;
  if (typeof value === "boolean" && types.includes("boolean")) return;
  if (
    Array.isArray(value) && types.includes("array") && field.items && value.length >= (field.minItems ?? 0) &&
    value.length <= (field.maxItems ?? 100) && (!field.uniqueItems || new Set(value).size === value.length)
  ) {
    for (const item of value) check(field.items, item, name + "[]");
    return;
  }
  invalid("Invalid " + name);
}
export function validate(tool: Tool, input: unknown): asserts input is Row {
  if (!record(input)) invalid("Expected an object");
  const { required, properties } = tool.inputSchema;
  for (const key of required) if (!Object.hasOwn(input, key)) invalid("Missing " + key);
  for (const [key, value] of Object.entries(input)) {
    if (!Object.hasOwn(properties, key)) invalid("Unknown field " + key.slice(0, 64));
    check(properties[key], value, key);
  }
}

export async function list(rest: Rest, table: string, query: string, input: Row) {
  const { limit = 25, offset = 0 } = input as { limit?: number; offset?: number };
  const rows = await rest.select<Row>(table, `${query}&limit=${limit + 1}&offset=${offset}`);
  return { items: rows.slice(0, limit), next_offset: rows.length > limit ? offset + limit : null };
}
export function first<T>(rows: T[]): T {
  if (!rows.length) throw new ApiError(404, "not_found");
  return rows[0];
}
export function changed<T>(rows: T[]): T {
  if (!rows.length) {
    throw new ApiError(
      409,
      "conflict",
      "The row was removed, changed or is no longer editable. Refresh before retrying.",
    );
  }
  return rows[0];
}
