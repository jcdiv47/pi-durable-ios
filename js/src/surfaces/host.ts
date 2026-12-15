// Answers the JS UI tools (`js/src/app/surfaces.ts`) where Swift's `SurfaceHost` (Host/SurfaceHost.swift) does not
// run: one handler per `hostCall` name, JSON in and out. What differs by platform comes in through `deps`.
//
// What NSH cannot do the way iOS does, and what it does instead:
// - `ui.preview` draws no PNGs (there is no off-screen renderer in JS). It returns no images; its `warnings` are the
//   validator's (truncation, dropped slots) in place of the rendered overflow check, which iOS only runs for widget
//   families anyway (a card's height is its content's).
// - Widgets exist only on iOS. With `widgets: false` the catalog and the validator know cards alone, and
//   `ui.publish` fails with a message the model can act on.
// - Native sources (HealthKit, EventKit) come from `deps.sources`; without it, or for a source it cannot read, a
//   binding reports `authorization: "unavailable"` and shows a placeholder instead of failing.

import { describeCatalog } from "./catalog-text";
import { resolve, surfaceData } from "./data";
import { formatDate } from "./dates";
import { dialRecord, type GenerativityDial } from "./dial";
import { allFamilies, isFamily, type SurfaceFamily } from "./family";
import { asArray, asNumber, asObject, asString, field, normalize, type Json, type JsonObject } from "./json";
import { isDoc, parseBinding, source as findSource, sources, type Source } from "./sources";
import { parseSpec, visibleSlots } from "./spec";
import { validate, type ValidationReport } from "./validator";

/** A key-value store for what the host keeps: published surfaces and `$doc` values. */
export type SurfaceStorage = {
	load(key: string): Promise<string | null>;
	save(key: string, value: string): Promise<void>;
	remove(key: string): Promise<void>;
};

/** iOS's `NativeData.Authorization`, plus `unavailable`: the platform has no such data (HealthKit on Android). */
export type Authorization = "granted" | "denied" | "notDetermined" | "unknown" | "notApplicable" | "unavailable";

/** Native data the platform reads for `$health.*`, `$calendar.*`, `$reminders.*`. */
export type NativeSources = {
	/** Whether this platform can read `name` at all (e.g. `health.stepsToday`). */
	available(name: string): boolean;
	/** Asks for the permission `name` needs if it was never asked, then reports the state. */
	authorize(name: string): Promise<Authorization>;
	/** Values for `names`; a source without permission or data is simply missing. */
	read(names: readonly string[]): Promise<Record<string, Json>>;
};

export type TuningEvent = {
	kind: "validated" | "published";
	families: string[];
	levels: Record<string, number>;
	errors?: string[];
	customTrees?: string[];
	customFamilies?: string[];
	detail?: string;
};

export type SurfaceHostDeps = {
	/** Where published surfaces and `$doc` values persist. Without one, publishing and values fail as iOS does without its App Group. */
	storage?: SurfaceStorage;
	/** Whether Home Screen and Lock Screen widgets exist (iOS). False on NSH: chat cards are what render. */
	widgets?: boolean;
	/** Native data; absent: only `$time.*` and `$doc.*` resolve. */
	sources?: NativeSources;
	/** The generativity dial, read on every call so Settings changes apply to the next tool call. */
	dial?: () => GenerativityDial;
	/** Whether an SF Symbol name draws. Absent: any non-empty name (NSH maps symbols to its own icons). */
	symbolExists?: (name: string) => boolean;
	/** After a publish, unpublish or values write: what shows surfaces should reload them. */
	reload?: () => void;
	/** The tuning log: every validation and every publish. */
	tuning?: (event: TuningEvent) => void;
	/** The clock, for tests. */
	now?: () => Date;
};

export type PublishedSurface = {
	/** `c<conversationId>-<surfaceId>`: unique across forks that share a surface ID. */
	publishedId: string;
	conversationId: number;
	surfaceId: string;
	version: number;
	publishedAt: string;
	/** The dial level of each family when it was published. */
	dial: Record<string, number>;
	spec: Json;
};

export type SurfaceHost = {
	handlers: Set<string>;
	handle(name: string, args: unknown): Promise<unknown>;
	/** A published surface, as the store holds it. */
	surface(publishedId: string): Promise<PublishedSurface | undefined>;
	/** Every published surface, newest first. */
	published(): Promise<PublishedSurface[]>;
	/** The `$doc` values last written with `ui.values`. */
	values(): Promise<Record<string, Json>>;
};

