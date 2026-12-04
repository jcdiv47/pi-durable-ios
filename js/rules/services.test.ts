// serviceFetch keeps keys where Swift can put them: a header or the URL query.

import { expect, test } from "bun:test";
import { serviceFetch, servicePlaceholder } from "../src/app/services.ts";

test("serviceFetch refuses a key placeholder in the body and sends one in a header", async () => {
	const service = { id: "probe", name: "Probe" };
	let sent = 0;
	globalThis.fetch = (async () => (sent++, new Response("{}"))) as unknown as typeof fetch;
	const body = JSON.stringify({ api_key: servicePlaceholder(service) });
	await expect(serviceFetch(service, "https://probe.example", { method: "POST", body })).rejects.toThrow("never the body");
	await serviceFetch(service, "https://probe.example", { method: "POST", body: "{}", headers: { authorization: `Bearer ${servicePlaceholder(service)}` } });
	expect(sent).toBe(1);
});
