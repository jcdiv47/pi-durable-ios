// How much the agent generates per family (Schema/Dial.swift). The dial changes validation rules and what
// `list_components` tells the model, never the renderer.

import type { SurfaceFamily } from "./family";

/** 0 Template, 1 Compose, 2 Compose+, 3 Freeform. */
export type DialLevel = 0 | 1 | 2 | 3;

const names = ["Template", "Compose", "Compose+", "Freeform"] as const;

export const levelName = (level: DialLevel): string => names[level];

/** Primitive nodes one `Custom` slot may use; 0 means `Custom` is not allowed. */
export const customNodeBudget = (level: DialLevel): number => (level === 2 ? 24 : level === 3 ? 80 : 0);

export function levelRule(level: DialLevel): string {
	switch (level) {
		case 0:
			return "use one of the presets below, in order; fill in data and text";
		case 1:
			return "arrange any components this family supports; no Custom";
		case 2:
			return `components, plus Custom slots of at most ${customNodeBudget(level)} nodes each`;
		case 3:
			return `components or Custom slots of at most ${customNodeBudget(level)} nodes each`;
	}
}

export const dialDefaults: Record<SurfaceFamily, DialLevel> = {
	accessoryInline: 0,
	accessoryCircular: 0,
	accessoryRectangular: 1,
	systemSmall: 1,
	systemMedium: 1,
	systemLarge: 2,
	card: 3,
};

/** Level per family; families not listed use `dialDefaults` (Settings stores only the changed ones). */
export type GenerativityDial = { levels: Partial<Record<string, number>> };

export function dialLevel(dial: GenerativityDial, family: SurfaceFamily): DialLevel {
	const stored = dial.levels[family];
	if (stored === 0 || stored === 1 || stored === 2 || stored === 3) return stored;
	return dialDefaults[family] ?? 1;
}

/** The level of each family, as recorded with a published spec. Duplicates keep the first. */
export function dialRecord(dial: GenerativityDial, families: readonly SurfaceFamily[]): Record<string, number> {
	const record: Record<string, number> = {};
	for (const family of families) if (!(family in record)) record[family] = dialLevel(dial, family);
	return record;
}

/** Level 0 arrangements: the component of each visible slot, in order. */
export const presets: Record<SurfaceFamily, string[][]> = {
	systemSmall: [["Ring"], ["MetricTile"], ["NextUp"], ["Countdown"], ["Quote"]],
	systemMedium: [["Ring", "NextUp"], ["MetricTile", "Sparkline"], ["Header", "Quote"], ["Ring", "MetricTile", "Quote"]],
	systemLarge: [["Header", "StatGrid", "Timeline"], ["Header", "NextUp", "Checklist"], ["Header", "BarStrip", "Quote"]],
	accessoryCircular: [["Ring"], ["MetricTile"], ["Countdown"]],
	accessoryRectangular: [["MetricTile"], ["Ring"], ["NextUp"], ["Countdown"], ["Quote"]],
	accessoryInline: [["Quote"], ["Countdown"], ["MetricTile"], ["NextUp"]],
	card: [["Header", "Quote"], ["StatGrid"], ["Timeline"]],
};

export const presetText = (family: SurfaceFamily): string => presets[family].map((p) => `[${p.join(", ")}]`).join(" ");
