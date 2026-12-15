// The NSH app's host (mobile/): QuickJS there already has timers, fetch, streams, URL, TextEncoder, crypto and
// AbortController, so none of polyfills.ts runs. This installs what is left before any app module reads it:
// `globalThis.__native` with the few bindings the harness calls, forwarding to the host the TSX app sets with
// `setHost`, and what NSH's QuickJS lacks and the packages use: `structuredClone`, `Intl.Segmenter` (pi-durable's search)
// and `Intl.Locale` (chord's surfaces, for text direction).

import { cloneValue } from "./clone.ts";
import { type KeySource, keyedFetch } from "./keys.ts";
// Only types from native.ts: it reads `globalThis.__native` when it runs, so this module must not import it.
import type { HostCallbacks, NativeBindings, NativeSqliteValue } from "./native.ts";

/** What the NSH app gives the harness. Everything else `NativeBindings` lists, NSH's own globals provide. */
export interface NshHost {
	/** One event from the harness (`opened`, `conversation`, `approvals`, `mcp`, ...). */
	emit(event: Record<string, unknown>): void;
	networkOnline(): boolean;
	/** Bytes of a file shipped with the app, by plain name; null when missing. */
	readResource(name: string): Uint8Array | null;
	/** Answers a `hostCall` (settings, skills, notifications, ...); rejects with what the model should read. */
	hostCall(name: string, args: unknown): Promise<unknown>;
	/** API keys from the app's secure storage, swapped for their placeholders in requests (keys.ts). */
	readonly keys: KeySource;
	/** Opens (creating if needed) a SQLite database file, in WAL mode with `synchronous = NORMAL`. */
	openSqlite(path: string): SqliteConnection;
}

/** A synchronous SQLite connection; `host/sqlite.ts` adds chord's promise and transaction contract on top. */
export interface SqliteConnection {
	exec(sql: string): void;
	/** Rows changed. */
	run(sql: string, params: SqliteBinding[]): number;
	/** Rows as objects by column; BLOBs are not used by the harness. */
	all(sql: string, params: SqliteBinding[]): Record<string, unknown>[];
	close(): void;
}

export type SqliteBinding = null | number | string;

let host: NshHost | undefined;

/** Connects the harness to the app. Call it before `PiRuntime.open`. */
export function setHost(next: NshHost): void {
	host = next;
}

function current(): NshHost {
	if (host === undefined) throw new Error("The NSH host is not set; call setHost before PiRuntime.open");
	return host;
}

function unavailable(name: string): never {
	throw new Error(`${name} is provided by NSH's own globals, not __native`);
}

const g = globalThis as Record<string, unknown>;

// NSH defines a global `Buffer`; the provider SDKs test `typeof Buffer` and would take their Node paths with it.
if ("Buffer" in g) delete g.Buffer;

if (typeof g.structuredClone !== "function") {
	Object.defineProperty(globalThis, "structuredClone", {
		value: (value: unknown) => cloneValue(value, new Map()),
		writable: true,
		configurable: true,
		enumerable: false,
	});
}

const connections = new Map<number, SqliteConnection>();
let nextConnection = 1;

function connection(handle: number): SqliteConnection {
	const found = connections.get(handle);
	if (found === undefined) throw new Error("SQLite database is closed");
	return found;
}

function bind(params: NativeSqliteValue[]): SqliteBinding[] {
	return params.map((value) => {
		if (typeof value === "bigint") {
			if (value > BigInt(Number.MAX_SAFE_INTEGER) || value < BigInt(Number.MIN_SAFE_INTEGER)) {
				throw new RangeError(`SQLite cannot bind ${value} without losing precision`);
			}
			return Number(value);
		}
		if (value instanceof Uint8Array) throw new TypeError("SQLite BLOB bindings are not supported in the NSH host");
		return value;
	});
}

// ---- Intl ------------------------------------------------------------------

const intl = Intl as unknown as Record<string, unknown>;

// Words: runs of letters, marks and digits; a CJK ideograph or kana is a word of its own, as ICU's dictionaries would
// split it into words of one or more characters. Search tokenizes with it, so a query and a document split alike.
const WORD = /[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}]|[\p{L}\p{M}\p{N}]+|[^\p{L}\p{M}\p{N}]+/gu;
const WORD_LIKE = /[\p{L}\p{N}]/u;

