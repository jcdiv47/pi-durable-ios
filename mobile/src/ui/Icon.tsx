import { Image, token } from "nsh";
import { type IconName, icons } from "./icon-set";

export type { IconName } from "./icon-set";

/** The colors an icon takes, by meaning. */
export type IconTone =
  | "foreground"
  | "muted"
  | "faint"
  | "primary"
  | "on-primary"
  | "destructive"
  | "on-destructive"
  | "success"
  | "warning";

const toneToken = {
  foreground: "foreground",
  muted: "muted-foreground",
  faint: "faint",
  primary: "primary",
  "on-primary": "primary-foreground",
  destructive: "destructive",
  "on-destructive": "destructive-foreground",
  success: "success",
  warning: "warning",
} as const;

/** Icon sizes in points: one step under the text beside it. */
export const iconSize = { sm: 14, md: 16, lg: 20, xl: 24 } as const;

/**
 * A Lucide icon, tinted from the theme. Decorative by default (hidden from screen readers): the control around it
 * carries the name. Give `label` for an icon that stands alone and means something.
 */
export function Icon(props: { name: IconName; size?: keyof typeof iconSize; tone?: IconTone; label?: string }) {
  const size = () => iconSize[props.size ?? "md"];
  return (
    <Image
      src={icons[props.name]}
      accessibilityLabel={props.label}
      accessibilityElementsHidden={props.label === undefined}
      style={{
        width: size(),
        height: size(),
        flexShrink: 0,
        tintColor: token(toneToken[props.tone ?? "foreground"]),
      }}
    />
  );
}
