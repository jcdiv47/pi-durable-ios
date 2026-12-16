import { View } from "nsh";
import type { IconTone } from "./Icon";

const sizes = { sm: "size-3.5 border-2", md: "size-4 border-2", lg: "size-6 border-[2.5px]" } as const;

const tones: Partial<Record<IconTone, string>> = {
  foreground: "border-t-foreground",
  muted: "border-t-muted-foreground",
  faint: "border-t-faint",
  primary: "border-t-primary",
  "on-primary": "border-t-primary-foreground",
  destructive: "border-t-destructive",
  warning: "border-t-warning",
};

/**
 * Waiting that is real: a ring turning natively. At rest under reduced motion (`motion-reduce:animate-none`), where
 * the label beside it still says what is happening.
 */
export function Spinner(props: { size?: keyof typeof sizes; tone?: IconTone; label?: string }) {
  return (
    <View
      role="progressbar"
      accessibilityLabel={props.label ?? "Loading"}
      accessibilityElementsHidden={props.label === undefined}
      class={`${sizes[props.size ?? "md"]} animate-spin rounded-full border-border-strong motion-reduce:animate-none ${
        tones[props.tone ?? "muted"] ?? "border-t-muted-foreground"
      }`}
    />
  );
}
