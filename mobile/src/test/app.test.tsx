// The app end to end on the offline model: a fresh data directory per test, secrets in memory.

import { expect, open, test } from "nsh/test";

const entry = "./entry.tsx";
const slow = { timeout: 15_000 };

const showsPrefix = (app: Awaited<ReturnType<typeof open>>, prefix: string) => app.texts().some((t) => t.startsWith(prefix));

async function startConversation(app: Awaited<ReturnType<typeof open>>, text: string) {
  await app.waitFor("Ask Pi anything", slow);
  await app.press("new-conversation");
  await app.waitFor("composer");
  await app.type("composer", text);
  await app.press("label:Send");
}

test("a message gets an answer, and the conversation is listed", async () => {
  const app = await open(entry);
  await startConversation(app, "hello there");
  await app.waitFor("You said: hello there", slow);
  expect(app.value("composer")).toBe("");
  // The answer's actions show once it is done.
  await app.waitFor("label:Copy answer");
  await app.back();
  await app.waitFor("text:hello there");
  expect(app.shows("Ask Pi anything")).toBe(false);
});

test("a tool that asks first waits for Allow, then its card opens to its arguments", async () => {
  const app = await open(entry);
  await startConversation(app, "schedule");
  await app.waitFor("Allow this?", slow);
  await app.waitFor("text:Pi wants to use schedule task.");
  await app.press("allow");
  await app.waitUntil(() => showsPrefix(app, "Tool results: schedule_task: ok"), slow);
  await app.press("label:schedule task, done");
  await app.waitFor("Arguments");
  await app.press("label:schedule task, done");
  await app.waitUntil(() => !app.shows("Arguments"));
  // Settings lists what it scheduled.
  await app.back();
  await app.press("open-settings");
  await app.press("schedules");
  await app.waitFor("text:nudge", slow);
});

test("Don't allow tells Pi no", async () => {
  const app = await open(entry);
  await startConversation(app, "schedule");
  await app.waitFor("Allow this?", slow);
  await app.press("deny");
  await app.waitFor("Okay, I didn't do that. Tell me if you'd like something different.", slow);
});

test("the row menu archives a conversation, and Settings › Archived brings it back", async () => {
  const app = await open(entry);
  await startConversation(app, "keep this");
  await app.waitFor("You said: keep this", slow);
  await app.back();
  await app.press("label:Actions for keep this");
  await app.press("Archive");
  await app.waitFor("Ask Pi anything");
  await app.press("open-settings");
  await app.press("archived");
  await app.waitFor("text:keep this");
  await app.press("label:Actions for keep this");
  await app.press("Unarchive");
  await app.waitFor("Nothing archived");
});

test("deleting asks first, and Cancel keeps the conversation", async () => {
  const app = await open(entry);
  const asked: string[] = [];
  let answer: string | null = "Cancel";
  app.onDialog((dialog) => {
    asked.push(dialog.title ?? "");
    return answer;
  });
  await startConversation(app, "short lived");
  await app.waitFor("You said: short lived", slow);
  await app.back();
  await app.press("label:Actions for short lived");
  await app.press("Delete");
  expect(asked).toEqual(["Delete “short lived”?"]);
  await app.waitFor("text:short lived");
  answer = "Delete";
  await app.press("label:Actions for short lived");
  await app.press("Delete");
  await app.waitFor("Ask Pi anything");
});

test("search finds a message and opens its conversation", async () => {
  const app = await open(entry);
  await startConversation(app, "zebra crossing");
  await app.waitFor("You said: zebra crossing", slow);
  await app.back();
  await app.type("search", "zebra");
  await app.waitFor("search-results");
  await app.waitFor("text:zebra crossing");
  await app.type("search", "nothing like this");
  await app.waitFor("No matches", slow);
});

test("the model sheet opens from the composer and closes", async () => {
  const app = await open(entry);
  await app.waitFor("Ask Pi anything", slow);
  await app.press("new-conversation");
  await app.press("model-button");
  await app.waitFor("Offline demo (scripted)");
  await app.press("label:Close");
  await app.waitUntil(() => !app.shows("Offline demo (scripted)"));
});

