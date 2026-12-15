// Settings › Tool permissions: for each tool, whether Pi uses it on its own, asks first, or never.

import type { ToolPolicy } from "../../../engine/api";
import { useApp } from "../../app/context";
import { toolTitle } from "../conversation/ToolCard";
import { Empty, Page, Row, Section, Select } from "../../ui";

const policies: { value: ToolPolicy; label: string }[] = [
  { value: "auto", label: "Always allow" },
  { value: "ask", label: "Ask" },
  { value: "deny", label: "Never" },
];

export function Permissions() {
  const { store, nav } = useApp();
  void store.refreshTools();
  const groups = () => {
    const byGroup = new Map<string, ReturnType<typeof store.tools>>();
    for (const tool of store.tools()) {
      const group = tool.server === undefined ? "Built in" : tool.server;
      byGroup.set(group, [...(byGroup.get(group) ?? []), tool]);
    }
    return [...byGroup.entries()];
  };
  return (
    <Page title="Tool permissions" nav={nav} scroll testID="permissions-page">
      <If when={store.tools().length > 0} else={<Empty icon="wrench" title="No tools" />}>
        <Each of={groups()} key={([group]) => group}>
          {(group) => (
            <Section title={group()[0]}>
              <Each of={group()[1]} key={(tool) => tool.name}>
                {(tool) => (
                  <Row
                    title={toolTitle(tool().name)}
                    detail={tool().description.split("\n")[0]}
                    trailing={
                      <Select
                        inline
                        label={`${toolTitle(tool().name)} permission`}
                        value={tool().policy}
                        options={policies}
                        onChange={(policy) => void store.setPolicy(tool().name, policy as ToolPolicy)}
                        testID={`policy-${tool().name}`}
                      />
                    }
                  />
                )}
              </Each>
            </Section>
          )}
        </Each>
      </If>
    </Page>
  );
}
