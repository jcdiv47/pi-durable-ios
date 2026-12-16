// The components and primitives a spec is built from (Schema/Catalog.swift), and the color names it may use
// (Render/Palette.swift). Generated text, validation and rendering all read this one table.

import { allFamilies, type SurfaceFamily } from "./family";

/** The value a prop takes. Literal JSON, or (where `bindable`) a `$source` binding the widget resolves. */
export type PropType =
	| { kind: "number" }
	| { kind: "string" }
	/** A number or a string, shown as text. */
	| { kind: "text" }
	| { kind: "bool" }
	/** ISO 8601 date-time, with a UTC offset. */
	| { kind: "date" }
	/** A named color (`paletteNames`). */
	| { kind: "color" }
	/** An SF Symbol name. */
	| { kind: "symbol" }
	| { kind: "url" }
	| { kind: "oneOf"; values: string[] }
	/** An array of numbers, or `{ "values": [numbers], "labels": [strings] }`. */
	| { kind: "series" }
	/** An array of `{ title, subtitle?, date?, end?, done?, symbol? }`. */
	| { kind: "items" }
	| { kind: "stringList" }
	/** An array of objects with these fields. */
	| { kind: "list"; fields: PropDef[]; min: number; max: number }
	/** A Layer 0 primitive tree (`Custom` only). */
	| { kind: "node" }
	/** Any JSON value. */
	| { kind: "json" };

export type PropDef = {
	name: string;
	type: PropType;
	required: boolean;
	/** Whether a `$source` binding may stand in for a literal. */
	bindable: boolean;
	help: string;
};

export function summary(type: PropType): string {
	switch (type.kind) {
		case "number":
			return "number";
		case "string":
			return "string";
		case "text":
			return "number or string";
		case "bool":
			return "boolean";
		case "date":
			return "ISO 8601 date-time";
		case "color":
			return "color name";
		case "symbol":
			return "SF Symbol name";
		case "url":
			return "URL";
		case "oneOf":
			return type.values.map((value) => `"${value}"`).join(" | ");
		case "series":
			return "array of numbers, or {values, labels}";
		case "items":
			return "array of {title, subtitle?, date?, end?, done?, symbol?}";
		case "stringList":
			return "array of strings";
		case "list":
			return `${type.min}–${type.max} × {${type.fields.map((f) => (f.required ? f.name : `${f.name}?`)).join(", ")}}`;
		case "node":
			return "Layer 0 node";
		case "json":
			return "any JSON value";
	}
}

const t = {
	number: { kind: "number" },
	string: { kind: "string" },
	text: { kind: "text" },
	bool: { kind: "bool" },
	date: { kind: "date" },
	color: { kind: "color" },
	symbol: { kind: "symbol" },
	url: { kind: "url" },
	series: { kind: "series" },
	items: { kind: "items" },
	stringList: { kind: "stringList" },
	node: { kind: "node" },
	json: { kind: "json" },
	oneOf: (values: string[]): PropType => ({ kind: "oneOf", values }),
	list: (fields: PropDef[], min: number, max: number): PropType => ({ kind: "list", fields, min, max }),
} as const;

function prop(name: string, type: PropType, options: { required?: boolean; bindable?: boolean } = {}, help = ""): PropDef {
	return { name, type, required: options.required ?? false, bindable: options.bindable ?? true, help };
}
const req = { required: true } as const;
const literal = { bindable: false } as const;

/** A Layer 1 component: what it is for, its props, and the families it can adapt to. */
export type ComponentDef = {
	name: string;
	purpose: string;
	props: PropDef[];
	families: ReadonlySet<SurfaceFamily>;
	/** Soft text budget per family; longer text gets a truncation warning. */
	textBudget: Partial<Record<SurfaceFamily, number>>;
};

const all = new Set<SurfaceFamily>(allFamilies);
const system = new Set<SurfaceFamily>(["systemSmall", "systemMedium", "systemLarge", "card"]);
const union = (a: ReadonlySet<SurfaceFamily>, b: SurfaceFamily[]) => new Set<SurfaceFamily>([...a, ...b]);
const without = (a: ReadonlySet<SurfaceFamily>, b: SurfaceFamily[]) => new Set<SurfaceFamily>([...a].filter((f) => !b.includes(f)));
const tint = prop("tint", t.color, literal, "Accent color");
const symbol = prop("symbol", t.symbol, literal, "SF Symbol shown with it");

