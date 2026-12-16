// API keys for the NSH host, as Swift's FetchBridge (Packages/PiRuntime/Sources/PiRuntime/FetchBridge.swift) does them
// on iOS: the harness only ever holds a placeholder (`pi-host-key:<service>`, models.ts); the fetch below puts the real
// key in its place in a header value or a URL query value, read from the app's secure storage at that moment, and only
// for requests to that service's own hosts. A placeholder bound for another host fails the request.

const PREFIX = "pi-host-key:";
const PLACEHOLDER = /pi-host-key:([A-Za-z0-9_-]+)/g;

/** Hosts each built-in service's key may be sent to. */
export const allowedKeyHosts: Readonly<Record<string, readonly string[]>> = {
	anthropic: ["api.anthropic.com"],
	brave: ["api.search.brave.com"],
	deepseek: ["api.deepseek.com"],
	openai: ["api.openai.com"],
	openrouter: ["openrouter.ai"],
};

export interface KeySource {
	/** The service's key, or undefined when the user saved none. */
	apiKey(service: string): string | undefined;
	/** Extra hosts: the custom endpoint's (`custom`) and each MCP server's (`mcp-<id>`). */
	hosts(service: string): readonly string[];
}

export class KeyError extends Error {
	override name = "KeyError";
}

function hostsFor(service: string, source: KeySource): readonly string[] {
	return [...(allowedKeyHosts[service] ?? []), ...source.hosts(service)].map((host) => host.toLowerCase());
}

/** Replaces every placeholder in `value`, or throws when one names a service whose key may not go to `host`. */
export function substituteKeys(value: string, host: string, source: KeySource, encode: (key: string) => string = (key) => key): string {
	if (!value.includes(PREFIX)) return value;
	return value.replace(PLACEHOLDER, (_, service: string) => {
		if (!hostsFor(service, source).includes(host.toLowerCase())) {
			throw new KeyError(`The ${service} key may not be sent to ${host}`);
		}
		const key = source.apiKey(service);
		if (key === undefined || key === "") throw new KeyError(`No ${service} key is saved. Add it in Settings.`);
		return encode(key);
	});
}

type Fetch = typeof fetch;

/**
 * `fetch` with placeholders in header values and the URL's query replaced by keys. A request that carries a key does
 * not follow redirects: a redirect could take the key to another host.
 */
export function keyedFetch(inner: Fetch, source: KeySource): Fetch {
	return (async (input: RequestInfo | URL, init?: RequestInit) => {
		const original = input instanceof Request ? input : undefined;
		const url = new URL(original?.url ?? String(input));
		const headers = new Headers(init?.headers ?? original?.headers);
		let changed = false;
		const substituted = new Headers();
		headers.forEach((value, name) => {
			const next = substituteKeys(value, url.hostname, source);
			if (next !== value) changed = true;
			substituted.set(name, next);
		});
		const decodedQuery = url.search.replaceAll(/pi-host-key%3A/gi, PREFIX);
		if (decodedQuery.includes(PREFIX)) {
			url.search = substituteKeys(decodedQuery, url.hostname, source, (key) => encodeURIComponent(key));
			changed = true;
		}
		if (!changed) return inner(input, init);
		const keyed: RequestInit = { ...init, headers: substituted, redirect: "error" };
		return original === undefined ? inner(url.href, keyed) : inner(new Request(url.href, new Request(original, keyed)));
	}) as Fetch;
}
