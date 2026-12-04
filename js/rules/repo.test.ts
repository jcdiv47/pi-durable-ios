// Repo rules as checks. Each test is a rule the code must keep; its failure message says what to do.
// Run: `cd js && bun test rules` (CI's js job, and scripts/check.sh).

import { describe, expect, test } from "bun:test";
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";

const root = join(import.meta.dir, "..", "..");
const read = (path: string) => readFileSync(join(root, path), "utf8");
const tracked = new TextDecoder()
	.decode(Bun.spawnSync(["git", "ls-files"], { cwd: root }).stdout)
	.split("\n")
	.filter(Boolean);

function files(dir: string, ext: string): string[] {
	const out: string[] = [];
	const walk = (d: string) => {
		for (const name of readdirSync(join(root, d))) {
			const path = join(d, name);
			if (name === "node_modules" || name === ".build" || name.startsWith(".")) continue;
			if (statSync(join(root, path)).isDirectory()) walk(path);
			else if (path.endsWith(ext)) out.push(path);
		}
	};
	walk(dir);
	return out;
}

/** Lines matching `pattern`, as `file:line: text`, for failure messages. */
function hits(paths: string[], pattern: RegExp): string[] {
	return paths.flatMap((path) =>
		read(path)
			.split("\n")
			.flatMap((line, i) => (pattern.test(line) ? [`${path}:${i + 1}: ${line.trim()}`] : [])),
	);
}

const fail = (why: string, found: string[]) => expect(found, `${why}\n${found.join("\n")}`).toEqual([]);

