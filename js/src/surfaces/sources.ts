// Native data sources (Schema/DataSources.swift): `$health.*`, `$calendar.*`, `$reminders.*`, `$time.*`, resolved by
// the platform with no model call, and `$doc.<key>`, a value the agent stored with `set_value`.

import type { PropType } from "./catalog";

export type SourceKind = "number" | "string" | "date" | "series" | "items" | "item" | "any";
export type Permission = "none" | "health" | "calendar" | "reminders";

/** Whether a value of this kind may stand in for a prop of `type`. */
export function kindFits(kind: SourceKind, type: PropType): boolean {
	if (kind === "any") return true;
	switch (type.kind) {
		case "number":
			return kind === "number";
		case "text":
			return kind === "number" || kind === "string" || kind === "date";
		case "string":
			return kind === "number" || kind === "string";
		case "date":
			return kind === "date";
		case "series":
			return kind === "series";
		case "items":
			return kind === "items" || kind === "item";
		default:
			return false;
	}
}

export type Source = { name: string; kind: SourceKind; permission: Permission; help: string };

export const sources: readonly Source[] = [
	{ name: "health.stepsToday", kind: "number", permission: "health", help: "Steps since midnight" },
	{ name: "health.activeEnergyToday", kind: "number", permission: "health", help: "Active energy since midnight, kcal" },
	{ name: "health.distanceToday", kind: "number", permission: "health", help: "Walking + running distance since midnight, km" },
	{ name: "health.flightsToday", kind: "number", permission: "health", help: "Flights climbed since midnight" },
	{ name: "health.restingHeartRate", kind: "number", permission: "health", help: "Latest daily resting heart rate, bpm" },
	{ name: "health.sleepLastNight", kind: "number", permission: "health", help: "Hours asleep from 18:00 yesterday to now" },
	{ name: "health.stepsWeek", kind: "series", permission: "health", help: "Steps per day, the last 7 days, labelled by weekday" },
	{ name: "health.activeEnergyWeek", kind: "series", permission: "health", help: "Active kcal per day, the last 7 days" },
	{ name: "health.sleepWeek", kind: "series", permission: "health", help: "Hours asleep per night, the last 7 nights" },
	{
		name: "calendar.next",
		kind: "item",
		permission: "calendar",
		help: "The next event in the coming 7 days; fields title, subtitle (location), date (start), end",
	},
	{ name: "calendar.today", kind: "items", permission: "calendar", help: "Today's events that have not ended" },
	{ name: "calendar.countToday", kind: "number", permission: "calendar", help: "How many events today has left" },
	{ name: "reminders.open", kind: "items", permission: "reminders", help: "Incomplete reminders, soonest due first; date is the due date" },
	{ name: "reminders.dueToday", kind: "items", permission: "reminders", help: "Incomplete reminders due by the end of today" },
	{ name: "reminders.countOpen", kind: "number", permission: "reminders", help: "How many reminders are incomplete" },
	{ name: "time.now", kind: "date", permission: "none", help: "The time of the widget's timeline entry" },
	{ name: "time.endOfDay", kind: "date", permission: "none", help: "Midnight tonight" },
];

/** Fields of an item (`calendar.next`, an element of `calendar.today`, …) and their kinds. */
export const itemFields: Readonly<Record<string, SourceKind>> = { title: "string", subtitle: "string", date: "date", end: "date", done: "any", symbol: "string" };

export const source = (name: string): Source | undefined => sources.find((s) => s.name === name);

/** A parsed `$source[.field]` binding. */
export type Binding = {
	/** `health.stepsToday`, `calendar.next`, or `doc.<key>`. */
	source: string;
	/** Path into the value, e.g. `["title"]` for `$calendar.next.title`. */
	path: string[];
};

export const isDoc = (binding: Binding): boolean => binding.source.startsWith("doc.");

/** Parses `"$calendar.next.title"`; undefined for any string that is not a binding. */
export function parseBinding(text: string): Binding | undefined {
	if (!text.startsWith("$") || text.length <= 1) return undefined;
	const parts = text.slice(1).split(".");
	if (parts.length < 2 || parts.some((part) => part === "")) return undefined;
	return { source: `${parts[0]}.${parts[1]}`, path: parts.slice(2) };
}

/** The kind a binding yields, or an error message for the model. */
export function bindingKind(binding: Binding): { kind: SourceKind } | { error: string } {
	if (isDoc(binding)) return { kind: "any" };
	const found = source(binding.source);
	if (found === undefined) {
		return { error: `Unknown data source $${binding.source}. Known: ${sources.map((s) => `$${s.name}`).join(", ")}, or $doc.<key>` };
	}
	const first = binding.path[0];
	if (first === undefined) return { kind: found.kind };
	const kind = itemFields[first];
	if (found.kind !== "item" || binding.path.length !== 1 || kind === undefined) {
		return {
			error: `$${binding.source} has no field ${binding.path.join(".")}; item fields are ${Object.keys(itemFields).sort().join(", ")}`,
		};
	}
	return { kind };
}
