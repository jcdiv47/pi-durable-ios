// The app's `ui` layer: every control a feature uses, styled from the theme's tokens with its states and motion
// inside. Features compose these and layout primitives (`View`, `Text`, `Scroll`, `List`); they never import controls
// from `nsh/base` or write colors, radii or font sizes.

export { Button, ButtonRow, IconButton, SendButton, type ButtonSize, type ButtonVariant } from "./Button";
export { Field, TextInput, type InputKind } from "./Field";
export { Icon, type IconName, type IconTone } from "./Icon";
export { ListItem, Row, Section, SwitchRow } from "./List";
export { Markdown } from "./Markdown";
export { arrive, duration, enterDelay, reveal, transition } from "./motion";
export { Dialog, Menu, MenuItem, MenuSeparator, MenuTrigger, Sheet } from "./Overlay";
export { Page, systemHeader } from "./Page";
export { Select, type SelectOption } from "./Select";
export { Spinner } from "./Spinner";
export { Badge, type BadgeTone, Card, Empty, PiLogo, StatusLine } from "./Surface";
export { confirm, prompt } from "./alerts";
