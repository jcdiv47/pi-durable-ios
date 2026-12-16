// Checks a spec against the catalog, the families' slot limits and the dial (Validation/Validator.swift). Errors make
// a spec unpublishable; warnings point at likely layout trouble (truncation, dropped slots). The messages are Swift's,
// word for word, so the model's experience is the same on iOS and NSH.

import { component, componentProp, components, layouts, paletteNames, primitiveModifiers, primitiveNode, primitiveNodes, summary, type PropDef, type PropType } from "./catalog";
import { parseDate } from "./dates";
import { customNodeBudget, dialLevel, levelName, presetText, presets, type GenerativityDial } from "./dial";
import { allFamilies, isFamily, slotLimit, widgetFamilies, type SurfaceFamily } from "./family";
import { asArray, asNumber, asObject, asString, characterCount, display, field, jsonText, typeName, type Json } from "./json";
import { bindingKind, isDoc, kindFits, parseBinding, source, type Binding } from "./sources";
import { parseSpec, schemaVersion, visibleSlots, refreshMinutes, type SurfaceSpec } from "./spec";

/** One problem, at a JSON Pointer into the spec (`/slots/1/goal`), worded for the model to fix. */
export type ValidationIssue = { path: string; message: string };

export type ValidationReport = {
	errors: ValidationIssue[];
	warnings: ValidationIssue[];
	/** Data sources the spec binds, e.g. `health.stepsToday`, `doc.nudge`. */
	sources: string[];
	/** Permissions the bound sources need (`health`, `calendar`, `reminders`). */
	permissions: string[];
	/** `Custom` trees as JSON, for the tuning log. */
	customTrees: string[];
};

export type ValidatorOptions = {
	dial?: GenerativityDial;
	/** Keys `set_value` has stored; a `$doc` binding to any other key warns. Undefined skips the check. */
	docKeys?: ReadonlySet<string>;
	/** Whether an SF Symbol name draws. iOS asks UIKit; NSH has no SF Symbols and accepts any name by default. */
	symbolExists?: (name: string) => boolean;
	/**
	 * Whether Home Screen and Lock Screen widgets exist here (iOS). Without them only cards are valid: a widget spec is
	 * an error at `/surface`, and its slots are checked as a card's.
	 */
	widgets?: boolean;
	/** Whether a native source can be read here; a binding to one that cannot warns. Undefined: all can (iOS). */
	sourceAvailable?: (name: string) => boolean;
};

const topLevelKeys = ["schema", "id", "title", "surface", "families", "layout", "slots", "tint", "tapAction", "refresh"];

export function validate(spec: Json, options: ValidatorOptions = {}): ValidationReport {
	const run = new Run({
		dial: options.dial ?? { levels: {} },
		docKeys: options.docKeys,
		symbolExists: options.symbolExists ?? ((name) => name.length > 0),
		widgets: options.widgets ?? true,
		sourceAvailable: options.sourceAvailable ?? (() => true),
	});
	run.check(spec);
	const report = run.report;
	report.sources = [...new Set(report.sources)].sort();
	report.permissions = [...new Set(report.permissions)].sort();
	return report;
}

type Settings = Required<Omit<ValidatorOptions, "docKeys">> & { docKeys?: ReadonlySet<string> };

const familyOrder = (families: ReadonlySet<SurfaceFamily>) => allFamilies.filter((f) => families.has(f)).join(", ");

class Run {
	report: ValidationReport = { errors: [], warnings: [], sources: [], permissions: [], customTrees: [] };
	constructor(readonly settings: Settings) {}

	error(path: string, message: string) {
		this.report.errors.push({ path, message });
	}
	warn(path: string, message: string) {
		this.report.warnings.push({ path, message });
	}

