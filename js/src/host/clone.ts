// `structuredClone` for hosts without one: JavaScriptCore's JSContext (polyfills.ts) and NSH's QuickJS (nsh.ts).

type DOMExceptionLike = new (message: string, name: string) => Error;

export function cloneValue(value: unknown, seen: Map<object, unknown>, DOMExceptionClass: DOMExceptionLike = DOMException): unknown {
	if (typeof value !== "object" || value === null) {
		if (typeof value === "function" || typeof value === "symbol") {
			throw new DOMExceptionClass(`${String(value)} could not be cloned.`, "DataCloneError");
		}
		return value;
	}
	const existing = seen.get(value);
	if (existing !== undefined) return existing;
	if (value instanceof Date) return new Date(value.getTime());
	if (value instanceof RegExp) return new RegExp(value.source, value.flags);
	if (value instanceof ArrayBuffer) {
		const copy = value.slice(0);
		seen.set(value, copy);
		return copy;
	}
	if (ArrayBuffer.isView(value)) {
		const ctor = value.constructor as new (buffer: ArrayBuffer, offset: number, length: number) => ArrayBufferView;
		const buffer = cloneValue(value.buffer, seen, DOMExceptionClass) as ArrayBuffer;
		const length = value instanceof DataView ? value.byteLength : (value as unknown as { length: number }).length;
		const copy = new ctor(buffer, value.byteOffset, length);
		seen.set(value, copy);
		return copy;
	}
	if (value instanceof Map) {
		const copy = new Map();
		seen.set(value, copy);
		for (const [k, v] of value) copy.set(cloneValue(k, seen, DOMExceptionClass), cloneValue(v, seen, DOMExceptionClass));
		return copy;
	}
	if (value instanceof Set) {
		const copy = new Set();
		seen.set(value, copy);
		for (const v of value) copy.add(cloneValue(v, seen, DOMExceptionClass));
		return copy;
	}
	if (value instanceof Error) {
		const copy = new (value.constructor as ErrorConstructor)(value.message);
		seen.set(value, copy);
		if (value.stack !== undefined) copy.stack = value.stack;
		if ("cause" in value) copy.cause = cloneValue(value.cause, seen, DOMExceptionClass);
		return copy;
	}
	if (value instanceof Boolean || value instanceof Number || value instanceof String) {
		return Object(value.valueOf());
	}
	if (Array.isArray(value)) {
		const copy: unknown[] = new Array(value.length);
		seen.set(value, copy);
		for (let i = 0; i < value.length; i++) if (i in value) copy[i] = cloneValue(value[i], seen, DOMExceptionClass);
		return copy;
	}
	const proto = Object.getPrototypeOf(value);
	if (proto !== Object.prototype && proto !== null) {
		// Class instances clone as plain objects of their own enumerable properties, as in browsers.
		if (typeof (value as { then?: unknown }).then === "function" || value instanceof Promise || value instanceof WeakMap) {
			throw new DOMExceptionClass("Value could not be cloned.", "DataCloneError");
		}
	}
	const copy: Record<string, unknown> = {};
	seen.set(value, copy);
	for (const key of Object.keys(value)) copy[key] = cloneValue((value as Record<string, unknown>)[key], seen, DOMExceptionClass);
	return copy;
}