export class SurfaceHostError extends Error {
	override name = "SurfaceHostError";
}

export const surfaceHandlers = ["ui.catalog", "ui.validate", "ui.preview", "ui.publish", "ui.unpublish", "ui.values", "ui.source"] as const;

const indexKey = "surfaces/index.json";
const valuesKey = "snapshots/values.json";
/** IDs are `c<n>-<surfaceId>`; anything path-like is flattened so it cannot leave the directory. */
const surfaceKey = (publishedId: string) => `surfaces/${publishedId.replace(/[^\p{L}\p{N}_-]/gu, "_")}.json`;

const pretty = (value: unknown) => JSON.stringify(value, null, 2);

function parse<T>(text: string | null): T | undefined {
	if (text === null) return undefined;
	try {
		return JSON.parse(text) as T;
	} catch {
		return undefined;
	}
}

export function createSurfaceHost(deps: SurfaceHostDeps = {}): SurfaceHost {
	const widgets = deps.widgets ?? false;
	const dial = () => deps.dial?.() ?? { levels: {} };
	const now = () => deps.now?.() ?? new Date();
	const available = (name: string) => findSource(name)?.permission === "none" || (deps.sources?.available(name) ?? false);
	const families = widgets ? allFamilies : allFamilies.filter((f) => f === "card");
	const options = (docKeys?: ReadonlySet<string>) => ({ dial: dial(), docKeys, symbolExists: deps.symbolExists, widgets, sourceAvailable: available });
	const familyList = (value: Json | undefined): SurfaceFamily[] => (asArray(value) ?? []).filter(isFamily).filter((f) => families.includes(f));
	const storage = (message: string) => {
		if (deps.storage === undefined) throw new SurfaceHostError(message);
		return deps.storage;
	};

	async function readNative(names: readonly string[]): Promise<Record<string, Json>> {
		const native = names.filter((name) => !name.startsWith("doc.") && !name.startsWith("time.") && available(name));
		if (native.length === 0 || deps.sources === undefined) return {};
		try {
			const values = await deps.sources.read(native);
			return Object.fromEntries(Object.entries(values).filter(([name]) => native.includes(name)));
		} catch {
			return {};
		}
	}

	function catalog(args: Json) {
		const level = dial();
		return { text: describeCatalog(familyList(field(args, "families")), level, { widgets, sourceAvailable: available }), dial: dialRecord(level, families) };
	}

	function check(spec: Json, docKeys: Json | undefined): ValidationReport {
		const keys = asArray(docKeys);
		const report = validate(spec, options(keys === undefined ? undefined : new Set(keys.map(asString).filter((k): k is string => k !== undefined))));
		const parsed = parseSpec(spec);
		const level = dial();
		deps.tuning?.({
			kind: "validated",
			families: parsed.families,
			levels: dialRecord(level, parsed.families),
			errors: report.errors.map((e) => `${e.path}: ${e.message}`),
			customTrees: report.customTrees,
			customFamilies: parsed.families.filter((f) => visibleSlots(parsed, f).some((slot) => slot.component === "Custom")),
		});
		return report;
	}

	async function preview(args: Json) {
		const raw = field(args, "spec");
		if (raw === undefined) throw new SurfaceHostError("preview needs a spec");
		const report = validate(raw, options());
		// `families`, `appearances` and `images` choose what iOS draws; nothing is drawn here.
		const data = surfaceData({ native: await readNative(report.sources), doc: asObject(field(args, "doc")) ?? {}, now: now() });
		const missing = report.sources.filter((name) => resolve(data, `$${name}`) === undefined);
		return {
			// No off-screen renderer here: nothing to look at, so rely on the errors and warnings.
			images: [] as { family: string; appearance: string; png: string; width: number; height: number }[],
			warnings: report.warnings.map((w) => `${w.path}: ${w.message}`),
			missing,
			errors: report.errors.map((e) => `${e.path}: ${e.message}`),
		};
	}

	async function index(store: SurfaceStorage): Promise<string[]> {
		return (parse<string[]>(await store.load(indexKey)) ?? []).filter((id) => typeof id === "string");
	}

	async function publish(args: Json) {
		if (!widgets) throw new SurfaceHostError("This device has no Home Screen or Lock Screen widgets; a card already shows in the chat");
		const store = storage("The surface store is unavailable, so widgets cannot read surfaces");
		const spec = field(args, "spec");
		const publishedId = asString(field(args, "publishedId"));
		const surfaceId = asString(field(args, "surfaceId"));
		const conversationId = asNumber(field(args, "conversationId"));
		const version = asNumber(field(args, "version"));
		if (spec === undefined || publishedId === undefined || surfaceId === undefined || conversationId === undefined || version === undefined) {
			throw new SurfaceHostError("publish needs publishedId, surfaceId, conversationId, version and spec");
		}
		const report = validate(spec, options());
		if (report.errors.length > 0) {
			throw new SurfaceHostError(`The spec is invalid: ${report.errors.map((e) => `${e.path}: ${e.message}`).join("; ")}`);
		}
		const parsed = parseSpec(spec);
		const level = dial();
		const record: PublishedSurface = {
			publishedId,
			conversationId: Math.trunc(conversationId),
			surfaceId,
			version: Math.trunc(version),
			publishedAt: formatDate(now()),
			dial: dialRecord(level, parsed.families),
			spec,
		};
		await store.save(surfaceKey(publishedId), pretty(record));
		const ids = await index(store);
		if (!ids.includes(publishedId)) await store.save(indexKey, JSON.stringify([...ids, publishedId]));
		deps.reload?.();
		deps.tuning?.({ kind: "published", families: parsed.families, levels: dialRecord(level, parsed.families), detail: `${publishedId} v${record.version}` });
		return { publishedId, families: parsed.families };
	}

	async function unpublish(args: Json) {
		const publishedId = asString(field(args, "publishedId"));
		if (deps.storage === undefined || publishedId === undefined) throw new SurfaceHostError("unpublish needs publishedId");
		const store = deps.storage;
		await store.remove(surfaceKey(publishedId));
		const ids = await index(store);
		if (ids.includes(publishedId)) await store.save(indexKey, JSON.stringify(ids.filter((id) => id !== publishedId)));
		deps.reload?.();
		return { removed: true };
	}

	async function values(args: Json) {
		const store = storage("The surface store is unavailable");
		await store.save(valuesKey, pretty({ values: asObject(field(args, "values")) ?? {}, updatedAt: formatDate(now()) }));
		deps.reload?.();
		return { written: true };
	}

	async function sourceInfo(args: Json) {
		const text = asString(field(args, "source"));
		const binding = text === undefined ? undefined : parseBinding(text.startsWith("$") ? text : `$${text}`);
		if (binding === undefined) throw new SurfaceHostError("source must look like $health.stepsToday");
		if (isDoc(binding)) return { exists: true, kind: "any", permission: "none", authorization: "notApplicable" };
		const found: Source | undefined = findSource(binding.source);
		if (found === undefined) return { exists: false, known: sources.filter((s) => available(s.name)).map((s) => `$${s.name}`) };
		const describe = { exists: true, kind: found.kind, permission: found.permission };
		if (!available(found.name)) return { ...describe, authorization: "unavailable" satisfies Authorization, value: null };
		let authorization: Authorization = "notApplicable";
		if (found.permission !== "none" && deps.sources !== undefined) {
			try {
				authorization = await deps.sources.authorize(found.name);
			} catch {
				authorization = "unknown";
			}
		}
		const value = (await readNative([found.name]))[found.name];
		return { ...describe, authorization, value: value ?? null };
	}

	return {
		handlers: new Set<string>(surfaceHandlers),
		async handle(name, input) {
			const args = normalize(input);
			switch (name) {
				case "ui.catalog":
					return catalog(args);
				case "ui.validate":
					return check(field(args, "spec") ?? null, field(args, "docKeys"));
				case "ui.preview":
					return preview(args);
				case "ui.publish":
					return publish(args);
				case "ui.unpublish":
					return unpublish(args);
				case "ui.values":
					return values(args);
				case "ui.source":
					return sourceInfo(args);
				default:
					throw new SurfaceHostError(`No UI handler named ${name}`);
			}
		},
		async surface(publishedId) {
			if (deps.storage === undefined) return undefined;
			return parse<PublishedSurface>(await deps.storage.load(surfaceKey(publishedId)));
		},
		async published() {
			if (deps.storage === undefined) return [];
			const store = deps.storage;
			const all = await Promise.all((await index(store)).map(async (id) => parse<PublishedSurface>(await store.load(surfaceKey(id)))));
			return all.filter((s): s is PublishedSurface => s !== undefined).sort((a, b) => Date.parse(b.publishedAt) - Date.parse(a.publishedAt));
		},
		async values() {
			if (deps.storage === undefined) return {};
			const stored = parse<{ values?: unknown }>(await deps.storage.load(valuesKey));
			return (asObject(stored?.values as Json | undefined) ?? {}) as JsonObject;
		},
	};
}