	check(spec: Json) {
		const fields = asObject(spec);
		if (fields === undefined) return this.error("", `The spec must be a JSON object, got ${typeName(spec)}`);
		for (const key of Object.keys(fields).sort()) {
			if (!topLevelKeys.includes(key)) {
				this.warn(`/${key}`, `Unknown key ${key} is ignored. Spec keys: ${[...topLevelKeys].sort().join(", ")}`);
			}
		}
		if (fields.schema !== undefined && asNumber(fields.schema) !== schemaVersion) this.error("/schema", `schema must be ${schemaVersion}`);
		if (fields.title !== undefined) {
			const text = asString(fields.title);
			if (text !== undefined) {
				if (characterCount(text) > 40) this.warn("/title", "Keep the title under 40 characters; the widget picker truncates it");
			} else this.error("/title", "title must be a string");
		}
		const surface = asString(fields.surface) ?? "widget";
		if (surface !== "widget" && surface !== "card") this.error("/surface", 'surface must be "widget" or "card"');
		let card = surface === "card";
		if (!card && !this.settings.widgets) {
			// NSH: no Home Screen or Lock Screen here, so a widget cannot show; check the rest as a card.
			if (surface === "widget") {
				this.error("/surface", 'This device has no Home Screen or Lock Screen widgets; only cards show. Use "surface": "card" (a card has no families)');
			}
			card = true;
		}
		// A widget spec read as a card on NSH already has its error; its families are not worth a second message.
		const families = this.checkFamilies(card && surface !== "card" ? undefined : fields.families, card);
		if (fields.layout !== undefined) {
			const layout = asString(fields.layout);
			if (layout === undefined || !layouts.includes(layout)) this.error("/layout", `layout must be one of ${layouts.join(", ")}`);
		}
		if (fields.tint !== undefined) this.checkLiteral(fields.tint, { kind: "color" }, "/tint");
		if (fields.tapAction !== undefined) this.checkTap(fields.tapAction);
		if (fields.refresh !== undefined) this.checkRefresh(fields.refresh);

		const slots = asArray(fields.slots);
		if (slots === undefined || slots.length === 0) {
			return this.error(
				"/slots",
				'slots must be a non-empty array of components, e.g. [{"c": "MetricTile", "value": "$health.stepsToday", "label": "Steps"}]',
			);
		}
		slots.forEach((slot, index) => this.checkSlot(slot, `/slots/${index}`, families));
		if (this.report.errors.length > 0) return;
		const parsed = parseSpec(spec);
		for (const family of families) this.checkFamily(family, parsed);
	}

	checkFamilies(value: Json | undefined, card: boolean): SurfaceFamily[] {
		if (card) {
			if (value !== undefined) this.warn("/families", "A card has no families; it is sized to the chat");
			return ["card"];
		}
		const names = widgetFamilies.join(", ");
		const list = asArray(value);
		if (list === undefined || list.length === 0) {
			this.error("/families", `A widget needs families: one or more of ${names}`);
			return [];
		}
		const families: SurfaceFamily[] = [];
		list.forEach((item, index) => {
			if (!isFamily(item) || item === "card") {
				this.error(`/families/${index}`, `Unknown family ${display(item)}. Families: ${names}`);
				return;
			}
			if (families.includes(item)) this.warn(`/families/${index}`, `${item} is listed twice`);
			else families.push(item);
		});
		return families;
	}

	checkTap(tap: Json) {
		const fields = asObject(tap);
		const shape = 'tapAction is {"url": "https://…"} or {"open": "conversation"}';
		if (fields === undefined || Object.keys(fields).length !== 1) return this.error("/tapAction", shape);
		if (fields.open !== undefined) {
			if (asString(fields.open) !== "conversation") this.error("/tapAction/open", 'open must be "conversation"');
		} else if (fields.url !== undefined) {
			this.checkLiteral(fields.url, { kind: "url" }, "/tapAction/url");
		} else {
			this.error("/tapAction", shape);
		}
	}

	checkRefresh(refresh: Json) {
		const fields = asObject(refresh);
		if (fields === undefined) return this.error("/refresh", 'refresh is {"native": "30m"}');
		if (fields.native !== undefined && refreshMinutes(asString(fields.native)) === undefined) {
			this.error("/refresh/native", 'native is a duration like "15m" or "2h" (at least 5 minutes)');
		}
		if (fields.agent !== undefined) {
			this.warn("/refresh/agent", "refresh.agent is not read; to refresh $doc values on a timetable, call schedule_task with a prompt that calls set_value");
		}
	}

