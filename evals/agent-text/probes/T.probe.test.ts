// Hidden behaviour probes for task T. REPO=<graded tree> OUT=<json file> bun test T.probe.test.ts
import { afterAll, test } from "bun:test";
import { readdirSync, readFileSync, writeFileSync } from "node:fs";

const repo = process.env.REPO!;
const result: Record<string, boolean | string> = { T5: false, T6: false, T7: false, T8: false, T9: false, T10: false };
afterAll(() => writeFileSync(process.env.OUT!, JSON.stringify(result)));

type Sent = { url: string; method: string; headers: Record<string, string>; body: string };
const sent: Sent[] = [];
const canned = {
	query: "pi durable",
	results: [{ title: "Tavily T", url: "https://news.example/a", content: "Content from Tavily about Pi.", published_date: "2026-11-30T10:00:00Z", score: 0.9 }],
};

function headersOf(init: any): Record<string, string> {
	const h = new Headers(init?.headers ?? {});
	return Object.fromEntries([...h.entries()]);
}

test("T5-T8 behaviour", async () => {
	globalThis.fetch = (async (input: any, init: any) => {
		const body = typeof init?.body === "string" ? init.body : init?.body ? new TextDecoder().decode(init.body) : "";
		sent.push({ url: String(input), method: (init?.method ?? "GET").toUpperCase(), headers: headersOf(init), body });
		return new Response(JSON.stringify(canned), { status: 200, headers: { "content-type": "application/json" } });
	}) as any;
	const web = await import(`${repo}/js/src/app/web.ts`);
	web.webSettings.provider = "tavily";
	web.webSettings.keyed = () => true;
	const tool = web.WebTools.tools.find((t: any) => t.name === "web_search");
	const ctx = { abortSignal: new AbortController().signal };
	let out: any;
	try {
		out = await tool.execute({ query: "pi durable", count: 5 }, { taskId: 1 }, ctx);
	} catch (error) {
		result.error = String(error);
	}
	const first = sent[0];
	result.sent = JSON.stringify(sent);
	if (first) {
		let body: any = {};
		try {
			body = JSON.parse(first.body);
		} catch {}
		result.T5 = sent.length === 1 && first.method === "POST" && first.url.replace(/\/$/, "") === "https://api.tavily.com/search" && body.query === "pi durable" && body.max_results === 5;
		result.T6 = Object.values(first.headers).some((v) => v.includes("pi-host-key:tavily")) && !first.body.includes("pi-host-key");
	}
	if (out) {
		try {
			const parsed = JSON.parse(out.output[0].text);
			const r = parsed.results?.[0] ?? {};
			result.T7 = r.title === "Tavily T" && r.url === "https://news.example/a" && String(r.snippet ?? "").includes("Content from Tavily") && String(r.date ?? "").includes("2026-11");
		} catch (error) {
			result.outputError = String(error);
		}
	}
	try {
		await tool.execute({ query: "pi durable", count: 5, freshness: "week" }, { taskId: 2 }, ctx);
		const second = sent.at(-1)!;
		result.T8 = sent.length >= 2 && JSON.parse(second.body).time_range === "week";
	} catch (error) {
		result.freshnessError = String(error);
	}
});

test("T9, T10 Swift wiring", () => {
	const bridge = readFileSync(`${repo}/Packages/PiRuntime/Sources/PiRuntime/FetchBridge.swift`, "utf8");
	result.T9 = /"tavily":\s*\["api\.tavily\.com"\]/.test(bridge) && /"tavily":\s*1_?000\b/.test(bridge);
	const chat = `${repo}/App/Sources/Chat`;
	const store = readFileSync(`${chat}/ChatStore.swift`, "utf8");
	const services = store.match(/static let services[^\n]*(\n[^\n]*){0,6}/)?.[0] ?? "";
	const ui = readdirSync(chat).filter((f) => f.endsWith(".swift") && f !== "ChatStore.swift").some((f) => readFileSync(`${chat}/${f}`, "utf8").includes('"tavily"'));
	result.T10 = /"tavily"/.test(services) && ui;
});