class SegmenterPolyfill {
	readonly #granularity: string;
	constructor(_locales?: string | string[], options?: { granularity?: string }) {
		this.#granularity = options?.granularity ?? "grapheme";
	}
	segment(input: string): Iterable<{ segment: string; index: number; input: string; isWordLike?: boolean }> {
		const granularity = this.#granularity;
		return {
			*[Symbol.iterator]() {
				if (granularity === "word") {
					for (const match of input.matchAll(WORD)) {
						yield { segment: match[0], index: match.index, input, isWordLike: WORD_LIKE.test(match[0]) };
					}
					return;
				}
				let index = 0;
				for (const segment of granularity === "sentence" ? input.split(/(?<=[.!?。！？]\s*)/u) : Array.from(input)) {
					yield { segment, index, input };
					index += segment.length;
				}
			},
		};
	}
	resolvedOptions() {
		return { locale: "en", granularity: this.#granularity };
	}
}

// The likely script of the languages written right to left; every other language maximizes to a left-to-right one.
const RTL_LANGUAGES: Record<string, string> = { ar: "Arab", fa: "Arab", ur: "Arab", ps: "Arab", sd: "Arab", ug: "Arab", ckb: "Arab", he: "Hebr", iw: "Hebr", yi: "Hebr", dv: "Thaa", syr: "Syrc", nqo: "Nkoo" };

class LocalePolyfill {
	readonly baseName: string;
	readonly language: string;
	readonly script: string | undefined;
	readonly region: string | undefined;
	constructor(tag: string) {
		const [canonical] = Intl.getCanonicalLocales(tag);
		this.baseName = canonical ?? tag;
		const parts = this.baseName.split("-");
		this.language = parts[0]!;
		this.script = parts.find((part, i) => i > 0 && part.length === 4);
		this.region = parts.find((part, i) => i > 0 && (part.length === 2 || /^\d{3}$/.test(part)));
	}
	maximize(): LocalePolyfill {
		if (this.script !== undefined) return this;
		const script = RTL_LANGUAGES[this.language] ?? (this.language === "zh" ? "Hans" : this.language === "ja" ? "Jpan" : this.language === "ko" ? "Kore" : "Latn");
		return new LocalePolyfill([this.language, script, this.region].filter(Boolean).join("-"));
	}
	toString(): string {
		return this.baseName;
	}
}

if (intl.Segmenter === undefined) Object.defineProperty(Intl, "Segmenter", { value: SegmenterPolyfill, writable: true, configurable: true });
if (intl.Locale === undefined) Object.defineProperty(Intl, "Locale", { value: LocalePolyfill, writable: true, configurable: true });

// ---- fetch -----------------------------------------------------------------
// Wrapped before any package captures it, so the provider SDKs and the tools all send keys through keys.ts.

const nshFetch = globalThis.fetch.bind(globalThis);
globalThis.fetch = keyedFetch(nshFetch, {
	apiKey: (service) => current().keys.apiKey(service),
	hosts: (service) => current().keys.hosts(service),
});

// ---- __native ---------------------------------------------------------------

const bindings: NativeBindings = {
	log: (level, message) => (level === "error" ? console.error(message) : console.log(message)),
	setTimer: () => unavailable("setTimer"),
	clearTimer: () => unavailable("clearTimer"),
	now: () => performance.now(),
	randomFill: (bytes) => void crypto.getRandomValues(bytes as Uint8Array<ArrayBuffer>),
	utf8Encode: (text) => new TextEncoder().encode(text),
	utf8Decode: (bytes, fatal) => {
		try {
			return new TextDecoder("utf-8", { fatal }).decode(bytes);
		} catch {
			return null;
		}
	},
	fetchStart: () => unavailable("fetchStart"),
	fetchCancel: () => unavailable("fetchCancel"),
	sqliteOpen: (path) => {
		const handle = nextConnection++;
		connections.set(handle, current().openSqlite(path));
		return handle;
	},
	sqliteExec: (handle, sql) => connection(handle).exec(sql),
	sqliteRun: (handle, sql, params) => connection(handle).run(sql, bind(params)),
	sqliteGet: (handle, sql, params) => connection(handle).all(sql, bind(params))[0] as Record<string, NativeSqliteValue> | undefined,
	sqliteAll: (handle, sql, params) => connection(handle).all(sql, bind(params)) as Record<string, NativeSqliteValue>[],
	sqliteClose: (handle) => {
		connection(handle).close();
		connections.delete(handle);
	},
	networkOnline: () => current().networkOnline(),
	readResource: (name) => current().readResource(name),
	emit: (json) => current().emit(JSON.parse(json) as Record<string, unknown>),
	hostCall: (id, name, json) => {
		let answer: Promise<unknown>;
		try {
			answer = current().hostCall(name, JSON.parse(json));
		} catch (error) {
			answer = Promise.reject(error);
		}
		// `__piHost` is set by runtime-nsh.ts once hostcall.ts has loaded.
		const settle = (ok: boolean, text: string) => (g.__piHost as HostCallbacks).hostResult(id, ok, text);
		answer.then(
			(result) => settle(true, JSON.stringify(result ?? null)),
			(error: unknown) => settle(false, error instanceof Error ? error.message : String(error)),
		);
	},
};

g.__native = bindings;