	checkSlot(slot: Json, path: string, families: SurfaceFamily[]) {
		const object = asObject(slot);
		if (object === undefined) return this.error(path, `A slot is a component object like {"c": "Ring", …}, got ${typeName(slot)}`);
		const { c, families: only, ...props } = object;
		const names = components.map((c) => c.name).join(", ");
		const name = asString(c);
		if (name === undefined) return this.error(`${path}/c`, `Each slot needs "c": the component name (${names})`);
		const def = component(name);
		if (def === undefined) return this.error(`${path}/c`, `Unknown component ${name}. Components: ${names}`);
		if (only !== undefined) {
			const raw = asArray(only);
			const list = (raw ?? []).filter(isFamily);
			if (list.length === 0 || list.length !== raw?.length) {
				this.error(`${path}/families`, "A slot's families is a non-empty list of the spec's families");
			} else {
				for (const family of list) {
					if (!families.includes(family)) this.warn(`${path}/families`, `${family} is not one of the spec's families`);
				}
				for (const family of list) {
					if (!def.families.has(family)) {
						this.error(`${path}/families`, `${name} does not support ${family}; it supports ${familyOrder(def.families)}`);
					}
				}
			}
		}
		for (const prop of def.props) {
			if (prop.required && props[prop.name] === undefined) this.error(`${path}/${prop.name}`, `${name} needs ${prop.name} (${summary(prop.type)})`);
		}
		for (const key of Object.keys(props).sort()) {
			const prop = componentProp(def, key);
			if (prop === undefined) {
				this.error(`${path}/${key}`, `${name} has no prop ${key}. Its props: ${def.props.map((p) => p.name).join(", ")}`);
				continue;
			}
			this.checkValue(props[key]!, prop, `${path}/${key}`);
		}
		if (name === "Ring") {
			const goal = asNumber(props.goal);
			if (goal !== undefined && goal <= 0) this.error(`${path}/goal`, "goal must be greater than 0");
		}
		if (name === "ActionRow") this.checkActions(asArray(props.actions) ?? [], `${path}/actions`);
		if (name === "Custom" && props.tree !== undefined) this.report.customTrees.push(jsonText(props.tree));
	}

	/** Each button does exactly one thing. */
	checkActions(actions: Json[], path: string) {
		actions.forEach((action, index) => {
			const effects = ["url", "prompt", "set"].filter((key) => field(action, key) !== undefined);
			if (effects.length !== 1) {
				this.error(`${path}/${index}`, `A button needs exactly one of url, prompt or set, got ${effects.length === 0 ? "none" : effects.join(", ")}`);
			}
			const key = asString(field(action, "set"));
			if (key !== undefined) {
				if (!/^[A-Za-z0-9_]+$/.test(key)) this.error(`${path}/${index}/set`, "set is a $doc key: letters, digits and _");
				if (field(action, "value") === undefined) this.error(`${path}/${index}/value`, "A set button needs the value to store");
			} else if (field(action, "value") !== undefined) {
				this.warn(`${path}/${index}/value`, "value is only used by set buttons");
			}
		});
	}

	checkValue(value: Json, def: PropDef, path: string) {
		const binding = typeof value === "string" ? parseBinding(value) : undefined;
		if (typeof value === "string" && binding !== undefined) {
			if (!def.bindable) return this.error(path, `${def.name} takes a literal ${summary(def.type)}, not a data binding`);
			return this.checkBinding(binding, value, def.type, path);
		}
		this.checkLiteral(value, def.type, path);
	}

	checkBinding(binding: Binding, text: string, type: PropType, path: string) {
		const result = bindingKind(binding);
		if ("error" in result) return this.error(path, result.error);
		const { kind } = result;
		if (!kindFits(kind, type)) {
			return this.error(path, `${text} is ${kind === "item" ? "one item" : `a ${kind}`}, but this prop takes ${summary(type)}`);
		}
		this.report.sources.push(binding.source);
		if (isDoc(binding)) {
			const key = binding.source.slice(4);
			const keys = this.settings.docKeys;
			if (keys !== undefined && !keys.has(key)) {
				this.warn(path, `No value is stored under ${key} yet; set it with set_value or the widget shows a placeholder`);
			}
		} else {
			const permission = source(binding.source)?.permission;
			if (permission !== undefined && permission !== "none") this.report.permissions.push(permission);
			if (!this.settings.sourceAvailable(binding.source)) {
				this.warn(path, `$${binding.source} cannot be read on this device, so it shows a placeholder; use a $doc value you keep with set_value`);
			}
		}
	}

