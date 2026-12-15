# Pi on NSH: design

Pi is a chat app for one person's own agent: conversations with tools, approvals, and the settings that wire it up.
The NSH app follows the iOS app (`App/`), on iOS and Android first; the desktops get the same screens with compact
controls.

## Targets

- **Mobile (iOS, Android)**: the system navigation stack and header, swipe and predictive back, sheets from the bottom,
  44pt / 48dp targets, the keyboard pushing the composer up.
- **Desktop (macOS, Linux, Windows)**: one window, the same stack with the app's own header, compact pointer controls,
  sheets on the right, tooltips on icon buttons.

## Foundations

- **Tokens** are in `theme.json`, light and dark: surfaces (`background`, `card`, `sunken`, `raised`), text
  (`foreground`, `muted-foreground`, `faint`), `primary` (the iOS blue), state washes (`hover`, `pressed`), status
  colors with their tints, `bubble` for the user's messages and `code` for code. Radii: `radius-sm` 8, `radius` 12,
  `radius-lg` 18, `radius-bubble` 20.
- **Motion tokens** are in `src/ui/motion.ts`: `instant` 120ms (washes), `fast` 180ms (presses), `base` 240ms
  (swaps, popups leaving), `slow` 360ms (reveals, arrivals); distances 4 / 8 / 16pt; presses scale to 0.97 (icon
  buttons 0.95) on a soft settle. Reduced motion: every motion lands at its end, presses do not scale.
- **The `ui` layer** (`src/ui/`) is the only place controls are styled: `Button`, `IconButton`, `Field`,
  `TextInput`, `Select`, `Section` / `Row` / `SwitchRow`, `Sheet`, `Dialog`, `Menu`, `Card`, `Badge`, `Empty`,
  `Markdown`, `Spinner`, `Icon` (Lucide, ISC), `Page`.

## Screens and their motion

Every line was written before the screen's code. "RM" is what reduced motion does.

### Conversations (the first page)

| Change | Motion | RM |
|---|---|---|
| Row pressed | Wash deepens (`pressed`), `instant` | Same |
| Compose / Settings / Search pressed | Icon button scales 0.95, `fast`, soft settle | No scale |
| The list's rows on first open | A wave: each rises 8pt and fades in, 40ms apart, capped at 10 rows, `slow`, ease-out; once per page entry | Instant |
| A conversation added (sent from elsewhere) or removed | Row enters as above; removal leaves at once (the list closes the gap natively) | Instant |
| A busy conversation | A spinner in its row while it runs; stops at rest | Spinner rests as a still mark |
| Row menu (rename, archive, delete) opens | Grows from its trigger, 0.97 → 1, slides 8pt, `slow`; leaves `base` | Appears at once |
| Delete confirmation | Dialog rises 10pt from 0.97 while the scrim fades, `slow` | Appears at once |
| Search results replace the list | Cross-fade, `base` | Instant |
| Offline / waiting for network | A status line fades in under the header, `base` | Instant |
| Empty state | Logo and text fade in, `slow` | Instant |

### Conversation

| Change | Motion | RM |
|---|---|---|
| Send pressed | Round button scales 0.95, `fast` | No scale |
| Send ↔ Stop while the answer is written | Glyph swap: arrow shrinks and fades, square grows in, `base` | Instant swap |
| Message sent | The user's bubble rises 16pt and fades in, `slow`, ease-out | Instant |
| Answer arriving | The live row fades in, `base`; text streams in place with a breathing caret | Caret rests |
| Thinking / tool running | Spinner beside the tool's name; the card's status glyph swaps to a check or an x when done, `base` | Still marks |
| Tool card expands (arguments, output) | Chevron turns 90°, `base`; the body appears below (layout change by the user) | Instant |
| Answer finished | The row's actions (copy, fork) fade in, `fast` | Instant |
| Approval needed | Sheet rises from the bottom (phones; from the right on desktops), the system's sheet motion | System's |
| Model / thinking picker | Sheet, as above; the chosen row's check swaps in, `base` | Instant |
| Queued message (sent while busy) | Chip fades in above the composer, `base`; leaves `base` when it is sent | Instant |
| Conversation opens | Messages are already in place at the end (no wave for history); new ones arrive as above | — |
| Error under an answer | Card fades in, `base` | Instant |

### Settings

| Change | Motion | RM |
|---|---|---|
| Row pressed | Wash, `instant` | Same |
| A page pushed or popped | The platform's navigation transition | Platform's |
| Switch toggled | Thumb slides, track color fades, `fast` | Instant |
| Select opens | Grows from its trigger, `slow`; leaves `base` | At once |
| Saving (a key, a server, a host) | Button shows a spinner in place of its icon, `base`; then the page pops | Still mark |
| Status of an MCP server or SSH host changes | Badge color fades, `base` | Instant |
| Validation error | Error text fades in rising 4pt, `base` | Instant |
| Remove confirmation | Dialog rises 10pt from 0.97, `slow` | At once |
| Usage totals load | Spinner gives way to the numbers by cross-fade, `base` | Instant |

## Copy

Sentence case, verbs on buttons ("Save key", "Add server", "Test connection"), no "please". Errors say what to do next.
The model is "Pi"; the user's machines are "hosts".
