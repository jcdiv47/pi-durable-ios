// What `list_components` tells the model (Host/CatalogText.swift): the spec format, each family's slots and dial
// level, the components, the primitives (where a level allows them) and the data sources. Generated from the catalog,
// so the description and the validator cannot disagree.

import { components, paletteNames, primitiveModifiers, primitiveNodes, summary, type PropDef } from "./catalog";
import { customNodeBudget, dialLevel, levelName, levelRule, presetText, type GenerativityDial } from "./dial";
import { allFamilies, displayName, slotLimit, type SurfaceFamily } from "./family";
import { sources } from "./sources";

export type CatalogOptions = {
	/** Whether widget families exist (iOS). Without them the text describes cards alone. */
	widgets?: boolean;
	/** Whether a native source can be read here; the text lists only those that can. Undefined: all (iOS). */
	sourceAvailable?: (name: string) => boolean;
};

const widgetIntro = [
	'A spec is JSON: {"title": "…", "surface": "widget" | "card", "families": [widget families], "layout": "stack" | "row" | "split" | "grid", ' +
		'"slots": [{"c": "<Component>", …props, "families"?: [limit this slot to some families]}], "tint"?: color, ' +
		'"tapAction"?: {"open": "conversation"} | {"url": "…"}, "refresh"?: {"native": "30m"}}.',
	'A card ("surface": "card") shows in this chat and has no families. Each family shows, in order, the slots whose component supports it, up to its slot limit.',
	'Props take literals or "$source" bindings, which the widget resolves on its own (no model call). Props marked "literal" cannot be bound.',
].join("\n");

const cardIntro = [
	'A spec is JSON: {"title": "…", "surface": "card", "layout": "stack" | "row" | "split" | "grid", ' +
		'"slots": [{"c": "<Component>", …props}], "tint"?: color, "tapAction"?: {"open": "conversation"} | {"url": "…"}}.',
	"A card shows in this chat; it shows its slots in order. This device has no Home Screen or Lock Screen widgets, so cards are the only surface.",
	'Props take literals or "$source" bindings, which the app resolves on its own (no model call). Props marked "literal" cannot be bound.',
].join("\n");

export function describeCatalog(requested: readonly SurfaceFamily[], dial: GenerativityDial, options: CatalogOptions = {}): string {
	const widgets = options.widgets ?? true;
	const available = options.sourceAvailable ?? (() => true);
	const known = widgets ? allFamilies : allFamilies.filter((f) => f === "card");
	const asked = requested.filter((f) => known.includes(f));
	const families = asked.length === 0 ? known : asked;
	const lines: string[] = [widgets ? widgetIntro : cardIntro];
	lines.push("\nFamilies (slots, dial level):");
	for (const family of families) {
		const level = dialLevel(dial, family);
		const limit = slotLimit(family);
		const slots = limit === undefined ? "any number of slots" : `${limit} slot${limit === 1 ? "" : "s"}`;
		lines.push(`- ${family} — ${displayName(family)}; ${slots}; level ${level} ${levelName(level)}: ${levelRule(level)}`);
		if (level === 0) lines.push(`  presets: ${presetText(family)}`);
	}
	lines.push("\nComponents (* required):");
	const custom = families.some((f) => customNodeBudget(dialLevel(dial, f)) > 0);
	for (const def of components) {
		if (def.name === "Custom" && !custom) continue;
		const supported = families.filter((f) => def.families.has(f));
		if (supported.length === 0) continue;
		const scope = supported.length === families.length ? "" : ` [${supported.join(", ")}]`;
		lines.push(`- ${def.name}${scope}: ${def.purpose}`);
		lines.push(`  ${def.props.map(describeProp).join("; ")}`);
	}
	if (custom) {
		lines.push(`\nCustom tree nodes, {"t": type, …}; every node also takes ${primitiveModifiers.map((p) => p.name).join(", ")}:`);
		for (const node of primitiveNodes) {
			const props = [...node.props.map(describeProp), ...(node.hasChildren ? ["children* (array of nodes)"] : [])];
			lines.push(`- ${node.type}: ${props.length === 0 ? "no props" : props.join("; ")}`);
		}
	}
	lines.push("\nData sources:");
	for (const source of sources) {
		if (!available(source.name)) continue;
		const permission = source.permission === "none" ? "" : ` (needs ${source.permission} permission)`;
		lines.push(`- $${source.name} (${source.kind}): ${source.help}${permission}`);
	}
	lines.push("- $doc.<key>: a value you stored with set_value; use it for text or numbers you compute (summaries, nudges, goals)");
	if (available("calendar.next")) lines.push("Fields of an item source: $calendar.next.title, .subtitle, .date, .end.");
	lines.push(`Colors: ${paletteNames.join(", ")}.`);
	return lines.join("\n");
}

export function describeProp(prop: PropDef): string {
	let text = `${prop.name}${prop.required ? "*" : ""} (${summary(prop.type)}${prop.bindable ? "" : ", literal"})`;
	if (prop.help !== "") text += ` ${prop.help}`;
	return text;
}