export const components: readonly ComponentDef[] = [
	{
		name: "MetricTile",
		purpose: "One big number with a label and an optional trend.",
		props: [
			prop("value", t.text, req),
			prop("label", t.string, req),
			prop("unit", t.string),
			prop("trend", t.oneOf(["up", "down", "flat"]), literal),
			prop("delta", t.text, {}, 'Change shown next to the trend, e.g. "+12%"'),
			symbol,
			tint,
		],
		families: all,
		textBudget: { systemSmall: 18, accessoryCircular: 6, accessoryRectangular: 24, accessoryInline: 30 },
	},
	{
		name: "Ring",
		purpose: "Progress toward a goal as a ring.",
		props: [prop("value", t.number, req), prop("goal", t.number, req), prop("label", t.string), prop("unit", t.string), symbol, tint],
		families: without(all, ["accessoryInline"]),
		textBudget: { accessoryRectangular: 24 },
	},
	{
		name: "Sparkline",
		purpose: "A small trend line.",
		props: [
			prop("series", t.series, req),
			prop("label", t.string),
			prop("unit", t.string),
			prop("highlight", t.oneOf(["last", "max", "min", "none"]), literal, "Which point to mark and print (default last)"),
			tint,
		],
		families: union(system, ["accessoryRectangular"]),
		textBudget: {},
	},
	{
		name: "BarStrip",
		purpose: "A small bar chart, e.g. the last 7 days.",
		props: [prop("series", t.series, req), prop("labels", t.stringList, {}, "One per bar; series labels are used when omitted"), prop("label", t.string), tint],
		families: union(system, ["accessoryRectangular"]),
		textBudget: {},
	},
	{
		name: "NextUp",
		purpose: "The next calendar events or reminders, with an optional countdown.",
		props: [
			prop("source", t.items, req, "Usually $calendar.next, $calendar.today or $reminders.open"),
			prop("title", t.string),
			prop("showCountdown", t.bool, literal),
			prop("maxItems", t.number, literal),
			tint,
		],
		families: all,
		textBudget: { accessoryInline: 30 },
	},
	{
		name: "Countdown",
		purpose: "Time until (or since) a date; ticks live in the widget.",
		props: [
			prop("date", t.date, req),
			prop("label", t.string),
			prop("style", t.oneOf(["timer", "relative", "date", "time"]), literal, "Default relative"),
			symbol,
			tint,
		],
		families: all,
		textBudget: { accessoryInline: 24, accessoryCircular: 8 },
	},
	{
		name: "Checklist",
		purpose:
			"Reminders or to-dos with check marks. In the widget each row is a toggle: bound to a $doc list it flips the item's done; " +
			"bound to $reminders.open or $reminders.dueToday it completes the reminder.",
		props: [
			prop("items", t.items, req, "Usually $reminders.open, or a $doc list you keep with set_value"),
			prop("title", t.string),
			prop("maxItems", t.number, literal),
			tint,
		],
		families: union(system, ["accessoryRectangular"]),
		textBudget: {},
	},
	{
		name: "Timeline",
		purpose: "An ordered list of time-stamped items.",
		props: [prop("items", t.items, req), prop("title", t.string), prop("maxItems", t.number, literal), tint],
		families: union(system, ["accessoryRectangular"]),
		textBudget: {},
	},
	{
		name: "Quote",
		purpose: "Short text you write: a nudge, a summary, a quote.",
		props: [
			prop("text", t.text, req),
			prop("attribution", t.string),
			prop("emphasis", t.oneOf(["primary", "secondary", "accent"]), literal),
			symbol,
		],
		families: without(all, ["accessoryCircular"]),
		textBudget: { systemSmall: 90, systemMedium: 140, systemLarge: 320, accessoryRectangular: 60, accessoryInline: 30 },
	},
	{
		name: "StatGrid",
		purpose: "Two to four compact metrics in a grid.",
		props: [
			prop(
				"items",
				t.list([prop("label", t.string, req), prop("value", t.text, req), prop("unit", t.string), prop("symbol", t.symbol, literal)], 2, 4),
				{ required: true, bindable: false },
			),
			tint,
		],
		families: union(system, ["accessoryRectangular"]),
		textBudget: {},
	},
	{
		name: "Header",
		purpose: "A title with a symbol and an optional updated time.",
		props: [prop("title", t.string, req), prop("subtitle", t.string), prop("updatedAt", t.date), symbol, tint],
		families: union(system, ["accessoryRectangular", "accessoryInline"]),
		textBudget: { systemSmall: 18, accessoryInline: 30 },
	},
	{
		name: "Badge",
		purpose: "A status pill.",
		props: [prop("text", t.text, req), prop("tone", t.oneOf(["neutral", "positive", "warning", "critical", "info"]), literal), symbol],
		families: all,
		textBudget: { accessoryCircular: 5, systemSmall: 16 },
	},
	{
		name: "ActionRow",
		purpose:
			"One to three buttons. Each does one thing: `url` opens a link; `prompt` sends you that prompt in this conversation " +
			"(you run in the background); `set` stores `value` under that $doc key at once, with no model run.",
		props: [
			prop(
				"actions",
				t.list(
					[
						prop("title", t.string, req),
						prop("url", t.url, literal),
						prop("prompt", t.string, literal),
						prop("set", t.string, literal, "A $doc key"),
						prop("value", t.json, literal),
						prop("symbol", t.symbol, literal),
					],
					1,
					3,
				),
				{ required: true, bindable: false },
			),
			tint,
		],
		families: new Set<SurfaceFamily>(["systemMedium", "systemLarge", "card"]),
		textBudget: {},
	},
	{
		name: "ImageCard",
		purpose: "A large SF Symbol with a caption (photos come later).",
		props: [prop("symbol", t.symbol, { required: true, bindable: false }), prop("caption", t.text), tint],
		families: without(all, ["accessoryInline"]),
		textBudget: { systemSmall: 40 },
	},
	{
		name: "Custom",
		purpose: "A Layer 0 primitive tree, for layouts no component covers. Allowed only where the surface's level permits it.",
		props: [prop("tree", t.node, { required: true, bindable: false })],
		families: without(all, ["accessoryInline"]),
		textBudget: {},
	},
];

