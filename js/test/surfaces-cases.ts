// The surfaces host in TypeScript against PiUI's own tests (Packages/PiUI/Tests/PiUITests: ValidatorTests, HostTests)
// and fixtures, read in place, plus what only NSH does (cards alone, sources it cannot read).
// Run: `bun js/test/surfaces-cases.ts`, or `bun test test/surfaces` (surfaces-cases.test.ts).

import {
	components,
	createSurfaceHost,
	describeCatalog,
	parseSpec,
	specAction,
	validate,
	type GenerativityDial,
	type Json,
	type JsonObject,
	type NativeSources,
	type SurfaceFamily,
	type SurfaceHostDeps,
	type SurfaceStorage,
	type ValidationReport,
	type ValidatorOptions,
	widgetFamilies,
	component,
	allFamilies,
} from "../src/surfaces/index.ts";

export type Case = { name: string; run(): Promise<void> | void };

const piui = new URL("../../Packages/PiUI/", import.meta.url);

async function readJson(path: string): Promise<Json> {
	const response = await fetch(new URL(path, piui));
	return JSON.parse(await response.text()) as Json;
}

type Fixtures = { specs: Record<string, Json>; samples: JsonObject };

export async function loadFixtures(): Promise<Fixtures> {
	const specs: Record<string, Json> = {};
	for (const name of specNames) specs[name] = await readJson(`Tests/PiUITests/Fixtures/specs/${name}.json`);
	const samples = (await readJson("Sources/PiUI/Gallery/components.json")) as JsonObject;
	return { specs, samples };
}

const specNames = ["morning", "week", "card"];

/** Every level at its most permissive, so component fixtures validate in every family. */
const openDial: GenerativityDial = { levels: Object.fromEntries(allFamilies.map((f) => [f, 3])) };

class AssertionError extends Error {}

function expect(condition: boolean, message: string): asserts condition {
	if (!condition) throw new AssertionError(message);
}

function equal(actual: unknown, expected: unknown, context = "") {
	const a = JSON.stringify(actual);
	const e = JSON.stringify(expected);
	expect(a === e, `${context}expected ${e}, got ${a}`);
}

const messages = (report: ValidationReport) => [...report.errors, ...report.warnings].map((i) => `${i.path}: ${i.message}`).join("\n");

/** iOS's validator: widgets on. */
const ios = (options: ValidatorOptions = {}): ValidatorOptions => ({ widgets: true, ...options });

class MemoryStorage implements SurfaceStorage {
	readonly items = new Map<string, string>();
	async load(key: string) {
		return this.items.get(key) ?? null;
	}
	async save(key: string, value: string) {
		this.items.set(key, value);
	}
	async remove(key: string) {
		this.items.delete(key);
	}
}

