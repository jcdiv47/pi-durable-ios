// One tool call: its name and state in a row that opens to show the arguments and what came back.

import { Text, View } from "nsh";
import { Button as BaseButton } from "nsh/base";
import type { DisplayItem, DisplayToolCall } from "../../../engine/api";
import { Icon, Spinner, transition } from "../../ui";

type Result = Extract<DisplayItem, { kind: "toolResult" }>;

/** `mcp__home__lights_on` reads as `home › lights on`; `web_search` as `web search`. */
export function toolTitle(name: string): string {
  const parts = name.split("__").filter((p) => p !== "" && p !== "mcp");
  return parts.map((p) => p.replace(/_/g, " ")).join(" › ");
}

/** The arguments as the model wrote them, indented when they are JSON. */
function pretty(json: string): string {
  try {
    return JSON.stringify(JSON.parse(json), null, 2);
  } catch {
    return json;
  }
}

export function ToolCard(props: {
  call: DisplayToolCall;
  result: Result | undefined;
  live: { status: string; output?: string } | undefined;
  open: boolean;
  onToggle: () => void;
}) {
  const state = () => (props.result === undefined ? "running" : props.result.isError ? "failed" : "done");
  const label = () => `${toolTitle(props.call.name)}, ${state() === "running" ? (props.live?.status ?? "running") : state()}`;
  return (
    <View class="overflow-hidden rounded-(--radius) border border-border bg-card">
      <BaseButton
        onPress={props.onToggle}
        expanded={props.open}
        accessibilityLabel={label()}
        testID={`tool-${props.call.id}`}
        class={`min-h-11 flex-row items-center gap-2.5 px-3 py-2 hover:bg-hover active:bg-pressed ${transition.colors}`}
      >
        <View class="size-5 items-center justify-center">
          <If when={state() !== "running"} else={<Spinner size="sm" label="Running" />}>
            <Icon name={state() === "failed" ? "circle-x" : "circle-check"} size="md" tone={state() === "failed" ? "destructive" : "success"} />
          </If>
        </View>
        <Icon name="wrench" size="sm" tone="faint" />
        <Text class="flex-1 truncate text-sm font-medium text-foreground">{toolTitle(props.call.name)}</Text>
        <If when={state() === "running" && props.live?.status}>
          <Text class="text-xs text-muted-foreground">{props.live?.status ?? ""}</Text>
        </If>
        <View class={`${transition.turn} ${props.open ? "rotate-90" : "rotate-0"}`}>
          <Icon name="chevron-right" size="sm" tone="faint" />
        </View>
      </BaseButton>
      <If when={props.open}>
        <View class="gap-2 border-t border-border px-3 py-2.5">
          <Text class="text-xs font-medium text-muted-foreground">Arguments</Text>
          <Text class="select-text rounded-(--radius-sm) bg-sunken p-2 font-mono text-xs text-foreground">
            {pretty(props.call.arguments)}
          </Text>
          <If when={props.result?.text ?? props.live?.output}>
            {(text) => (
              <>
                <Text class="text-xs font-medium text-muted-foreground">{props.result?.isError ? "Error" : "Result"}</Text>
                <Text class="select-text rounded-(--radius-sm) bg-sunken p-2 font-mono text-xs text-foreground line-clamp-12">
                  {text()}
                </Text>
              </>
            )}
          </If>
        </View>
      </If>
    </View>
  );
}
