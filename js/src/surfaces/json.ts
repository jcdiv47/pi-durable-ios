// JSON as PiUI's `JSONValue` reads it (Packages/PiUI/Sources/PiUI/Schema/JSONValue.swift): the same lenient
// accessors, so the validator and the renderer accept exactly what Swift accepts.

export type Json = null | boolean | number | string | Json[] | { [key: string]: Json };
export type JsonObject = { [key: string]: Json };

export const isObject = (value: unknown): value is JsonObject => typeof value === "object" && value !== null && !Array.isArray(value);

export const asString = (value: Json | undefined): string | undefined => (typeof value === "string" ? value : undefined);

export const asArray = (value: Json | undefined): Json[] | undefined => (Array.isArray(value) ? value : undefined);

export const asObject = (value: Json | undefined): JsonObject | undefined => (isObject(value) ? value : undefined);

export const asBool = (value: Json | undefined): boolean | undefined => (typeof value === "boolean" ? value : undefined);

/** A number, or a numeric string: models often quote numbers (Swift's `Double(String)`, trimmed of spaces). */
export function asNumber(value: Json | undefined): number | undefined {
	if (typeof value === "number") return value;
	if (typeof value !== "string") return undefined;
	const text = value.replace(/^[ \t]+|[ \t]+$/g, "");
	if (/^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/.test(text)) return Number(text);
	if (/^[+-]?(inf|infinity)$/i.test(text)) return text.startsWith("-") ? -Infinity : Infinity;
	if (/^[+-]?nan$/i.test(text)) return Number.NaN;
	return undefined;
}

/** `value[key]` of an object, `undefined` otherwise. */
export const field = (value: Json | undefined, key: string): Json | undefined => (isObject(value) ? value[key] : undefined);

/** `value[index]` of an array, `undefined` otherwise. */
export const element = (value: Json | undefined, index: number): Json | undefined =>
	Array.isArray(value) && index >= 0 && index < value.length ? value[index] : undefined;

/** The JSON type name, for error messages. */
export function typeName(value: Json): string {
	if (value === null) return "null";
	if (typeof value === "boolean") return "a boolean";
	if (typeof value === "number") return "a number";
	if (typeof value === "string") return "a string";
	if (Array.isArray(value)) return "an array";
	return "an object";
}

/** Whole numbers without a trailing `.0`, others with one decimal (`JSONValue.format`). */
export function formatPlain(value: number): string {
	if (Math.round(value) === value && Math.abs(value) < 1e15) return String(value);
	return value.toFixed(1);
}

/** Short readable text: strings unquoted, whole numbers without a trailing `.0`. */
export function display(value: Json): string {
	if (value === null) return "";
	if (typeof value === "boolean") return String(value);
	if (typeof value === "number") return formatPlain(value);
	if (typeof value === "string") return value;
	if (Array.isArray(value)) return value.map(display).join(", ");
	return jsonText(value);
}

/** Compact JSON with sorted keys, as `JSONValue.jsonText` writes it. */
export function jsonText(value: Json): string {
	if (Array.isArray(value)) return `[${value.map(jsonText).join(",")}]`;
	if (isObject(value)) {
		return `{${Object.keys(value)
			.sort()
			.map((key) => `${JSON.stringify(key)}:${jsonText(value[key]!)}`)
			.join(",")}}`;
	}
	return JSON.stringify(value);
}

/** Arguments as Swift receives them through `hostCall`: JSON text, so `undefined` keys are gone. */
export function normalize(value: unknown): Json {
	if (value === undefined) return null;
	return JSON.parse(JSON.stringify(value)) as Json;
}

/** Swift counts characters (grapheme clusters); code points are the closest JavaScript has everywhere. */
export const characterCount = (text: string): number => [...text].length;
