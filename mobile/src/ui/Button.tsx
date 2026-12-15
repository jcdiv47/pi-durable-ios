import { type JSX, platform, Text, View } from "nsh";
import { Button as BaseButton } from "nsh/base";
import { Icon, type IconName, type IconTone } from "./Icon";
import { Spinner } from "./Spinner";
import { transition } from "./motion";

export type ButtonVariant = "primary" | "secondary" | "outline" | "ghost" | "danger";
export type ButtonSize = "sm" | "md" | "lg";

/** Phones and tablets get touch heights (44pt targets); the desktops their compact ones. */
const touch = !platform.desktop;

/** Height, padding, text and radius per size: one size sets them together. */
const sizes: Record<ButtonSize, { box: string; text: string; icon: "sm" | "md" | "lg"; square: string }> = touch
  ? {
      sm: { box: "h-9 px-3 gap-1.5 rounded-(--radius-sm)", text: "text-sm", icon: "sm", square: "size-9 rounded-(--radius-sm)" },
      md: { box: "h-11 px-4 gap-2 rounded-(--radius)", text: "text-base", icon: "md", square: "size-11 rounded-(--radius)" },
      lg: { box: "h-12 px-5 gap-2 rounded-(--radius)", text: "text-base", icon: "lg", square: "size-12 rounded-(--radius)" },
    }
  : {
      sm: { box: "h-6 px-2 gap-1 rounded-(--radius-sm)", text: "text-xs", icon: "sm", square: "size-6 rounded-(--radius-sm)" },
      md: { box: "h-8 px-3 gap-1.5 rounded-(--radius-sm)", text: "text-sm", icon: "md", square: "size-8 rounded-(--radius-sm)" },
      lg: { box: "h-10 px-4 gap-2 rounded-(--radius)", text: "text-sm", icon: "md", square: "size-10 rounded-(--radius)" },
    };

/** Each variant's rest, hover and pressed treatment, from tokens. Disabled shows neither hover nor press. */
const variants: Record<ButtonVariant, { box: string; text: string; icon: IconTone }> = {
  primary: {
    box: "bg-primary hover:bg-primary-hover active:bg-primary-active disabled:bg-primary",
    text: "text-primary-foreground",
    icon: "on-primary",
  },
  secondary: {
    box: "bg-secondary hover:bg-accent active:bg-pressed disabled:bg-secondary",
    text: "text-secondary-foreground",
    icon: "foreground",
  },
  outline: {
    box: "border border-border-strong bg-transparent hover:bg-hover active:bg-pressed disabled:bg-transparent",
    text: "text-foreground",
    icon: "foreground",
  },
  ghost: {
    box: "bg-transparent hover:bg-hover active:bg-pressed disabled:bg-transparent",
    text: "text-foreground",
    icon: "foreground",
  },
  danger: {
    box: "bg-destructive-tint hover:bg-destructive-tint active:bg-destructive-tint disabled:bg-destructive-tint",
    text: "text-destructive",
    icon: "destructive",
  },
};

const focusRing = "focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 focus-visible:ring-offset-background";

/** A button: an action of the app. `loading` keeps its size, dims it and says it is busy. */
export function Button(props: {
  label: string;
  onPress?: () => void;
  variant?: ButtonVariant;
  size?: ButtonSize;
  icon?: IconName;
  disabled?: boolean;
  loading?: boolean;
  /** Stretches across its row. */
  block?: boolean;
  testID?: string;
  accessibilityHint?: string;
}) {
  const size = () => sizes[props.size ?? "md"];
  const variant = () => variants[props.variant ?? "secondary"];
  return (
    <BaseButton
      onPress={props.onPress}
      disabled={props.disabled || props.loading}
      busy={props.loading}
      accessibilityLabel={props.label}
      accessibilityHint={props.accessibilityHint ?? null}
      testID={props.testID}
      class={`flex-row items-center justify-center ${size().box} ${variant().box} ${transition.press} ${focusRing} disabled:opacity-50 ${
        props.block ? "self-stretch" : "self-start"
      } ${props.loading ? "opacity-70" : ""}`}
    >
      <If when={props.loading} else={<If when={props.icon}>{(name) => <Icon name={name()} size={size().icon} tone={variant().icon} />}</If>}>
        <Spinner size="sm" tone={variant().icon} />
      </If>
      <Text class={`${size().text} truncate font-medium ${variant().text}`}>
        {props.label}
      </Text>
    </BaseButton>
  );
}

/** A square button with one icon. Its `label` is what a screen reader says, and the desktops' tooltip. */
export function IconButton(props: {
  icon: IconName;
  label: string;
  onPress?: () => void;
  variant?: ButtonVariant;
  size?: ButtonSize;
  disabled?: boolean;
  selected?: boolean;
  /** Round, for a control that floats or sends (the composer's). */
  round?: boolean;
  testID?: string;
  children?: JSX.Element;
}) {
  const size = () => sizes[props.size ?? "md"];
  const variant = () => variants[props.variant ?? "ghost"];
  return (
    <BaseButton
      onPress={props.onPress}
      disabled={props.disabled}
      selected={props.selected}
      accessibilityLabel={props.label}
      tooltip={platform.desktop ? props.label : undefined}
      testID={props.testID}
      hitSlop={touch && props.size === "sm" ? 4 : undefined}
      class={`items-center justify-center ${size().square} ${props.round ? "rounded-full" : ""} ${variant().box} ${
        props.selected ? "bg-pressed" : ""
      } ${transition.pressIcon} ${focusRing} disabled:opacity-40`}
    >
      <Icon name={props.icon} size={size().icon} tone={variant().icon} />
      {props.children}
    </BaseButton>
  );
}

/** A row of buttons, as a form's or a dialog's footer: Cancel first, the commit last. */
export function ButtonRow(props: { children: JSX.Element; end?: boolean }) {
  return <View class={`flex-row flex-wrap items-center gap-2 ${props.end === false ? "" : "justify-end"}`}>{props.children}</View>;
}

/**
 * The composer's round send button, which becomes Stop while Pi answers: the arrow shrinks and fades as the square
 * grows in (`base`), and back.
 */
export function SendButton(props: { busy: boolean; disabled?: boolean; onSend: () => void; onStop: () => void; testID?: string }) {
  const glyph = (shown: boolean) =>
    `absolute transition duration-240 ease-in-out motion-reduce:transition-none ${shown ? "opacity-100 scale-100" : "opacity-0 scale-[0.25]"}`;
  return (
    <BaseButton
      onPress={() => (props.busy ? props.onStop() : props.onSend())}
      disabled={!props.busy && props.disabled}
      accessibilityLabel={props.busy ? "Stop" : "Send"}
      tooltip={platform.desktop ? (props.busy ? "Stop" : "Send") : undefined}
      testID={props.testID}
      class={`${touch ? "size-9" : "size-8"} items-center justify-center rounded-full ${
        props.busy ? "bg-foreground" : "bg-primary"
      } ${transition.pressIcon} transition-colors ${focusRing} disabled:opacity-40`}
    >
      <View class={glyph(!props.busy)}>
        <Icon name="arrow-up" size="md" tone="on-primary" />
      </View>
      <View class={glyph(props.busy)}>
        <Icon name="square" size="sm" tone="on-primary" />
      </View>
    </BaseButton>
  );
}