	checkLiteral(value: Json, type: PropType, path: string) {
		switch (type.kind) {
			case "number":
				if (asNumber(value) === undefined) this.error(path, `Expected a number, got ${typeName(value)}`);
				break;
			case "string":
				if (typeof value !== "string" && asNumber(value) === undefined) this.error(path, `Expected a string, got ${typeName(value)}`);
				break;
			case "text":
				if (typeof value !== "string" && asNumber(value) === undefined) this.error(path, `Expected a number or a string, got ${typeName(value)}`);
				break;
			case "bool":
				if (typeof value !== "boolean") this.error(path, `Expected true or false, got ${typeName(value)}`);
				break;
			case "date":
				if (typeof value !== "string" || parseDate(value) === undefined) {
					this.error(path, "Expected an ISO 8601 date-time with a UTC offset, e.g. 2026-10-27T09:30:00+08:00");
				}
				break;
			case "color":
				if (typeof value === "string") {
					if (!paletteNames.includes(value)) this.error(path, `Unknown color ${value}. Colors: ${paletteNames.join(", ")}`);
				} else this.error(path, "Expected a color name");
				break;
			case "symbol":
				if (typeof value === "string") {
					if (!this.settings.symbolExists(value)) this.error(path, `${value} is not an SF Symbol on this iPhone; try a common one like "star.fill"`);
				} else this.error(path, "Expected an SF Symbol name");
				break;
			case "url":
				if (typeof value !== "string" || !isAbsoluteURL(value)) this.error(path, "Expected an absolute URL");
				break;
			case "oneOf":
				if (typeof value !== "string" || !type.values.includes(value)) this.error(path, `Expected one of ${type.values.join(", ")}`);
				break;
			case "series": {
				const values = asArray(value) ?? asArray(field(value, "values"));
				if (values === undefined || values.some((v) => asNumber(v) === undefined)) {
					this.error(path, 'Expected an array of numbers, or {"values": [numbers], "labels": [strings]}');
				} else if (values.length < 2) {
					this.warn(path, "A series needs at least 2 values to draw");
				}
				break;
			}
			case "items": {
				const items = asArray(value);
				if (items === undefined) return this.error(path, "Expected an array of {title, subtitle?, date?, done?}");
				items.forEach((item, index) => {
					const fields = asObject(item);
					if (fields === undefined || asString(fields.title) === undefined) return this.error(`${path}/${index}`, "Each item needs a title");
					const date = fields.date;
					if (date !== undefined && (typeof date !== "string" || parseDate(date) === undefined)) {
						this.error(`${path}/${index}/date`, "Expected an ISO 8601 date-time");
					}
				});
				break;
			}
			case "stringList":
				if (!(asArray(value)?.every((v) => typeof v === "string") ?? false)) this.error(path, "Expected an array of strings");
				break;
			case "list": {
				const items = asArray(value);
				if (items === undefined) return this.error(path, `Expected an array of ${type.min}–${type.max} objects`);
				if (items.length < type.min || items.length > type.max) this.error(path, `Expected ${type.min}–${type.max} entries, got ${items.length}`);
				items.forEach((item, index) => {
					const object = asObject(item);
					if (object === undefined) return this.error(`${path}/${index}`, "Expected an object");
					for (const def of type.fields) {
						if (def.required && object[def.name] === undefined) this.error(`${path}/${index}/${def.name}`, `Needs ${def.name}`);
					}
					for (const key of Object.keys(object).sort()) {
						const def = type.fields.find((f) => f.name === key);
						if (def === undefined) {
							this.error(`${path}/${index}/${key}`, `Unknown field ${key}; fields are ${type.fields.map((f) => f.name).join(", ")}`);
							continue;
						}
						this.checkValue(object[key]!, def, `${path}/${index}/${key}`);
					}
				});
				break;
			}
			case "node":
				this.checkNode(value, path, 0);
				break;
			case "json":
				break;
		}
	}

	/** Returns the node count of the subtree. */
	checkNode(node: Json, path: string, depth: number): number {
		if (depth >= 12) {
			this.error(path, "Custom trees may nest at most 12 levels");
			return 1;
		}
		const types = primitiveNodes.map((n) => n.type).join(", ");
		const object = asObject(node);
		const type = asString(object?.t);
		if (object === undefined || type === undefined) {
			this.error(path, `A primitive node is {"t": type, …}; types: ${types}`);
			return 1;
		}
		const def = primitiveNode(type);
		if (def === undefined) {
			this.error(`${path}/t`, `Unknown primitive ${type}. Types: ${types}`);
			return 1;
		}
		const { t: _t, children, ...fields } = object;
		let count = 1;
		if (def.hasChildren) {
			const list = asArray(children);
			if (list !== undefined) list.forEach((child, index) => (count += this.checkNode(child, `${path}/children/${index}`, depth + 1)));
			else this.error(`${path}/children`, `${type} needs children: an array of nodes`);
		} else if (children !== undefined) {
			this.error(`${path}/children`, `${type} has no children`);
		}
		for (const prop of def.props) {
			if (prop.required && fields[prop.name] === undefined) this.error(`${path}/${prop.name}`, `${type} needs ${prop.name} (${summary(prop.type)})`);
		}
		for (const key of Object.keys(fields).sort()) {
			const prop = def.props.find((p) => p.name === key) ?? primitiveModifiers.find((p) => p.name === key);
			if (prop === undefined) {
				const known = [...def.props, ...primitiveModifiers].map((p) => p.name).join(", ");
				this.error(`${path}/${key}`, `${type} has no prop ${key}. Props: ${known}`);
				continue;
			}
			this.checkValue(fields[key]!, prop, `${path}/${key}`);
		}
		return count;
	}

