// Settings › MCP servers: the user's Streamable HTTP servers, whether each answers, and its tools.

import type { McpStatus } from "../../../engine/api";
import { useApp } from "../../app/context";
import { Badge, type BadgeTone, Button, Empty, Page, Row, Section } from "../../ui";

export function mcpBadge(status: McpStatus | undefined, enabled: boolean): { label: string; tone: BadgeTone } {
  if (!enabled) return { label: "Off", tone: "neutral" };
  switch (status?.state) {
    case "ok":
      return { label: "Connected", tone: "success" };
    case "unauthorized":
      return { label: "Sign in", tone: "warning" };
    case "unreachable":
      return { label: "Unreachable", tone: "warning" };
    case "error":
      return { label: "Error", tone: "danger" };
    default:
      return { label: "Not checked", tone: "neutral" };
  }
}

export function McpServers() {
  const { store, nav } = useApp();
  void store.refreshMcp();
  const status = (id: string) => store.mcpStatuses().find((s) => s.id === id);
  return (
    <Page
      title="MCP servers"
      nav={nav}
      scroll
      testID="mcp-page"
      actions={<Button label="Add" icon="plus" variant="ghost" size="sm" onPress={() => nav.push({ page: "mcpServer" })} testID="add-mcp" />}
    >
      <If
        when={store.settings().mcpServers.length > 0}
        else={
          <Empty
            icon="plug"
            title="No MCP servers"
            detail="Add a server's URL to give Pi its tools."
            action={<Button label="Add server" icon="plus" onPress={() => nav.push({ page: "mcpServer" })} />}
          />
        }
      >
        <Section footer="Tools from servers ask before running until you allow them in Tool permissions.">
          <Each of={store.settings().mcpServers} key={(server) => server.id}>
            {(server) => {
              const badge = () => mcpBadge(status(server().id), server().enabled);
              return (
                <Row
                  title={server().name}
                  detail={`${server().url}${server().tools?.length ? ` · ${server().tools!.length} tools` : ""}`}
                  trailing={<Badge label={badge().label} tone={badge().tone} />}
                  navigates
                  onPress={() => nav.push({ page: "mcpServer", id: server().id })}
                  testID={`mcp-${server().id}`}
                />
              );
            }}
          </Each>
        </Section>
      </If>
    </Page>
  );
}