export const component = (name: string): ComponentDef | undefined => components.find((c) => c.name === name);

export const componentProp = (def: ComponentDef, name: string): PropDef | undefined => def.props.find((p) => p.name === name);

/** Slot arrangements; `split` puts the first slot on the left and stacks the rest on the right. */
export const layouts: readonly string[] = ["stack", "row", "split", "grid"];

/** Layer 0: the primitive nodes a `Custom` slot is built from. Every node is `{ "t": type, ...props }`. */
export type NodeDef = { type: string; props: PropDef[]; hasChildren: boolean };

const font = prop(
	"font",
	t.oneOf(["largeTitle", "title", "title2", "title3", "headline", "body", "callout", "subheadline", "footnote", "caption", "caption2"]),
	literal,
);
const align = prop("align", t.oneOf(["leading", "center", "trailing", "top", "bottom"]), literal);
const spacing = prop("spacing", t.number, literal);
const color = prop("color", t.color, literal);

export const primitiveNodes: readonly NodeDef[] = [
	{ type: "VStack", props: [spacing, align], hasChildren: true },
	{ type: "HStack", props: [spacing, align], hasChildren: true },
	{ type: "ZStack", props: [align], hasChildren: true },
	{
		type: "Text",
		props: [
			prop("text", t.text, req),
			font,
			prop("weight", t.oneOf(["regular", "medium", "semibold", "bold", "heavy"]), literal),
			prop("design", t.oneOf(["default", "rounded", "monospaced", "serif"]), literal),
			prop("dateStyle", t.oneOf(["timer", "relative", "date", "time"]), literal, "Treat `text` as an ISO date and format it live"),
			prop("lineLimit", t.number, literal),
			color,
		],
		hasChildren: false,
	},
	{ type: "Image", props: [prop("symbol", t.symbol, { required: true, bindable: false }), prop("size", t.number, literal), color], hasChildren: false },
	{ type: "Spacer", props: [prop("minLength", t.number, literal)], hasChildren: false },
	{ type: "Divider", props: [], hasChildren: false },
	{
		type: "Gauge",
		props: [
			prop("value", t.number, req),
			prop("min", t.number),
			prop("max", t.number),
			prop("label", t.string),
			prop("style", t.oneOf(["circular", "linear"]), literal),
			color,
		],
		hasChildren: false,
	},
	{ type: "Progress", props: [prop("value", t.number, req), prop("total", t.number), color], hasChildren: false },
	{
		type: "Chart",
		props: [prop("kind", t.oneOf(["line", "bar", "area", "point", "sector"]), { required: true, bindable: false }), prop("series", t.series, req), color],
		hasChildren: false,
	},
	{ type: "Link", props: [prop("url", t.url, { required: true, bindable: false })], hasChildren: true },
];

/** Allowed on every node. */
export const primitiveModifiers: readonly PropDef[] = [
	prop("padding", t.number, literal),
	prop("background", t.color, literal),
	prop("cornerRadius", t.number, literal),
	prop("opacity", t.number, literal),
	prop("fill", t.bool, literal, "Take all available width and height"),
];

export const primitiveNode = (type: string): NodeDef | undefined => primitiveNodes.find((n) => n.type === type);

/** Named colors a spec may use (`Palette.names`). */
export const paletteNames: readonly string[] = [
	"accent",
	"blue",
	"green",
	"orange",
	"red",
	"pink",
	"purple",
	"teal",
	"yellow",
	"indigo",
	"mint",
	"cyan",
	"brown",
	"gray",
	"primary",
	"secondary",
];
