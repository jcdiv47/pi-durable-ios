// The one table from a spec's own vocabulary (Palette names, Badge tones, SF Symbol names) to the app's theme tokens and
// icons. A spec names colors and symbols as iOS knows them; NSH draws them from `theme.json` and the `ui` icon set, so
// they follow light, dark and custom themes. Every class here is written out whole so the class scanner sees it.

import type { BadgeTone, IconName, IconTone } from "../ui";

/** The tokens one spec color draws with. */
export type Tone = {
	/** Text and glyphs. */
	text: string;
	/** A soft wash behind a pill or a bar's track. */
	wash: string;
	/** A solid mark: a dot, a bar, a timeline rail. */
	solid: string;
	/** Plot marks (`fill-*`, `stroke-*`). */
	fill: string;
	track: string;
	stroke: string;
	icon: IconTone;
};

const tones = {
	primary: {
		text: "text-primary",
		wash: "bg-primary-tint",
		solid: "bg-primary",
		fill: "fill-primary",
		track: "fill-primary/20",
		stroke: "stroke-primary",
		icon: "primary",
	},
	success: {
		text: "text-success",
		wash: "bg-success-tint",
		solid: "bg-success",
		fill: "fill-success",
		track: "fill-success/20",
		stroke: "stroke-success",
		icon: "success",
	},
	warning: {
		text: "text-warning",
		wash: "bg-warning-tint",
		solid: "bg-warning",
		fill: "fill-warning",
		track: "fill-warning/20",
		stroke: "stroke-warning",
		icon: "warning",
	},
	destructive: {
		text: "text-destructive",
		wash: "bg-destructive-tint",
		solid: "bg-destructive",
		fill: "fill-destructive",
		track: "fill-destructive/20",
		stroke: "stroke-destructive",
		icon: "destructive",
	},
	muted: {
		text: "text-muted-foreground",
		wash: "bg-sunken",
		solid: "bg-muted-foreground",
		fill: "fill-muted-foreground",
		track: "fill-muted-foreground/20",
		stroke: "stroke-muted-foreground",
		icon: "muted",
	},
	foreground: {
		text: "text-foreground",
		wash: "bg-sunken",
		solid: "bg-foreground",
		fill: "fill-foreground",
		track: "fill-foreground/15",
		stroke: "stroke-foreground",
		icon: "foreground",
	},
} satisfies Record<string, Tone>;

export type ToneName = keyof typeof tones;

/**
 * `Palette.names` → the theme's roles. The theme has an accent and three status colors, so the other hues collapse onto
 * the nearest role: cool hues onto the accent, warm ones onto warning, pink onto destructive. Give the theme roles of
 * their own (and change them here) to tell them apart.
 */
const palette: Record<string, ToneName> = {
	accent: "primary",
	blue: "primary",
	indigo: "primary",
	purple: "primary",
	cyan: "primary",
	teal: "primary",
	green: "success",
	mint: "success",
	orange: "warning",
	yellow: "warning",
	brown: "warning",
	red: "destructive",
	pink: "destructive",
	gray: "muted",
	secondary: "muted",
	primary: "foreground",
};

/** A spec color (a slot's `tint`, else the spec's), or the component's default role. */
export function tone(name: string | undefined, fallback: ToneName = "primary"): Tone {
	return tones[(name === undefined ? undefined : palette[name]) ?? fallback];
}

/** Badge `tone` → the `ui` Badge's. */
export function badgeTone(name: string | undefined): BadgeTone {
	switch (name) {
		case "positive":
			return "success";
		case "warning":
			return "warning";
		case "critical":
			return "danger";
		case "info":
			return "primary";
		default:
			return "neutral";
	}
}

/**
 * SF Symbol names → the app's Lucide icons, by the symbol's leading word. A symbol with no counterpart draws no icon:
 * its text still says it. Add icons to `ui/icon-set.ts` and a prefix here to cover more.
 */
const symbolPrefixes: [prefix: string, icon: IconName][] = [
	["checkmark.circle", "circle-check"],
	["checkmark.seal", "circle-check"],
	["checkmark", "check"],
	["xmark.circle", "circle-x"],
	["xmark", "x"],
	["exclamationmark", "circle-alert"],
	["info", "info"],
	["clock", "clock"],
	["timer", "clock"],
	["alarm", "clock"],
	["hourglass", "clock"],
	["calendar", "clock"],
	["sparkle", "sparkles"],
	["star", "sparkles"],
	["wand", "sparkles"],
	["list", "list"],
	["checklist", "list"],
	["doc", "file-text"],
	["note", "file-text"],
	["book", "file-text"],
	["gear", "settings"],
	["slider", "sliders-horizontal"],
	["magnifyingglass", "search"],
	["globe", "globe"],
	["network", "globe"],
	["link", "globe"],
	["arrow.up", "arrow-up"],
	["arrow.down", "arrow-down"],
	["plus", "plus"],
	["pencil", "pencil"],
	["square.and.pencil", "pencil"],
	["trash", "trash-2"],
	["message", "message-square"],
	["bubble", "message-square"],
	["brain", "brain"],
	["lock", "key-round"],
	["key", "key-round"],
	["shield", "shield-check"],
	["terminal", "terminal"],
	["wrench", "wrench"],
	["hammer", "wrench"],
	["server", "server"],
	["cpu", "cpu"],
	["archivebox", "archive"],
	["arrow.clockwise", "refresh-cw"],
	["arrow.triangle.2.circlepath", "refresh-cw"],
	["wifi.slash", "wifi-off"],
	["powerplug", "plug"],
	["doc.on.doc", "copy"],
	["ellipsis", "ellipsis"],
];

export function symbolIcon(symbol: string | undefined): IconName | undefined {
	if (symbol === undefined) return undefined;
	let best: [string, IconName] | undefined;
	for (const entry of symbolPrefixes) {
		const [prefix] = entry;
		if ((symbol === prefix || symbol.startsWith(`${prefix}.`)) && (best === undefined || prefix.length > best[0].length)) best = entry;
	}
	return best?.[1];
}
