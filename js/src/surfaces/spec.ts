// A spec as the renderer reads it (Schema/SurfaceSpec.swift, Render/SurfaceActions.swift). Decoding is lenient:
// whatever the validator would reject is dropped or defaulted, so a published surface always draws something.

import { component, layouts } from "./catalog";
import { isFamily, slotLimit, type SurfaceFamily } from "./family";
import { asArray, asNumber, asObject, asString, display, element, field, type Json, type JsonObject } from "./json";
import { parseBinding } from "./sources";

export const schemaVersion = 1;

export type Slot = {
	component: string;
	/** Its props, without `c` and `families`. */
	props: JsonObject;
	/** Families this slot is limited to; undefined shows it in every family that supports the component. */
	families?: ReadonlySet<SurfaceFamily>;
	/** Its position in the spec's `slots`, which action IDs name. */
	index: number;
};

export type SurfaceSpec = {
	raw: Json;
	schema: number;
	title: string;
	/** `widget` or `card`. */
	surface: "widget" | "card";
	families: SurfaceFamily[];
	layout?: string;
	slots: Slot[];
	tint?: string;
	tapURL?: string;
	/** How often a widget re-reads native data. */
	refreshMinutes: number;
};

export function parseSpec(raw: Json): SurfaceSpec {
	const surface = asString(field(raw, "surface")) === "card" ? "card" : "widget";
	const families = (asArray(field(raw, "families")) ?? []).filter(isFamily).filter((f) => f !== "card");
	const layout = asString(field(raw, "layout"));
	const slots: Slot[] = [];
	(asArray(field(raw, "slots")) ?? []).forEach((value, index) => {
		const object = asObject(value);
		const name = asString(object?.c);
		if (object === undefined || name === undefined) return;
		const { c: _c, families: only, ...props } = object;
		const list = only === undefined ? undefined : asArray(only);
		slots.push({ component: name, props, families: list === undefined ? undefined : new Set(list.filter(isFamily)), index });
	});
	const schema = asNumber(field(raw, "schema"));
	const tapURL = asString(field(field(raw, "tapAction"), "url"));
	return {
		raw,
		schema: schema === undefined ? schemaVersion : Math.trunc(schema),
		title: asString(field(raw, "title")) ?? "Pi",
		surface,
		families: surface === "card" ? ["card"] : families,
		layout: layout !== undefined && layouts.includes(layout) ? layout : undefined,
		slots,
		tint: asString(field(raw, "tint")),
		tapURL: tapURL !== undefined && /^[A-Za-z][A-Za-z0-9+.-]*:/.test(tapURL) ? tapURL : undefined,
		refreshMinutes: refreshMinutes(asString(field(field(raw, "refresh"), "native"))) ?? 30,
	};
}

/** The slots a family shows: those meant for it whose component supports it, up to its slot limit. */
export function visibleSlots(spec: SurfaceSpec, family: SurfaceFamily): Slot[] {
	const fitting = spec.slots.filter(
		(slot) => (slot.families?.has(family) ?? true) && component(slot.component)?.families.has(family) === true,
	);
	const limit = slotLimit(family);
	return limit === undefined ? fitting : fitting.slice(0, limit);
}

/** `"15m"`, `"2h"`; at least 5 minutes (WidgetKit refreshes no faster anyway). */
export function refreshMinutes(text: string | undefined): number | undefined {
	if (text === undefined || text.length === 0) return undefined;
	const unit = text.slice(-1);
	const digits = text.slice(0, -1);
	if (!/^[+-]?\d+$/.test(digits)) return undefined;
	const count = Number(digits);
	if (!(count > 0)) return undefined;
	if (unit === "m") return Math.max(5, count);
	if (unit === "h") return count * 60;
	return undefined;
}

/** What a button or checklist row does when tapped (`SurfaceAction`). */
export type SurfaceAction =
	/** An `ActionRow` button with `prompt`: the prompt goes to the surface's conversation. */
	| { kind: "prompt"; title: string; prompt: string }
	/** An `ActionRow` button with `set`: stores `value` under the `$doc` key, no model run. */
	| { kind: "set"; key: string; value: Json }
	/** A `Checklist` row bound to a `$doc` list: flips `done` of the item at `index`. */
	| { kind: "toggle"; key: string; index: number }
	/** A `Checklist` row bound to `$reminders.*`: completes that reminder (iOS only). */
	| { kind: "completeReminder"; id: string };

/** `a<slot>.<button>` for an ActionRow button, `t<slot>.<item>` for a `$doc` checklist row, `r<slot>.<reminder ID>` for a reminder row. */
export const actionId = {
	button: (slot: number, button: number) => `a${slot}.${button}`,
	item: (slot: number, item: number) => `t${slot}.${item}`,
	reminder: (slot: number, reminder: string) => `r${slot}.${reminder}`,
};

/** `$reminders.open` → `reminders.open`; other bindings and literals → undefined. */
export function remindersSource(binding: string): string | undefined {
	const parsed = parseBinding(binding);
	return parsed?.source.startsWith("reminders.") ? parsed.source : undefined;
}

/** `$doc.todo` → `todo`; other bindings and literals → undefined. */
export function docKey(binding: string): string | undefined {
	return binding.startsWith("$doc.") && binding.length > 5 ? binding.slice(5) : undefined;
}

const integer = (text: string): number | undefined => (/^[+-]?\d+$/.test(text) ? Number(text) : undefined);

/** The action an ID names in this spec; undefined when the spec (perhaps republished since the tap) has none there. */
export function specAction(spec: SurfaceSpec, id: string): SurfaceAction | undefined {
	const kind = id[0];
	if (kind === undefined) return undefined;
	if (kind === "r") {
		// The reminder ID may hold dots; only the first one separates it from the slot.
		const rest = id.slice(1);
		const dot = rest.indexOf(".");
		if (dot <= 0 || dot === rest.length - 1) return undefined;
		const index = integer(rest.slice(0, dot));
		const slot = spec.slots.find((s) => s.index === index);
		const items = asString(slot?.props.items);
		if (slot === undefined || slot.component !== "Checklist" || items === undefined || remindersSource(items) === undefined) return undefined;
		return { kind: "completeReminder", id: rest.slice(dot + 1) };
	}
	if (kind !== "a" && kind !== "t") return undefined;
	const numbers = id
		.slice(1)
		.split(".")
		.filter((part) => part !== "")
		.map(integer)
		.filter((n): n is number => n !== undefined);
	if (numbers.length !== 2) return undefined;
	const [slotIndex, position] = numbers as [number, number];
	const slot = spec.slots.find((s) => s.index === slotIndex);
	if (slot === undefined) return undefined;
	if (kind === "a") {
		const button = element(slot.props.actions, position);
		if (slot.component !== "ActionRow" || button === undefined) return undefined;
		const title = field(button, "title");
		const prompt = asString(field(button, "prompt"));
		if (prompt !== undefined) return { kind: "prompt", title: title === undefined ? "" : display(title), prompt };
		const key = asString(field(button, "set"));
		const value = field(button, "value");
		if (key !== undefined && value !== undefined) return { kind: "set", key, value };
		return undefined;
	}
	const items = asString(slot.props.items);
	const key = items === undefined ? undefined : docKey(items);
	if (slot.component !== "Checklist" || key === undefined) return undefined;
	return { kind: "toggle", key, index: position };
}
