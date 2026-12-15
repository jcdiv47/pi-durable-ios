// Settings › Archived conversations: out of the list, kept until deleted.

import { useApp } from "../../app/context";
import { ago } from "../../app/format";
import { confirm, Empty, Menu, MenuItem, MenuSeparator, MenuTrigger, Page, Row, Section } from "../../ui";

export function Archived() {
  const { store, nav } = useApp();
  const remove = async (id: number, title: string) => {
    if (!(await confirm({ title: `Delete “${title}”?`, description: "Its messages are deleted from this device. This can't be undone.", action: "Delete", destructive: true }))) return;
    await store.delete(id);
  };
  return (
    <Page title="Archived" nav={nav} scroll testID="archived-page">
      <If when={store.archived().length > 0} else={<Empty icon="archive" title="Nothing archived" />}>
        <Section>
          <Each of={store.archived()} key={(meta) => meta.id}>
            {(meta) => (
              <Row
                title={meta().title}
                detail={meta().archivedAt === undefined ? undefined : `Archived ${ago(meta().archivedAt!)}`}
                trailing={
                  <Menu label={`Actions for ${meta().title}`} trigger={<MenuTrigger label={`Actions for ${meta().title}`} />} testID={`archived-menu-${meta().id}`}>
                    <MenuItem label="Open" icon="message-square" onSelect={() => nav.push({ page: "conversation", id: meta().id })} />
                    <MenuItem label="Unarchive" icon="archive-restore" onSelect={() => void store.unarchive(meta().id)} />
                    <MenuSeparator />
                    <MenuItem label="Delete" icon="trash-2" destructive onSelect={() => void remove(meta().id, meta().title)} />
                  </Menu>
                }
                testID={`archived-${meta().id}`}
              />
            )}
          </Each>
        </Section>
      </If>
    </Page>
  );
}