export function createSurfaceCases(fixtures: Fixtures): Case[] {
	const slots = fixtures.samples.slots as JsonObject;
	const slot = (name: string): Json => slots[name]!;
	const spec = (name: string): Json => fixtures.specs[name]!;
	const single = (name: string, families: readonly SurfaceFamily[]): Json => ({ schema: 1, title: name, surface: "widget", families: [...families], slots: [slot(name)] });
	const validator = (value: Json) => validate(value, ios({ dial: openDial }));
	const iosHost = (deps: SurfaceHostDeps = {}) => createSurfaceHost({ widgets: true, ...deps });

	const cases: Case[] = [
		{
			name: "every catalog component has a sample slot",
			run() {
				const missing = components.map((c) => c.name).filter((name) => slots[name] === undefined);
				equal(missing, [], "Add a sample slot to Sources/PiUI/Gallery/components.json: ");
			},
		},
		{
			name: "every fixture component validates in every family it supports",
			run() {
				for (const def of components) {
					const families = widgetFamilies.filter((f) => def.families.has(f));
					const report = validator(single(def.name, families));
					expect(report.errors.length === 0, `${def.name}:\n${messages(report)}`);
				}
			},
		},
		{
			name: "the sample specs are valid at the default dial",
			run() {
				for (const name of specNames) {
					const report = validate(spec(name), ios({ docKeys: new Set(["nudge", "focus"]) }));
					expect(report.errors.length === 0, `${name}:\n${messages(report)}`);
				}
			},
		},
		{
			name: "bindings report their sources and permissions",
			run() {
				const report = validator(spec("morning"));
				equal(report.sources, ["calendar.next", "doc.nudge", "health.stepsToday"]);
				equal(report.permissions, ["calendar", "health"]);
			},
		},
		{
			name: "an unknown component lists the known ones",
			run() {
				const report = validator({ families: ["systemSmall"], slots: [{ c: "Donut", value: 1 }] });
				equal(report.errors[0]?.path, "/slots/0/c");
				expect(report.errors[0]?.message.includes("MetricTile") === true, messages(report));
			},
		},
		{
			name: "missing and unknown props, and wrong literal types, are errors at their path",
			run() {
				const report = validator({ families: ["systemSmall"], slots: [{ c: "Ring", value: "lots", colour: "red" }] });
				equal([...new Set(report.errors.map((e) => e.path))].sort(), ["/slots/0/colour", "/slots/0/goal", "/slots/0/value"], messages(report));
			},
		},
		{
			name: "a binding must name a known source of a fitting kind",
			run() {
				const unknown = validator({ families: ["systemSmall"], slots: [{ c: "MetricTile", value: "$health.mood", label: "Mood" }] });
				expect(unknown.errors[0]?.message.includes("Unknown data source") === true, messages(unknown));
				const mismatch = validator({ families: ["systemSmall"], slots: [{ c: "Ring", value: "$health.stepsWeek", goal: 10 }] });
				expect(mismatch.errors[0]?.message.includes("a series") === true, messages(mismatch));
				const fieldBinding = validator({ families: ["systemSmall"], slots: [{ c: "Countdown", date: "$calendar.next.date" }] });
				expect(fieldBinding.errors.length === 0, messages(fieldBinding));
				const literalOnly = validator({ families: ["systemSmall"], slots: [{ c: "Countdown", date: "$time.now", style: "$doc.style" }] });
				equal(literalOnly.errors[0]?.path, "/slots/0/style");
			},
		},
		{
			name: "$doc bindings warn when nothing is stored under the key",
			run() {
				const value: Json = { families: ["systemSmall"], slots: [{ c: "Quote", text: "$doc.nudge" }] };
				equal(validate(value, ios({ docKeys: new Set() })).warnings.length, 1);
				equal(validate(value, ios({ docKeys: new Set(["nudge"]) })).warnings.length, 0);
			},
		},
		{
			name: "slot limits: an error for a single family, a warning when another family uses the slots",
			run() {
				const ring = slot("Ring");
				const one = validator({ families: ["systemSmall"], slots: [ring, ring] });
				expect(one.errors.some((e) => e.message.includes("allows 1 slot")), messages(one));
				const shared = validator({ families: ["systemSmall", "systemMedium"], slots: [ring, ring] });
				expect(shared.errors.length === 0, messages(shared));
				expect(shared.warnings.some((w) => w.message.includes("shows only its first 1")), messages(shared));
			},
		},
		{
			name: "a family that would show nothing is an error",
			run() {
				const report = validator({ families: ["accessoryInline"], slots: [slot("Ring")] });
				expect(report.errors.some((e) => e.message.includes("would show nothing")), messages(report));
			},
		},
		{
			name: "level 0 requires a preset; level 1 forbids Custom; levels 2 and 3 cap its nodes",
			run() {
				const defaults = (value: Json) => validate(value, ios());
				const circular = defaults({ families: ["accessoryCircular"], slots: [slot("Badge")] });
				expect(circular.errors[0]?.message.includes("presets") === true, messages(circular));
				equal(defaults({ families: ["accessoryCircular"], slots: [slot("Ring")] }).errors, []);

				const custom = slot("Custom");
				const medium = defaults({ families: ["systemMedium"], slots: [custom] });
				expect(medium.errors[0]?.message.includes("Custom is not allowed") === true, messages(medium));
				equal(medium.customTrees.length, 1);
				equal(defaults({ families: ["systemLarge"], slots: [custom] }).errors, []);

				const leaf: Json = { t: "Text", text: "x" };
				const big: Json = { c: "Custom", tree: { t: "VStack", children: Array.from({ length: 30 }, () => leaf) } };
				const tooBig = defaults({ families: ["systemLarge"], slots: [big] });
				expect(tooBig.errors[0]?.message.includes("31 nodes") === true, messages(tooBig));
				equal(defaults({ surface: "card", slots: [big] }).errors, []);
			},
		},
		{
			name: "long literal text warns about truncation",
			run() {
				const report = validator({ families: ["systemSmall"], slots: [{ c: "Quote", text: "word ".repeat(30) }] });
				equal(report.errors, []);
				expect(report.warnings.some((w) => w.message.includes("truncate")), messages(report));
			},
		},
		{
			name: "Custom trees are checked node by node",
			run() {
				const tree: Json = { t: "VStack", children: [{ t: "Txt", text: "a" }, { t: "Image" }, { t: "Text", text: "b", font: "huge" }] };
				const report = validator({ surface: "card", slots: [{ c: "Custom", tree }] });
				equal(
					[...new Set(report.errors.map((e) => e.path))].sort(),
					["/slots/0/tree/children/0/t", "/slots/0/tree/children/1/symbol", "/slots/0/tree/children/2/font"],
					messages(report),
				);
			},
		},
		{
			name: "the catalog text lists every component, the presets of template families and the sources",
			run() {
				const text = describeCatalog([], { levels: {} }, { widgets: true });
				for (const def of components) expect(text.includes(`- ${def.name}`), `missing ${def.name}`);
				expect(text.includes("presets: [Ring] [MetricTile] [Countdown]"), text);
				expect(text.includes("$health.stepsToday"), text);
				const small = describeCatalog(["systemSmall"], { levels: {} }, { widgets: true });
				expect(!small.includes("- Custom"), small);
				expect(!small.includes("ActionRow"), small);
			},
		},
		{
			name: "a button does exactly one thing; set needs a value",
			run() {
				const value: Json = {
					families: ["systemMedium"],
					slots: [
						{
							c: "ActionRow",
							actions: [
								{ title: "Both", url: "https://example.com", prompt: "hi" },
								{ title: "None" },
								{ title: "Set", set: "done" },
								{ title: "Bad key", set: "a-b", value: 1 },
							],
						},
					],
				};
				// Four buttons is also one too many.
				equal(
					validator(value).errors.map((e) => e.path),
					["/slots/0/actions", "/slots/0/actions/0", "/slots/0/actions/1", "/slots/0/actions/2/value", "/slots/0/actions/3/set"],
				);
			},
		},
		{
			name: "action IDs resolve to the published spec's buttons and $doc checklist rows",
			run() {
				const parsed = parseSpec({
					families: ["systemLarge"],
					slots: [
						{ c: "Checklist", items: "$doc.todo" },
						{
							c: "ActionRow",
							actions: [
								{ title: "Link", url: "https://example.com" },
								{ title: "Ask", prompt: "Plan my day" },
								{ title: "Done", set: "walked", value: true },
							],
						},
						{ c: "Checklist", items: "$reminders.open" },
					],
				});
				equal(specAction(parsed, "t0.2"), { kind: "toggle", key: "todo", index: 2 });
				equal(specAction(parsed, "a1.0"), undefined, "a link opens in place; it is not an action: ");
				equal(specAction(parsed, "a1.1"), { kind: "prompt", title: "Ask", prompt: "Plan my day" });
				equal(specAction(parsed, "a1.2"), { kind: "set", key: "walked", value: true });
				equal(specAction(parsed, "t2.0"), undefined, "reminder rows are named by reminder ID: ");
				equal(specAction(parsed, "r2.x-p.1A2B"), { kind: "completeReminder", id: "x-p.1A2B" });
				equal(specAction(parsed, "r0.x-p.1A2B"), undefined, "a $doc checklist has no reminders: ");
				equal(specAction(parsed, "r1.x"), undefined);
				equal(specAction(parsed, "a5.0"), undefined);
				equal(specAction(parsed, "x"), undefined);
			},
		},

		// HostTests
		{
			name: "publish writes the spec for the widget and reloads; unpublish removes it",
			async run() {
				const storage = new MemoryStorage();
				let reloads = 0;
				const host = iosHost({ storage, reload: () => reloads++ });
				const morning = spec("morning");
				await host.handle("ui.publish", { publishedId: "c7-s1", conversationId: 7, surfaceId: "s1", version: 3, spec: morning });
				const published = await host.surface("c7-s1");
				expect(published !== undefined, "not stored");
				equal(published.version, 3);
				equal(published.spec, morning);
				equal(published.dial, { systemMedium: 1, accessoryRectangular: 1 });
				equal((await host.published()).map((p) => p.publishedId), ["c7-s1"]);
				equal(reloads, 1);
				await host.handle("ui.unpublish", { publishedId: "c7-s1" });
				equal(await host.published(), []);
			},
		},
		{
			name: "publishing an invalid spec fails with its errors",
			async run() {
				const host = iosHost({ storage: new MemoryStorage() });
				const error = await host
					.handle("ui.publish", { publishedId: "c1-s1", conversationId: 1, surfaceId: "s1", version: 1, spec: { families: ["systemSmall"], slots: [] } })
					.then(
						() => undefined,
						(e: unknown) => e,
					);
				expect(error instanceof Error && error.message.startsWith("The spec is invalid: /slots"), String(error));
			},
		},
		{
			name: "values land in the store",
			async run() {
				const storage = new MemoryStorage();
				const host = iosHost({ storage });
				await host.handle("ui.values", { values: { nudge: "Walk", goal: 9000 } });
				equal(await host.values(), { nudge: "Walk", goal: 9000 });
			},
		},
		{
			name: "every validation is logged for tuning, with its Custom trees and errors",
			async run() {
				let tuned = 0;
				const host = iosHost({ tuning: () => tuned++ });
				const report = (await host.handle("ui.validate", { spec: { surface: "card", slots: [slot("Custom")] } })) as ValidationReport;
				equal(report.errors, []);
				equal(tuned, 1);
				await host.handle("ui.validate", { spec: { slots: [] } });
				equal(tuned, 2);
				// A family listed twice is only a warning; logging it must not trap.
				await host.handle("ui.validate", { spec: { families: ["systemMedium", "systemMedium"], slots: [{ c: "Quote", text: "Hi" }] } });
				equal(tuned, 3);
			},
		},
		{
			name: "previews draw no images here, and report the sources with no value",
			async run() {
				const host = iosHost();
				const result = (await host.handle("ui.preview", { spec: spec("morning"), appearances: ["light", "dark"], doc: { nudge: "Walk" } })) as {
					images: unknown[];
					missing: string[];
					errors: string[];
				};
				equal(result.images, []);
				// No HealthKit or EventKit here.
				equal(result.missing, ["calendar.next", "health.stepsToday"]);
				equal(result.errors, []);
			},
		},

		// NSH only: cards, and sources the platform cannot read.
		{
			name: "without widgets the catalog describes cards alone",
			async run() {
				const host = createSurfaceHost();
				const catalog = (await host.handle("ui.catalog", { families: ["systemSmall"] })) as { text: string; dial: Record<string, number> };
				expect(catalog.text.includes("- card — Chat card"), catalog.text);
				expect(!catalog.text.includes("systemSmall"), catalog.text);
				expect(!catalog.text.includes("$health.stepsToday"), "unreadable sources are not offered");
				expect(catalog.text.includes("$time.now"), catalog.text);
				expect(catalog.text.includes("- Custom"), "cards are Freeform by default");
				equal(catalog.dial, { card: 3 });
			},
		},
		{
			name: "without widgets a widget spec is an error at /surface; a card validates",
			async run() {
				const host = createSurfaceHost();
				const widget = (await host.handle("ui.validate", { spec: spec("morning") })) as ValidationReport;
				equal(widget.errors.map((e) => e.path), ["/surface"], messages(widget));
				const card = (await host.handle("ui.validate", { spec: spec("card"), docKeys: [] })) as ValidationReport;
				equal(card.errors, [], messages(card));
			},
		},
		{
			name: "without widgets publishing fails and says why",
			async run() {
				const host = createSurfaceHost({ storage: new MemoryStorage() });
				const error = await host.handle("ui.publish", { publishedId: "c1-s1", conversationId: 1, surfaceId: "s1", version: 1, spec: spec("card") }).then(
					() => undefined,
					(e: unknown) => e,
				);
				expect(error instanceof Error && error.message.includes("no Home Screen"), String(error));
			},
		},
		{
			name: "a source the platform cannot read exists, is unavailable, and warns where it is bound",
			async run() {
				const host = createSurfaceHost();
				equal(await host.handle("ui.source", { source: "health.stepsToday" }), {
					exists: true,
					kind: "number",
					permission: "health",
					authorization: "unavailable",
					value: null,
				});
				equal(await host.handle("ui.source", { source: "$doc.nudge" }), { exists: true, kind: "any", permission: "none", authorization: "notApplicable" });
				const unknown = (await host.handle("ui.source", { source: "$weather.today" })) as { exists: boolean; known: string[] };
				equal(unknown, { exists: false, known: ["$time.now", "$time.endOfDay"] });
				const report = (await host.handle("ui.validate", { spec: { surface: "card", slots: [{ c: "MetricTile", value: "$health.stepsToday", label: "Steps" }] } })) as ValidationReport;
				equal(report.errors, []);
				expect(report.warnings.some((w) => w.path === "/slots/0/value" && w.message.includes("cannot be read")), messages(report));
			},
		},
		{
			name: "a platform's sources authorize and read through deps",
			async run() {
				const asked: string[] = [];
				const sources: NativeSources = {
					available: (name) => name.startsWith("calendar."),
					authorize: async (name) => (asked.push(name), "granted"),
					read: async (names) => Object.fromEntries(names.map((name) => [name, name === "calendar.countToday" ? 3 : null])),
				};
				const host = createSurfaceHost({ sources });
				equal(await host.handle("ui.source", { source: "calendar.countToday" }), {
					exists: true,
					kind: "number",
					permission: "calendar",
					authorization: "granted",
					value: 3,
				});
				equal(asked, ["calendar.countToday"]);
				const preview = (await host.handle("ui.preview", {
					spec: { surface: "card", slots: [{ c: "MetricTile", value: "$calendar.countToday", label: "Events" }, { c: "Quote", text: "$doc.x" }] },
				})) as { missing: string[]; warnings: string[] };
				equal(preview.missing, ["doc.x"]);
			},
		},
		{
			name: "previews on NSH keep the validator's layout warnings",
			async run() {
				const host = createSurfaceHost();
				const preview = (await host.handle("ui.preview", { spec: { surface: "card", title: "x".repeat(50), slots: [{ c: "Quote", text: "Hi" }] } })) as {
					images: unknown[];
					warnings: string[];
				};
				equal(preview.images, []);
				equal(preview.warnings, ["/title: Keep the title under 40 characters; the widget picker truncates it"]);
			},
		},
		{
			name: "unknown handlers throw",
			async run() {
				const error = await createSurfaceHost()
					.handle("ui.nope", {})
					.then(
						() => undefined,
						(e: unknown) => e,
					);
				expect(error instanceof Error && error.message === "No UI handler named ui.nope", String(error));
				expect(component("Ring") !== undefined, "catalog");
			},
		},
	];
	return cases;
}

/** Runs every case; returns the failures. */
export async function runSurfaceCases(log: (line: string) => void = console.log): Promise<number> {
	const cases = createSurfaceCases(await loadFixtures());
	let failures = 0;
	for (const c of cases) {
		try {
			await c.run();
			log(`✓ ${c.name}`);
		} catch (error) {
			failures += 1;
			log(`✗ ${c.name}\n  ${error instanceof Error ? error.message.replaceAll("\n", "\n  ") : String(error)}`);
		}
	}
	log(`${cases.length - failures} passed, ${failures} failed`);
	return failures;
}

if ((import.meta as { main?: boolean }).main) {
	const failures = await runSurfaceCases();
	if (failures > 0) (globalThis as { process?: { exitCode?: number } }).process!.exitCode = 1;
}
