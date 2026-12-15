// Settings › Providers and API keys: who Pi can ask, and the keyed services its tools use. Keys go to secure
// storage and only to their own service's hosts.

import { useApp } from "../../app/context";
import { providers, services } from "../../engine/settings";
import { Badge, Page, Row, Section } from "../../ui";

export const serviceName = (id: string) =>
  [...providers, ...services].find((p) => p.id === id)?.name ?? (id === "custom" ? "Custom endpoint" : id);

export function Providers() {
  const { store, nav } = useApp();
  const status = (id: string) => (store.hasKey(id) ? <Badge label="Key saved" tone="success" /> : <Badge label="No key" tone="neutral" />);
  return (
    <Page title="Providers" nav={nav} scroll testID="providers-page">
      <Section title="Model providers" footer="Without a key, Pi answers with its offline model.">
        <Each of={[...providers]}>
          {(provider) => (
            <Row
              title={provider().name}
              trailing={status(provider().id)}
              navigates
              onPress={() => nav.push({ page: "key", service: provider().id })}
              testID={`provider-${provider().id}`}
            />
          )}
        </Each>
        <Row
          title="Custom endpoint"
          detail={store.settings().customProvider?.baseUrl ?? "Any OpenAI-compatible API"}
          navigates
          onPress={() => nav.push({ page: "custom" })}
          testID="provider-custom"
        />
      </Section>
      <Section title="Services" footer="Brave Search answers web searches when it is the search provider.">
        <Each of={[...services]}>
          {(service) => (
            <Row
              title={service().name}
              trailing={status(service().id)}
              navigates
              onPress={() => nav.push({ page: "key", service: service().id })}
              testID={`provider-${service().id}`}
            />
          )}
        </Each>
      </Section>
    </Page>
  );
}
