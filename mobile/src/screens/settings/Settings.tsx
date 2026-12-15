// Settings: what Pi answers with and what it may use. Each group opens its own page. Motion: DESIGN.md › Settings.

import { appInfo } from "nsh";
import { useApp } from "../../app/context";
import type { SearchProviderId, ThinkingLevel } from "../../../engine/api";
import { searchProviders, thinkingLevels } from "../../engine/settings";
import { Page, Row, Section, Select } from "../../ui";

export const levelName = (level: string) => (level === "xhigh" ? "Extra high" : level[0]!.toUpperCase() + level.slice(1));

export function Settings() {
  const { store, nav } = useApp();
  const settings = store.settings;
  const modelOptions = () =>
    store.models().map((m) => ({ value: `${m.provider}/${m.id}`, label: m.name, group: m.providerName }));
  const keyed = () => store.models().filter((m) => m.provider !== "scripted").length;
  return (
    <Page title="Settings" nav={nav} scroll testID="settings">
      <Section title="Models">
        <Row title="Providers and API keys" icon="key-round" value={keyed() > 0 ? `${keyed()} models` : "None"} navigates onPress={() => nav.push({ page: "providers" })} testID="providers" />
      </Section>
      <Section title="New conversations" footer="A conversation keeps the model it started with; change it from its composer.">
        <Row title="Model" icon="cpu" trailing={<Select
          inline
          label="Model"
          value={`${settings().defaultModel.provider}/${settings().defaultModel.modelId}`}
          options={modelOptions()}
          searchable
          onChange={(value) => {
            const [provider, ...rest] = value.split("/");
            void store.setDefaultModel({ provider: provider!, modelId: rest.join("/") });
          }}
          testID="default-model"
        />} />
        <Row title="Thinking" icon="brain" trailing={<Select
          inline
          label="Thinking"
          value={settings().defaultThinking}
          options={thinkingLevels.map((level) => ({ value: level, label: levelName(level) }))}
          onChange={(level) => void store.setDefaultModel(settings().defaultModel, level as ThinkingLevel)}
          testID="default-thinking"
        />} />
      </Section>
      <Section title="Tools">
        <Row title="Web search" icon="globe" trailing={<Select
          inline
          label="Web search"
          value={settings().searchProvider}
          options={searchProviders.map((p) => ({
            value: p.id,
            label: p.name,
            disabled: p.needs !== undefined && !store.hasKey(p.needs),
          }))}
          onChange={(id) => void store.setSearchProvider(id as SearchProviderId)}
          testID="search-provider"
        />} />
        <Row title="Tool permissions" icon="shield-check" navigates onPress={() => nav.push({ page: "permissions" })} testID="permissions" />
        <Row title="MCP servers" icon="plug" value={String(settings().mcpServers.length)} navigates onPress={() => nav.push({ page: "mcp" })} testID="mcp" />
        <Row title="SSH hosts" icon="terminal" value={String(settings().sshHosts.length)} navigates onPress={() => nav.push({ page: "ssh" })} testID="ssh" />
        <Row title="Skills" icon="sparkles" value={String(store.skills().length)} navigates onPress={() => nav.push({ page: "skills" })} testID="skills" />
      </Section>
      <Section title="Pi">
        <Row title="Instructions" icon="file-text" detail={settings().instructions.trim() === "" ? undefined : settings().instructions} navigates onPress={() => nav.push({ page: "instructions" })} testID="instructions" />
        <Row title="Scheduled tasks" icon="clock" value={String(store.schedules().length)} navigates onPress={() => nav.push({ page: "schedules" })} testID="schedules" />
        <Row title="Archived conversations" icon="archive" value={String(store.archived().length)} navigates onPress={() => nav.push({ page: "archived" })} testID="archived" />
        <Row title="Usage" icon="list" navigates onPress={() => nav.push({ page: "usage" })} testID="usage" />
      </Section>
      <Section footer={`Pi ${appInfo().version}`}>
        <Row title="Model lists" detail="Fetch each provider's newest models." icon="refresh-cw" onPress={() => void store.refreshModelCatalogs()} testID="refresh-models" />
      </Section>
    </Page>
  );
}