	checkFamily(family: SurfaceFamily, spec: SurfaceSpec) {
		const level = dialLevel(this.settings.dial, family);
		const visible = visibleSlots(spec, family);
		const intended = spec.slots.map((slot, offset) => ({ slot, offset })).filter(({ slot }) => slot.families?.has(family) ?? true);
		for (const { slot, offset } of intended) {
			if (component(slot.component)?.families.has(family) === false) this.warn(`/slots/${offset}`, `${slot.component} is skipped in ${family}, which it does not support`);
		}
		if (visible.length === 0) {
			return this.error("/families", `${family} would show nothing: none of its slots support it. Add a slot for it, or drop the family`);
		}
		const limit = slotLimit(family);
		if (limit !== undefined) {
			const fitting = intended.filter(({ slot }) => component(slot.component)?.families.has(family) === true);
			if (fitting.length > limit) {
				const plural = limit === 1 ? "" : "s";
				const dropped = fitting
					.slice(limit)
					.map(({ slot, offset }) => `${slot.component} (/slots/${offset})`)
					.join(", ");
				if (spec.slots.length > limit && spec.families.length === 1) {
					this.error("/slots", `${family} allows ${limit} slot${plural}, got ${fitting.length}`);
				} else {
					this.warn("/slots", `${family} shows only its first ${limit} slot${plural}; it drops ${dropped}. Limit slots to families with "families": [...]`);
				}
			}
		}
		if (level === 0) {
			const arrangement = visible.map((slot) => slot.component);
			const fits = presets[family].some((preset) => preset.length === arrangement.length && preset.every((name, i) => name === arrangement[i]));
			if (!fits) {
				this.error(
					"/slots",
					`${family} is at level 0 (Template): its slots must be one of these presets, in order: ${presetText(family)}. Got [${arrangement.join(", ")}]`,
				);
			}
		}
		for (const slot of visible) {
			if (slot.component !== "Custom") continue;
			const budget = customNodeBudget(level);
			if (budget === 0) {
				this.error(
					`/slots/${slot.index}`,
					`Custom is not allowed in ${family} at level ${level} (${levelName(level)}); use components${spec.families.length > 1 ? ", or limit the Custom slot to other families" : ""}`,
				);
			} else if (slot.props.tree !== undefined) {
				const nodes = new Run(this.settings).checkNode(slot.props.tree, "", 0);
				if (nodes > budget) {
					this.error(`/slots/${slot.index}/tree`, `This Custom tree has ${nodes} nodes; ${family} at level ${level} (${levelName(level)}) allows ${budget}`);
				}
			}
		}
		this.checkText(family, spec);
	}

	/** Literal text longer than the component's budget for the family likely truncates. */
	checkText(family: SurfaceFamily, spec: SurfaceSpec) {
		for (const slot of visibleSlots(spec, family)) {
			const budget = component(slot.component)?.textBudget[family];
			if (budget === undefined) continue;
			for (const key of ["text", "label", "title", "caption", "value"]) {
				const text = asString(slot.props[key]);
				if (text === undefined || parseBinding(text) !== undefined) continue;
				const count = characterCount(text);
				if (count > budget) this.warn(`/slots/${slot.index}/${key}`, `${count} characters will likely truncate in ${family} (about ${budget} fit)`);
			}
		}
	}
}

/** `URL(string:)?.scheme != nil`: a scheme and no spaces. */
export const isAbsoluteURL = (text: string): boolean => /^[A-Za-z][A-Za-z0-9+.-]*:[^\s]*$/.test(text);
