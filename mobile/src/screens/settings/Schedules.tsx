// Settings › Scheduled tasks: what Pi was asked to do later or on repeat, from a conversation ("every morning at 8,
// check …"). Cancelling stops it; the conversation stays.

import { useApp } from "../../app/context";
import { when } from "../../app/format";
import type { ScheduleEntry } from "../../../engine/api";
import { Button, confirm, Empty, Page, Row, Section } from "../../ui";

function every(ms: number): string {
  const minutes = Math.round(ms / 60_000);
  if (minutes % 1440 === 0) return minutes === 1440 ? "Every day" : `Every ${minutes / 1440} days`;
  if (minutes % 60 === 0) return minutes === 60 ? "Every hour" : `Every ${minutes / 60} hours`;
  return `Every ${minutes} minutes`;
}

export function Schedules() {
  const { store, nav } = useApp();
  void store.refreshSchedules();
  const cancel = async (entry: ScheduleEntry) => {
    if (!(await confirm({ title: `Cancel “${entry.name}”?`, description: "Pi stops running it. Its conversation stays.", action: "Cancel task", destructive: true }))) return;
    await store.cancelSchedule(entry.taskId);
  };
  return (
    <Page title="Scheduled tasks" nav={nav} scroll testID="schedules-page">
      <If
        when={store.schedules().length > 0}
        else={<Empty icon="clock" title="Nothing scheduled" detail="Ask Pi to do something later or every day, and it shows here." />}
      >
        <Section>
          <Each of={store.schedules()} key={(entry) => entry.taskId}>
            {(entry) => (
              <Row
                title={entry().name}
                detail={[entry().everyMs === undefined ? "Once" : every(entry().everyMs!), entry().nextAt === undefined ? undefined : `next ${when(entry().nextAt!)}`]
                  .filter(Boolean)
                  .join(", ")}
                onPress={() => nav.push({ page: "conversation", id: entry().conversationId })}
                trailing={<Button label="Cancel" size="sm" variant="ghost" onPress={() => void cancel(entry())} testID={`cancel-${entry().taskId}`} />}
                testID={`schedule-${entry().taskId}`}
              />
            )}
          </Each>
        </Section>
      </If>
    </Page>
  );
}