test("an API key is saved, shown as saved, and removed after confirming", async () => {
  const app = await open(entry, { network: {} });
  app.onDialog(() => "Remove");
  await app.waitFor("Ask Pi anything", slow);
  await app.press("open-settings");
  await app.press("providers");
  await app.press("provider-brave");
  expect(app.enabled("save-key")).toBe(false);
  await app.type("api-key", "test-key-123");
  await app.press("save-key");
  await app.waitFor("providers-page");
  await app.waitFor("text:Key saved");
  await app.press("provider-brave");
  await app.waitFor("A key is saved. Paste a new one to replace it.");
  await app.press("remove-key");
  await app.waitFor("providers-page");
  expect(app.count("text:Key saved")).toBe(0);
});

test("a skill is written, listed, and read by Pi", async () => {
  const app = await open(entry);
  await app.waitFor("Ask Pi anything", slow);
  await app.press("open-settings");
  await app.press("skills");
  await app.press("new-skill");
  await app.type("skill-name", "Trip");
  await app.waitFor("Lowercase letters, digits and single hyphens, like “trip-planner”.");
  await app.clear("skill-name");
  await app.type("skill-name", "trip-planner");
  await app.type("skill-description", "Plans trips. Use when the user asks to travel.");
  await app.type("skill-body", "Ask where and when first.");
  await app.press("save-skill");
  await app.waitFor("skill-trip-planner");
  await app.back();
  await app.back();
  await startConversation(app, "skill trip-planner");
  await app.waitUntil(() => showsPrefix(app, "Tool results: skill_read: ok"), slow);
  expect(app.texts()).toContain("Ask where and when first. </skill>");
});

test("an MCP server is added with a checked URL", async () => {
  const app = await open(entry, { network: {} });
  await app.waitFor("Ask Pi anything", slow);
  await app.press("open-settings");
  await app.press("mcp");
  await app.waitFor("No MCP servers");
  await app.press("add-mcp");
  await app.type("mcp-name", "Home");
  await app.type("mcp-url", "not a url");
  await app.waitFor("This isn't a URL. It looks like https://example.com/mcp.");
  expect(app.enabled("save-mcp")).toBe(false);
  await app.clear("mcp-url");
  await app.type("mcp-url", "https://home.example/mcp");
  await app.press("mcp-auth");
  await app.press("Token in a header");
  await app.waitFor("mcp-token");
  await app.press("save-mcp");
  await app.waitFor("mcp-home", slow);
});

test("an SSH host needs a valid address, makes a key, and is saved", async () => {
  const app = await open(entry);
  await app.waitFor("Ask Pi anything", slow);
  await app.press("open-settings");
  await app.press("ssh");
  await app.press("add-ssh");
  await app.type("ssh-name", "Home server");
  await app.type("ssh-address", "me@");
  await app.waitFor("Type user@host, or user@host:port.");
  await app.clear("ssh-address");
  await app.type("ssh-address", "me@192.168.1.10");
  await app.press("ssh-generate");
  await app.waitFor("Add this line to ~/.ssh/authorized_keys on the machine:");
  await app.press("ssh-shell");
  await app.press("zsh");
  await app.press("save-ssh");
  await app.waitFor("ssh-home-server", slow);
  await app.waitFor("text:Not set up");
});

test("the default thinking level is chosen from Settings", async () => {
  const app = await open(entry);
  await app.waitFor("Ask Pi anything", slow);
  await app.press("open-settings");
  await app.press("default-thinking");
  await app.press("High");
  await app.waitFor("text:High");
  expect(app.storage()["settings.v1"]).toContain('"defaultThinking":"high"');
});

test("a card Pi makes shows in the chat", async () => {
  const app = await open(entry);
  await startConversation(app, "card");
  await app.waitFor("text:Today's plan", slow);
  await app.waitFor("text:Walk 20 minutes");
  await app.waitFor("text:Groceries");
});

test("a message typed while Pi works is queued, not a Stop", async () => {
  const app = await open(entry);
  await startConversation(app, "slow");
  await app.waitFor("label:Stop", slow);
  await app.type("composer", "and then this");
  expect(app.shows("label:Stop")).toBe(false);
  await app.press("label:Send");
  expect(app.value("composer")).toBe("");
  // It waits above the composer, and with nothing typed the button is Stop again.
  await app.waitFor("text:and then this", slow);
  await app.waitFor("label:Stop");
  await app.press("label:Stop");
  await app.waitFor("label:Send", slow);
}, 60_000);
