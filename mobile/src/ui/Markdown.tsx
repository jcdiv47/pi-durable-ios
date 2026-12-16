import { type JSX, openUrl, platform, token } from "nsh";
import { TextView } from "nsh/base";

const touch = !platform.desktop;

/**
 * A reply's Markdown through `TextView`, at a chat's scale and in the theme's colors. While a reply streams, only the
 * block being written renders again, syntax it leaves open shows as if closed, and `caret` sits at its end. Links open
 * outside the app; code blocks carry a copy action.
 */
export function Markdown(props: { text: string; streaming?: boolean; caret?: JSX.Element; muted?: boolean; testID?: string }) {
  return (
    <TextView
      markdown={props.text}
      options={{ streaming: !!props.streaming }}
      selectable
      testID={props.testID}
      streamingCaret={props.caret}
      codeBlockScrollbar={false}
      codeBlockActions={[{ id: "copy", label: "Copy code" }]}
      onLinkPress={({ url }) => {
        if (/^https?:\/\//i.test(url)) void openUrl(url);
      }}
      styles={{
        root: {
          gap: 10,
          fontSize: touch ? 16 : 14,
          lineHeight: touch ? 23 : 21,
          color: token(props.muted ? "muted-foreground" : "foreground"),
        },
        heading1: { fontSize: touch ? 21 : 18, lineHeight: 28 },
        heading2: { fontSize: touch ? 18 : 16, lineHeight: 24 },
        heading3: { fontSize: touch ? 16 : 14, lineHeight: 22 },
        code: { color: token("code") },
        codeBlockCode: { color: token("code") },
        link: { color: token("primary") },
      }}
      classes={{
        codeBlock: "rounded-(--radius) border border-border bg-sunken",
        code: "rounded-sm bg-sunken font-mono",
        blockquote: "border-l-2 border-border-strong pl-3",
      }}
    />
  );
}
