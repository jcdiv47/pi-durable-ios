// The conversation's sheets: a tool call waiting for the user's yes, and the model and thinking picker.

import { Text, View } from "nsh";
import type { ApprovalRequest, ModelInfo, ModelRef, ThinkingLevel } from "../../../engine/api";
import { thinkingLevels } from "../../engine/settings";
import { Button, ButtonRow, Empty, Row, Section, Select, Sheet } from "../../ui";
import { toolTitle } from "./ToolCard";

/** The first tool call of this conversation that waits for the user. It can't be swiped away: it needs an answer. */
export function ApprovalSheet(props: { request: ApprovalRequest | undefined; onAnswer: (id: number, decision: "allow" | "deny") => void }) {
  return (
    <Sheet
      open={props.request !== undefined}
      onOpenChange={() => {}}
      title="Allow this?"
      modal
      medium
      testID="approval"
      footer={
        <ButtonRow>
          <Button label="Don't allow" variant="secondary" onPress={() => props.onAnswer(props.request!.id, "deny")} testID="deny" />
          <Button label="Allow" icon="shield-check" variant="primary" onPress={() => props.onAnswer(props.request!.id, "allow")} testID="allow" />
        </ButtonRow>
      }
    >
      <If when={props.request}>
        {(request) => (
          <View class="gap-3">
            <Text class="text-base text-foreground">{`Pi wants to use ${toolTitle(request().tool)}.`}</Text>
            <Text class="select-text rounded-(--radius) bg-sunken p-3 font-mono text-sm text-foreground">
              {JSON.stringify(request().arguments, null, 2)}
            </Text>
            <Text class="text-sm text-muted-foreground">Choose “Always allow” for this tool in Settings › Tool permissions.</Text>
          </View>
        )}
      </If>
    </Sheet>
  );
}

/** Picks the conversation's model and how hard it thinks. */
export function ModelSheet(props: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  models: ModelInfo[];
  current: ModelRef | undefined;
  thinking: ThinkingLevel;
  onChoose: (model: ModelRef, thinking: ThinkingLevel) => void;
  onAddKey: () => void;
}) {
  const current = () => props.models.find((m) => m.provider === props.current?.provider && m.id === props.current?.modelId);
  const levels = () => current()?.thinkingLevels ?? thinkingLevels;
  const providers = () => [...new Set(props.models.map((m) => m.providerName))];
  return (
    <Sheet open={props.open} onOpenChange={props.onOpenChange} title="Model" medium testID="model-sheet">
      <If when={current()?.reasoning}>
        <Select
          label="Thinking"
          value={props.thinking}
          options={levels().map((level) => ({ value: level, label: level === "xhigh" ? "Extra high" : level[0]!.toUpperCase() + level.slice(1) }))}
          onChange={(level) => props.onChoose(props.current!, level as ThinkingLevel)}
          testID="thinking"
        />
      </If>
      <If when={props.models.length > 0} else={<Empty icon="key-round" title="No models yet" detail="Add an API key to use a provider's models." action={<Button label="Add a key" onPress={props.onAddKey} />} />}>
        <Each of={providers()}>
          {(provider) => (
            <Section title={provider()}>
              <Each of={props.models.filter((m) => m.providerName === provider())} key={(m) => `${m.provider}/${m.id}`}>
                {(model) => (
                  <Row
                    title={model().name}
                    detail={model().reasoning ? "Thinks" : undefined}
                    selected={model().provider === props.current?.provider && model().id === props.current?.modelId}
                    onPress={() => props.onChoose({ provider: model().provider, modelId: model().id }, props.thinking)}
                    testID={`model-${model().provider}-${model().id}`}
                  />
                )}
              </Each>
            </Section>
          )}
        </Each>
      </If>
    </Sheet>
  );
}
