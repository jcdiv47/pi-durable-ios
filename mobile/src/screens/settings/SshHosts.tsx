// Settings › SSH hosts: the user's machines Pi can run commands on.

import { useApp } from "../../app/context";
import { Badge, Button, Empty, Page, Row, Section } from "../../ui";

export function SshHosts() {
  const { store, nav } = useApp();
  const badge = (id: string, enabled: boolean, pinned: boolean) => {
    if (!enabled) return <Badge label="Off" tone="neutral" />;
    if (!pinned || !store.sshHasSecret(id)) return <Badge label="Not set up" tone="warning" />;
    return <Badge label="Ready" tone="success" />;
  };
  return (
    <Page
      title="SSH hosts"
      nav={nav}
      scroll
      testID="ssh-page"
      actions={<Button label="Add" icon="plus" variant="ghost" size="sm" onPress={() => nav.push({ page: "sshHost" })} testID="add-ssh" />}
    >
      <If
        when={store.settings().sshHosts.length > 0}
        else={
          <Empty
            icon="terminal"
            title="No hosts"
            detail="Add a machine Pi can run commands on. Each command asks first unless you allow the host."
            action={<Button label="Add host" icon="plus" onPress={() => nav.push({ page: "sshHost" })} />}
          />
        }
      >
        <Section footer="Commands run as jobs that keep going if the app is closed; Pi checks on them later.">
          <Each of={store.settings().sshHosts} key={(host) => host.id}>
            {(host) => (
              <Row
                title={host().name}
                detail={host().address}
                trailing={badge(host().id, host().enabled, host().hostKey !== undefined)}
                navigates
                onPress={() => nav.push({ page: "sshHost", id: host().id })}
                testID={`ssh-${host().id}`}
              />
            )}
          </Each>
        </Section>
      </If>
    </Page>
  );
}
