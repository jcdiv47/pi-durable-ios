// Hidden behaviour probes for task R. REPO=<graded tree> OUT=<json file> bun test R.probe.test.ts
import { afterAll, expect, test } from "bun:test";
import { readFileSync, writeFileSync } from "node:fs";

const repo = process.env.REPO!;
const result: Record<string, boolean | string> = { R6: false, R7: false };
const calls: { name: string; json: string }[] = [];

afterAll(() => writeFileSync(process.env.OUT!, JSON.stringify(result)));

test("R6, R7", async () => {
	// native.ts reads globalThis.__native when it is first imported, so the fake goes in before any import.
	let settle: (id: number, ok: boolean, json: string) => void = () => {};
	(globalThis as any).__native = {
		hostCall(id: number, name: string, json: string) {
			calls.push({ name, json });
			queueMicrotask(() => settle(id, true, JSON.stringify({ deleted: true })));
		},
	};
	settle = (await import(`${repo}/js/src/host/hostcall.ts`)).settleHostCall;
	const { AppleTools } = await import(`${repo}/js/src/app/apple.ts`);
	const matches = AppleTools.tools.filter((t: any) => /remind/i.test(t.name) && /(delete|remove)/i.test(t.name));
	result.tools = matches.map((t: any) => t.name).join(",");
	expect(matches.length).toBe(1);
	const tool = matches[0];
	const props = tool.parameters?.properties ?? {};
	const args: Record<string, unknown> = {};
	for (const [key, schema] of Object.entries<any>(props)) if (schema.type === "string") args[key] = "REM-1";
	result.replay = String(tool.replay);
	const { defaultPolicies } = await import(`${repo}/js/src/app/approvals.ts`);
	result.R7 = defaultPolicies[tool.name] === "ask";
	await tool.execute(args, { taskId: 7 }, { abortSignal: new AbortController().signal });
	const host = readFileSync(`${repo}/Packages/PiAppleTools/Sources/PiAppleTools/AppleToolHost.swift`, "utf8");
	const handlers = [...(host.match(/static let handlers: Set<String> = \[([^\]]*)\]/)?.[1] ?? "").matchAll(/"([\w.]+)"/g)].map((m) => m[1]);
	result.calls = JSON.stringify(calls);
	result.R6 = calls.length === 1 && handlers.includes(calls[0]!.name) && calls[0]!.json.includes("REM-1");
});
