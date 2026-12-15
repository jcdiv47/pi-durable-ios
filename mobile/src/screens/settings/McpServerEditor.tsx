// Adds or edits an MCP server: its URL and how it signs in (none, a token in a header, or OAuth in the browser).

import { signal } from "nsh";
import { useApp } from "../../app/context";
import { Badge, Button, ButtonRow, confirm, Field, Page, Row, Section, Select, StatusLine, SwitchRow } from "../../ui";
import { mcpBadge } from "./McpServers";

type Auth = "none" | "token" | "oauth";

/** An ID from the name: `Home Assistant` → `homeassistant`, unique among `taken`. */
export function serverId(name: string, taken: Set<string>): string {
  const stem = name.toLowerCase().replace(/[^a-z0-9]/g, "").slice(0, 16) || "server";
  let id = stem;
  for (let n = 2; taken.has(id); n++) id = `${stem}${n}`;
  return id;
}

export function McpServerEditor(props: { id?: string }) {
  const { store, nav } = useApp();
  const saved = props.id === undefined ? undefined : store.settings().mcpServers.find((s) => s.id === props.id);
  const name = signal(saved?.name ?? "");
  const url = signal(saved?.url ?? "");
  const auth = signal<Auth>(saved?.oauth ? "oauth" : saved?.authHeader ? "token" : "none");
  const header = signal(saved?.authHeader ?? "Authorization");
  const token = signal("");
  const enabled = signal(saved?.enabled ?? true);
  const saving = signal(false);
  const error = signal<string | null>(null);
  const status = () => store.mcpStatuses().find((s) => s.id === props.id);

  const urlError = () => {
    if (url().trim() === "") return null;
    try {
      const parsed = new URL(url().trim());
      return parsed.protocol === "https:" || parsed.protocol === "http:" ? null : "Start it with https:// or http://.";
    } catch {
      return "This isn't a URL. It looks like https://example.com/mcp.";
    }
  };
  const ready = () => name().trim() !== "" && url().trim() !== "" && urlError() === null && (auth() !== "token" || header().trim() !== "");

  const save = async () => {
    saving.set(true);
    error.set(null);
    try {
      const taken = new Set(store.settings().mcpServers.map((s) => s.id));
      const id = saved?.id ?? serverId(name(), taken);
      await store.saveMcpServer(
        {
          id,
          name: name().trim(),
          url: url().trim(),
          authHeader: auth() === "token" ? header().trim() : undefined,
          oauth: auth() === "oauth" ? true : undefined,
          enabled: enabled(),
        },
        auth() === "token" ? (token().trim() === "" ? undefined : token()) : "",
      );
      nav.pop();
    } catch (e) {
      error.set(e instanceof Error ? e.message : String(e));
    } finally {
      saving.set(false);
    }
  };

  const remove = async () => {
    if (!(await confirm({ title: `Remove ${saved!.name}?`, description: "Pi loses its tools, and its token or sign-in is deleted.", action: "Remove", destructive: true }))) return;
    await store.removeMcpServer(saved!.id);
    nav.pop();
  };

  return (
    <Page title={saved?.name ?? "New server"} nav={nav} scroll testID="mcp-editor">
      <If when={saved}>
        {(server) => (
          <Section>
            <Row
              title="Status"
              detail={status()?.error}
              trailing={<Badge label={mcpBadge(status(), server().enabled).label} tone={mcpBadge(status(), server().enabled).tone} />}
            />
            <Row title="Tools" value={String(server().tools?.length ?? 0)} />
            <Row title="Check again" icon="refresh-cw" onPress={() => void store.refreshMcp([server().id])} testID="mcp-refresh" />
          </Section>
        )}
      </If>
      <Field label="Name" value={name()} onChange={name.set} placeholder="Home Assistant" testID="mcp-name" />
      <Field label="URL" value={url()} onChange={url.set} kind="url" placeholder="https://example.com/mcp" error={urlError()} testID="mcp-url" />
      <Select
        label="Sign-in"
        value={auth()}
        options={[
          { value: "none", label: "None" },
          { value: "token", label: "Token in a header" },
          { value: "oauth", label: "OAuth (in the browser)" },
        ]}
        onChange={(value) => auth.set(value as Auth)}
        testID="mcp-auth"
      />
      <If when={auth() === "token"}>
        <Field label="Header" value={header()} onChange={header.set} placeholder="Authorization" help="Authorization gets “Bearer <token>”; other headers the bare token." testID="mcp-header" />
        <Field
          label="Token"
          value={token()}
          onChange={token.set}
          kind="secret"
          placeholder={saved !== undefined && store.hasKey(`mcp-${saved.id}`) ? "Saved. Paste a new one to replace it." : "Paste the token"}
          testID="mcp-token"
        />
      </If>
      <If when={auth() === "oauth" && saved !== undefined}>
        <If
          when={store.mcpSignedIn(saved?.id ?? "")}
          else={<Button label="Sign in" icon="globe" variant="secondary" onPress={() => void store.beginMcpSignIn(saved!.id)} testID="mcp-sign-in" />}
        >
          <StatusLine icon="circle-check" tone="success" text="Signed in." />
          <Button label="Sign out" variant="secondary" onPress={() => void store.signOutMcp(saved!.id)} testID="mcp-sign-out" />
        </If>
      </If>
      <If when={auth() === "oauth" && saved === undefined}>
        <StatusLine icon="info" tone="muted" text="Save the server, then sign in from here." />
      </If>
      <Section>
        <SwitchRow title="On" detail="Off keeps it here but gives Pi none of its tools." checked={enabled()} onChange={enabled.set} testID="mcp-enabled" />
      </Section>
      <If when={error()}>{(message) => <StatusLine icon="circle-alert" tone="destructive" text={message()} />}</If>
      <ButtonRow>
        <If when={saved}>
          <Button label="Remove" variant="danger" onPress={() => void remove()} testID="remove-mcp" />
        </If>
        <Button label={saved ? "Save" : "Add server"} icon="check" disabled={!ready()} loading={saving()} onPress={() => void save()} testID="save-mcp" />
      </ButtonRow>
    </Page>
  );
}
