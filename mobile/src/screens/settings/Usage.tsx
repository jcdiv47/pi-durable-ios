// Settings › Usage: what the answers cost, by model, over a period the user picks.

import { resource, signal, View } from "nsh";
import { useApp } from "../../app/context";
import { money, tokens } from "../../app/format";
import { Empty, Page, Row, Section, Select, Spinner } from "../../ui";

type Period = "today" | "week" | "month" | "all";

function start(period: Period, now: Date): number {
  const day = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  switch (period) {
    case "today":
      return day;
    case "week":
      return day - 6 * 86_400_000;
    case "month":
      return new Date(now.getFullYear(), now.getMonth(), 1).getTime();
    case "all":
      return 0;
  }
}

export function Usage() {
  const { store, nav } = useApp();
  const period = signal<Period>("month");
  const totals = resource(period, (p) => store.spending(start(p, new Date()), Date.now()));
  return (
    <Page title="Usage" nav={nav} scroll testID="usage-page">
      <Select
        label="Period"
        value={period()}
        options={[
          { value: "today", label: "Today" },
          { value: "week", label: "Last 7 days" },
          { value: "month", label: "This month" },
          { value: "all", label: "All time" },
        ]}
        onChange={(value) => period.set(value as Period)}
        testID="usage-period"
      />
      <If when={totals()} else={<View class="items-center py-8"><Spinner label="Adding up" /></View>}>
        {(t) => (
          <View class="gap-6 transition-opacity duration-240">
            <Section footer="Prices are the providers' list prices; the offline model is free.">
              <Row title="Cost" value={money(t().cost)} />
              <Row title="Tokens sent" value={tokens(t().input)} />
              <Row title="Tokens received" value={tokens(t().output)} />
              <Row title="Conversations" value={String(t().conversations)} />
            </Section>
            <If when={t().models.length > 0} else={<Empty icon="list" title="Nothing used in this period" />}>
              <Section title="By model">
                <Each of={t().models} key={(m) => m.model}>
                  {(m) => <Row title={m().model} detail={`${tokens(m().input)} sent, ${tokens(m().output)} received`} value={money(m().cost)} />}
                </Each>
              </Section>
            </If>
          </View>
        )}
      </If>
    </Page>
  );
}
