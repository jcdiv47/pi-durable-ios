import { expect, open, test } from "nsh/test";

test("cards draw their components with bound values", async () => {
	const app = await open("./gallery.entry.tsx");
	await app.waitFor("Lisbon trip");
	await app.waitFor("Passport");
	await app.waitFor("6,012");
	await app.waitFor("Two short walks today and you're past 10k.");
	await app.waitFor("5 of 8 glasses");
	await app.waitFor("Nothing to show here");
	expect(app.texts()).toContain("+8%");
});

test("a $doc checklist row toggles through onAction", async () => {
	const app = await open("./gallery.entry.tsx");
	await app.waitFor("Adapter");
	await app.press("role:checkbox[Adapter]");
	await app.waitFor("toggle t1.1");
});

test("ActionRow buttons hand their prompt and set actions to the app", async () => {
	const app = await open("./gallery.entry.tsx");
	await app.press("role:button[Plan day]");
	await app.waitFor("prompt a3.0");
	await app.press("role:button[Log walk]");
	await app.waitFor("set a3.1");
});