describe("dependencies and versions", () => {
	test("pi-durable, pi-ai, pi-schema, pi-mcp and chord are pinned to one exact version", () => {
		const deps = JSON.parse(read("js/package.json")).dependencies as Record<string, string>;
		const pi = ["pi-durable", "pi-ai", "pi-schema", "pi-mcp", "chord"].map((name) => [name, deps[`@earendil-works/${name}`]]);
		const versions = new Set(pi.map(([, v]) => v));
		expect(versions.size, `Upgrade them together, to the same exact version: ${JSON.stringify(pi)}`).toBe(1);
		expect([...versions][0], "Pin an exact version (no ^ or ~)").toMatch(/^\d+\.\d+\.\d+$/);
	});

	test("Xcode Cloud installs the Bun version in .bun-version", () => {
		const local = read(".bun-version").trim();
		expect(read("ci_scripts/ci_post_clone.sh"), "Update the version ci_scripts/ci_post_clone.sh installs").toContain(`bun-v${local}`);
	});

	test("ci_scripts/Package.resolved pins every remote package, and Citadel is the only third-party one", () => {
		const urls = files("Packages", "Package.swift").flatMap((p) => [...read(p).matchAll(/\.package\(url: "([^"]+)"/g)].map((m) => m[1]!));
		expect(urls, "A new third-party package is a decision for the user, not a side effect").toEqual(["https://github.com/orlandos-nl/Citadel.git"]);
		const resolved = read("ci_scripts/Package.resolved");
		for (const url of urls) {
			expect(resolved, `Run xcodebuild -resolvePackageDependencies and copy Package.resolved to ci_scripts/`).toContain(url);
		}
	});

	test("versions are set only in project.yml's base settings (scripts/release.sh)", () => {
		const yml = read("project.yml");
		const set = [...yml.matchAll(/^\s*(MARKETING_VERSION|CURRENT_PROJECT_VERSION|CFBundleShortVersionString|CFBundleVersion):\s*(.+)$/gm)];
		const literal = set.filter(([, key, value]) => key!.startsWith("CFBundle") && !value!.includes("$("));
		fail("Info keys must read the project-wide settings, $(MARKETING_VERSION) / $(CURRENT_PROJECT_VERSION)", literal.map((m) => m[0].trim()));
		expect(set.filter(([, key]) => !key!.startsWith("CFBundle")).length, "Set MARKETING_VERSION and CURRENT_PROJECT_VERSION once, with scripts/release.sh").toBe(2);
	});

	test("generated Xcode files are not checked in (edit project.yml)", () => {
		const generated = tracked.filter((p) => /\.xcodeproj\/|(^|\/)(App|Widgets|Share)\/(Info\.plist|[^/]+\.entitlements)$/.test(p));
		fail("XcodeGen writes these from project.yml; edit project.yml and untrack them", generated);
	});

	test("no keys in tracked files", () => {
		const text = tracked.filter(
			(p) => !/\.(png|jpg|wasm|mlpackage|bin|lock|resolved)$/i.test(p) && !p.startsWith("js/rules/") && statSync(join(root, p), { throwIfNoEntry: false })?.isFile(),
		);
		const secret = /\b(sk-[A-Za-z0-9_-]{20,}|sk-ant-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{30,}|xox[abp]-[A-Za-z0-9-]{20,})\b/;
		const pem = text.filter((p) => /-----BEGIN [A-Z ]*PRIVATE KEY-----\s*\n[A-Za-z0-9+/=]{60,}/.test(read(p)));
		fail("Keys go in the Keychain (scripts/push-key.sh); JS only sees pi-host-key:<provider>", [...hits(text, secret), ...pem]);
	});
});

describe("process boundaries", () => {
	test("extensions never link PiRuntime or JavaScriptCore (only PiApp opens Pi storage and runs JS)", () => {
		const yml = read("project.yml");
		for (const target of ["PiWidgets", "PiShare"]) {
			const block = yml.split(new RegExp(`^  ${target}:$`, "m"))[1]!.split(/^  \w+:$/m)[0]!;
			expect(block, `${target} must not depend on PiRuntime`).not.toContain("package: PiRuntime");
		}
		const sources = ["Widgets", "Share", "Shared"].flatMap((d) => files(d, ".swift"));
		fail("Extensions never load JS or open Pi storage", hits(sources, /^\s*import (PiRuntime|JavaScriptCore)\b/));
	});

	test("Swift keeps no JSValue outside PiRuntime (store integer handles)", () => {
		// M0's capability probe checks a bare JSContext on purpose.
		const sources = ["App", "Shared", "Widgets", "Share", "Packages/PiUI", "Packages/PiSSH", "Packages/PiAppleTools"]
			.flatMap((d) => files(d, ".swift"))
			.filter((p) => !p.startsWith("App/Sources/M0/"));
		fail("Call JS through PiHarness / PiRuntime.*, and keep integer handles", hits(sources, /\bJSValue\b|import JavaScriptCore/));
	});

	test("no global Buffer (the provider SDKs would take their Node paths)", () => {
		fail("Give the one module that needs it a local Buffer, as src/host/pi-mcp-shims.ts does", hits(files("js/src", ".ts"), /globalThis\.Buffer|define\("Buffer"|\bg\.Buffer\s*=/));
	});

	test("every polyfilled global has a case in js/test/polyfill-cases.ts", () => {
		const polyfills = read("js/src/host/polyfills.ts");
		const names = [...polyfills.matchAll(/^(?:define\("(\w+)"|g\.(\w+)\s*=)/gm)].map((m) => m[1] ?? m[2]!).filter((n) => !n.startsWith("__"));
		const cases = read("js/test/polyfill-cases.ts");
		fail("Add a behaviour case for each (it runs inside JSC)", names.filter((n) => !new RegExp(`\\b${n}\\b`).test(cases)));
	});
});

describe("host calls", () => {
	const js = files("js/src", ".ts");
	const called = new Set(js.flatMap((p) => [...read(p).matchAll(/hostCall(?:<[^(]*>)?\(\s*"([\w.]+)"/g)].map((m) => m[1]!)));
	const swift = ["App", "Packages"].flatMap((d) => files(d, ".swift")).filter((p) => !p.includes("/Tests/"));
	const handlerSets = Object.fromEntries(
		swift.flatMap((p) =>
			[...read(p).matchAll(/(?:public )?static let handlers: Set<String> = \[([^\]]*)\]/g)].map((m) => [
				p,
				[...m[1]!.matchAll(/"([\w.]+)"/g)].map((n) => n[1]!),
			]),
		),
	) as Record<string, string[]>;
	const handled = new Set([...Object.values(handlerSets).flat(), ...hits(["App/Sources/Chat/ChatStore.swift"], /name == "/).flatMap((h) => [...h.matchAll(/name == "([\w.]+)"/g)].map((m) => m[1]!))]);

	test("every JS hostCall has a Swift handler", () => {
		fail("Add the name to a host's `handlers` set and handle it (AppleToolHost for Apple tools)", [...called].filter((n) => !handled.has(n)));
	});

	test("every Apple handler name has a case in AppleToolHost.handle", () => {
		const host = read("Packages/PiAppleTools/Sources/PiAppleTools/AppleToolHost.swift");
		const names = handlerSets["Packages/PiAppleTools/Sources/PiAppleTools/AppleToolHost.swift"] ?? [];
		fail("Add a `case` for it", names.filter((n) => !host.includes(`case "${n}"`)));
	});

	// SSH hosts, MCP servers and the user's instructions and skills change only in Settings. A host call that writes
	// them would let a tool, so the JS-facing surface of those hosts is fixed here; extending it is the user's call.
	test("no host call lets a tool change SSH hosts, MCP servers, or instructions and skills", () => {
		const surface = (prefix: string) => [...handled].filter((n) => n.startsWith(prefix)).sort();
		expect(surface("ssh.")).toEqual(["ssh.exec", "ssh.job"]);
		expect(surface("mcp.")).toEqual(["mcp.oauthLoad", "mcp.oauthSave"]);
		expect(surface("skills.")).toEqual(["skills.file", "skills.read"]);
	});

	test("an Apple tool that writes is replay-safe only with an idempotency key", () => {
		const source = read("js/src/app/apple.ts");
		const tools = source.split(/(?=^const \w+ = defineTool\()/m).filter((b) => b.includes("defineTool("));
		const bad = tools.flatMap((block) => {
			const name = block.match(/name: "(\w+)"/)?.[1];
			const call = block.match(/hostCall\("([\w.]+)"/)?.[1] ?? "";
			const writes = /\.(create|set|update|play|control|add|delete|remove|send|move)([A-Z]\w*)?$/.test(call);
			return writes && /replay: "safe"/.test(block) && !block.includes("idempotencyKey") ? [`${name} (${call})`] : [];
		});
		fail("Pass idempotencyKey: `task-${api.taskId}` and make the Swift handler find the earlier write, or drop replay: \"safe\"", bad);
	});

	test("every tool that asks by default has a ToolTitles entry (the approval sheet leads with words)", () => {
		const policies = read("js/src/app/approvals.ts").split("export const defaultPolicies")[1]!.split("};")[0]!;
		const asking = [...policies.matchAll(/^\s*(\w+): "ask"/gm)].map((m) => m[1]!);
		const titles = read("App/Sources/Chat/ToolTitles.swift");
		fail("Add a case to ToolTitles.title(for:) in App/Sources/Chat/ToolTitles.swift", asking.filter((t) => !titles.includes(`case "${t}"`)));
	});

	test("tools reach the network only through serviceFetch", () => {
		const allowed = new Set(["js/src/app/services.ts", "js/src/app/network.ts", "js/src/app/catalog.ts"]);
		const direct = hits(files("js/src/app", ".ts").filter((p) => !allowed.has(p)), /(^|[^\w.])fetch\(/);
		fail("A new HTTP API is a service (hosts in ProviderKeys, key in ChatStore.services) called with serviceFetch; never a generic HTTP tool", direct);
	});
});

describe("entry points outside the chat", () => {
	test("request IDs are derived from the invocation, never a fresh UUID", () => {
		// The Schedules screen's "Run now" is a tap in the app: each tap is meant as a new run.
		const exempt = new Set(["App/Sources/Chat/SchedulesView.swift"]);
		const sources = ["App/Sources", "Shared", "Widgets", "Share"].flatMap((d) => files(d, ".swift")).filter((p) => !exempt.has(p));
		const bad = sources.flatMap((path) => {
			const text = read(path);
			return [...text.matchAll(/(askFromOutside|runSchedule|widgetAction)\(/g)].flatMap((m) => {
				const call = text.slice(m.index, m.index + 400).split(/\n\s*\n/)[0]!;
				return /requestId:[^,)]*UUID\(\)/.test(call) ? [`${relative(root, join(root, path))}: ${m[1]}`] : [];
			});
		});
		fail("Use IntentRequest.id(<kind>, <payload…>) so a repeated delivery is one request", bad);
	});
});

describe("design tokens", () => {
	// Ad-hoc radii and colors in chat views, per file. The counts may only go down: use PiDesign's tokens.
	const baseline: Record<string, number> = {
		"App/Sources/Chat/AlarmsView.swift": 2,
		"App/Sources/Chat/ChatRootView.swift": 3,
		"App/Sources/Chat/ConversationView.swift": 5,
		"App/Sources/Chat/DiagnosticsView.swift": 1,
		"App/Sources/Chat/GalleryView.swift": 2,
		"App/Sources/Chat/MCPSettingsView.swift": 1,
		"App/Sources/Chat/PhotosCard.swift": 1,
		"App/Sources/Chat/ResultCards.swift": 2,
		"App/Sources/Chat/SSHSettingsView.swift": 2,
		"App/Sources/Chat/SkillsViews.swift": 7,
		"App/Sources/Chat/SurfacesView.swift": 2,
		"App/Sources/Chat/TranscriptViews.swift": 3,
		"App/Sources/Chat/VoiceRecordings.swift": 1,
		"App/Sources/Chat/VoiceTranscriptViews.swift": 2,
		"App/Sources/Chat/VoiceView.swift": 1,
		"App/Sources/Chat/WeatherCard.swift": 2,
	};
	const adHoc = /cornerRadius: [0-9]+|Color\(red:|Color\(hex|Color\(\.sRGB|\.foregroundStyle\(\.(orange|red|blue|green|purple|pink|yellow|teal|indigo|mint|cyan)\)/g;

	test("chat views use PiDesign tokens, not new ad-hoc radii and colors", () => {
		const over = files("App/Sources/Chat", ".swift").flatMap((path) => {
			const count = [...read(path).matchAll(adHoc)].length;
			return count > (baseline[path] ?? 0) ? [`${path}: ${count} (allowed ${baseline[path] ?? 0})`] : [];
		});
		fail("Use PiDesign's palette and radii (Packages/PiUI/Sources/PiUI/Design)", over);
	});
});
