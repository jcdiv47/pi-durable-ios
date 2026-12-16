import { Image, type JSX, Text, View } from "nsh";
import { Icon, type IconName, type IconTone } from "./Icon";
import piLogo from "./pi-logo.svg";

/** A card on the page: a tool call, a result, a notice. Content takes the card's inset. */
export function Card(props: { children: JSX.Element; tone?: "default" | "danger" | "warning"; testID?: string }) {
  const tone = () =>
    props.tone === "danger"
      ? "border-destructive/30 bg-destructive-tint"
      : props.tone === "warning"
        ? "border-warning/30 bg-warning-tint"
        : "border-border bg-surface";
  return (
    <View testID={props.testID} class={`overflow-hidden rounded-(--radius) border ${tone()}`}>
      {props.children}
    </View>
  );
}

export type BadgeTone = "neutral" | "primary" | "success" | "warning" | "danger";

const badgeTones: Record<BadgeTone, { box: string; text: string }> = {
  neutral: { box: "bg-sunken", text: "text-muted-foreground" },
  primary: { box: "bg-primary-tint", text: "text-primary" },
  success: { box: "bg-success-tint", text: "text-success" },
  warning: { box: "bg-warning-tint", text: "text-warning" },
  danger: { box: "bg-destructive-tint", text: "text-destructive" },
};

/** A short state for scanning: "Ask", "Off", "3 tools". Neutral unless the state truly carries a meaning. */
export function Badge(props: { label: string; tone?: BadgeTone }) {
  return (
    <View class={`self-start rounded-(--radius-sm) px-1.5 py-0.5 ${badgeTones[props.tone ?? "neutral"].box}`}>
      <Text class={`text-xs font-medium ${badgeTones[props.tone ?? "neutral"].text}`}>{props.label}</Text>
    </View>
  );
}

/** What a place shows when it has nothing yet: what it is for, and the one action that fills it. */
export function Empty(props: { icon?: IconName; title: string; detail?: string; action?: JSX.Element; logo?: boolean }) {
  return (
    <View class="flex-1 items-center justify-center gap-3 px-8 py-12">
      <If when={props.logo} else={<If when={props.icon}>{(name) => <Icon name={name()} size="xl" tone="faint" />}</If>}>
        <PiLogo size={48} />
      </If>
      <Text role="header" class="text-center text-lg font-semibold text-foreground">
        {props.title}
      </Text>
      <If when={props.detail}>
        <Text class="text-center text-base text-muted-foreground">{props.detail}</Text>
      </If>
      <If when={props.action}>
        <View class="pt-2">{props.action}</View>
      </If>
    </View>
  );
}

/** The Pi mark. */
export function PiLogo(props: { size?: number }) {
  return (
    <Image
      src={piLogo}
      accessibilityLabel="Pi"
      style={{ width: props.size ?? 28, height: props.size ?? 28 }}
    />
  );
}

/** A line of status under a control or in a card: an icon in a fixed lane, then the words. */
export function StatusLine(props: { icon: IconName; tone?: IconTone; text: string }) {
  const textTone = () =>
    props.tone === "destructive" ? "text-destructive" : props.tone === "warning" ? "text-warning" : props.tone === "success" ? "text-success" : "text-muted-foreground";
  return (
    <View class="flex-row items-start gap-2">
      <View class="h-5 justify-center">
        <Icon name={props.icon} size="sm" tone={props.tone ?? "muted"} />
      </View>
      <Text class={`flex-1 text-sm ${textTone()}`}>{props.text}</Text>
    </View>
  );
}
