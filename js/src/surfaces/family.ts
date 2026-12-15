// Where a spec renders (Schema/Family.swift): the WidgetKit families of the Home Screen and Lock Screen, and a chat
// card. Widget families exist only on iOS; on NSH a host is made with `widgets: false` and knows cards alone.

export type SurfaceFamily =
	| "systemSmall"
	| "systemMedium"
	| "systemLarge"
	| "accessoryCircular"
	| "accessoryRectangular"
	| "accessoryInline"
	| "card";

/** `SurfaceFamily.allCases`, in declaration order (catalog text and messages list families in this order). */
export const allFamilies: readonly SurfaceFamily[] = [
	"systemSmall",
	"systemMedium",
	"systemLarge",
	"accessoryCircular",
	"accessoryRectangular",
	"accessoryInline",
	"card",
];

export const widgetFamilies: readonly SurfaceFamily[] = allFamilies.filter((family) => family !== "card");

export const isFamily = (value: unknown): value is SurfaceFamily => typeof value === "string" && (allFamilies as readonly string[]).includes(value);

export const isAccessory = (family: SurfaceFamily): boolean =>
	family === "accessoryCircular" || family === "accessoryRectangular" || family === "accessoryInline";

/** Maximum Layer 1 slots; undefined is unbounded (a card scrolls). */
export function slotLimit(family: SurfaceFamily): number | undefined {
	switch (family) {
		case "systemSmall":
			return 1;
		case "systemMedium":
			return 3;
		case "systemLarge":
			return 6;
		case "accessoryCircular":
			return 1;
		case "accessoryRectangular":
			return 2;
		case "accessoryInline":
			return 1;
		case "card":
			return undefined;
	}
}

export function displayName(family: SurfaceFamily): string {
	switch (family) {
		case "systemSmall":
			return "Home Screen small";
		case "systemMedium":
			return "Home Screen medium";
		case "systemLarge":
			return "Home Screen large";
		case "accessoryCircular":
			return "Lock Screen circular";
		case "accessoryRectangular":
			return "Lock Screen rectangular";
		case "accessoryInline":
			return "Lock Screen inline (one line of text)";
		case "card":
			return "Chat card";
	}
}

export type SurfaceAppearance = "light" | "dark" | "tinted";
export const appearances: readonly SurfaceAppearance[] = ["light", "dark", "tinted"];
