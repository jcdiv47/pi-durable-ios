// Values for a spec's bindings (Render/SurfaceData.swift): native sources the platform read (`health.stepsToday` →
// 6012) and the agent's `$doc` values. A missing value renders as a placeholder, never as an error.

import { formatDate, parseDate, startOfDay } from "./dates";
import { asArray, asBool, asNumber, asObject, asString, display, element, field, type Json, type JsonObject } from "./json";
import { isDoc, parseBinding } from "./sources";

export type SurfaceData = {
	native: Record<string, Json>;
	doc: Record<string, Json>;
	/** The entry's time; `$time.now` and countdowns use it. */
	now: Date;
};

export const surfaceData = (data: Partial<SurfaceData> = {}): SurfaceData => ({ native: data.native ?? {}, doc: data.doc ?? {}, now: data.now ?? new Date() });

/** A literal as is; a binding looked up (and walked into, for `$calendar.next.title`); undefined when missing. */
export function resolve(data: SurfaceData, value: Json | undefined): Json | undefined {
	if (value === undefined) return undefined;
	const binding = typeof value === "string" ? parseBinding(value) : undefined;
	if (binding === undefined) return value;
	let current: Json | undefined;
	if (isDoc(binding)) current = data.doc[binding.source.slice(4)];
	else if (binding.source === "time.now") current = formatDate(data.now);
	else if (binding.source === "time.endOfDay") current = formatDate(new Date(startOfDay(data.now).getTime() + 86_400_000));
	else current = data.native[binding.source];
	for (const key of binding.path) current = field(current, key) ?? field(element(current, 0), key);
	return current === null ? undefined : current;
}

export const resolveNumber = (data: SurfaceData, value: Json | undefined): number | undefined => asNumber(resolve(data, value));

export function resolveText(data: SurfaceData, value: Json | undefined): string | undefined {
	const resolved = resolve(data, value);
	if (resolved === undefined) return undefined;
	if (typeof resolved === "number") return formatNumber(resolved);
	const text = display(resolved);
	return text === "" ? undefined : text;
}

export function resolveDate(data: SurfaceData, value: Json | undefined): Date | undefined {
	const text = asString(resolve(data, value));
	return text === undefined ? undefined : parseDate(text);
}

export const resolveBool = (data: SurfaceData, value: Json | undefined): boolean | undefined => asBool(resolve(data, value));

export function resolveSeries(data: SurfaceData, value: Json | undefined): { values: number[]; labels: string[] } {
	const resolved = resolve(data, value);
	if (resolved === undefined) return { values: [], labels: [] };
	const values = (asArray(resolved) ?? asArray(field(resolved, "values")) ?? []).map(asNumber).filter((n): n is number => n !== undefined);
	const labels = (asArray(field(resolved, "labels")) ?? []).map(asString).filter((s): s is string => s !== undefined);
	return { values, labels };
}

export type SurfaceItem = {
	title: string;
	subtitle?: string;
	date?: Date;
	end?: Date;
	done: boolean;
	symbol?: string;
	/** The native item behind it, for actions: a reminder's identifier. */
	nativeId?: string;
	/** Where the item sits in its source list, counting items without a title: a checklist toggle names it. */
	position: number;
};

export function resolveItems(data: SurfaceData, value: Json | undefined): SurfaceItem[] {
	const resolved = resolve(data, value);
	if (resolved === undefined) return [];
	const list: Json[] = asArray(resolved) ?? (asObject(resolved) !== undefined ? [resolved] : []);
	const items: SurfaceItem[] = [];
	list.forEach((item, position) => {
		const titleValue = field(item, "title");
		const title = titleValue === undefined ? "" : display(titleValue);
		if (title === "") return;
		const date = asString(field(item, "date"));
		const end = asString(field(item, "end"));
		items.push({
			title,
			subtitle: asString(field(item, "subtitle")),
			date: date === undefined ? undefined : parseDate(date),
			end: end === undefined ? undefined : parseDate(end),
			done: asBool(field(item, "done")) ?? false,
			symbol: asString(field(item, "symbol")),
			nativeId: asString(field(item, "id")),
			position,
		});
	});
	return items;
}

/** An item as native sources write it (`SurfaceItem.json`). */
export function itemJson(item: SurfaceItem): JsonObject {
	const json: JsonObject = { title: item.title, done: item.done };
	if (item.subtitle !== undefined) json.subtitle = item.subtitle;
	if (item.date !== undefined) json.date = formatDate(item.date);
	if (item.end !== undefined) json.end = formatDate(item.end);
	if (item.symbol !== undefined) json.symbol = item.symbol;
	if (item.nativeId !== undefined) json.id = item.nativeId;
	return json;
}

const group = (digits: string) => digits.replace(/\B(?=(\d{3})+(?!\d))/g, ",");

/** 6012 → "6,012"; 7.25 → "7.3"; 12500 stays exact (widgets have room for it). */
export function formatNumber(value: number): string {
	if (!Number.isFinite(value)) return String(value);
	if (Math.round(value) === value && Math.abs(value) < 1e12) return (value < 0 ? "-" : "") + group(String(Math.abs(value)));
	const tenths = Math.round(Math.abs(value) * 10);
	const whole = Math.floor(tenths / 10);
	const fraction = tenths % 10;
	return (value < 0 && tenths > 0 ? "-" : "") + group(String(whole)) + (fraction === 0 ? "" : `.${fraction}`);
}
