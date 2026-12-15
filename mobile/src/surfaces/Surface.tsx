// A surface the agent designed, drawn as a chat card (PiUI's `SurfaceView` in the `card` family, Render/*.swift). The
// spec is read with the same model as the host that validated it (js/src/surfaces), so what validates is what draws;
// whatever the validator would reject is skipped, never an error. Colors and symbols go through ./tokens.ts.
//
// Motion inventory:
// - Ring progress changes (a new value or goal): the arc sweeps to it, `base`, the plot's update motion. Reduced
//   motion: it jumps.
// - Checklist row pressed: the ui press scale (`transition.press`); its glyph swaps from the empty ring to the check
//   with a color fade, `instant`. Reduced motion: no scale.
// - ActionRow buttons: the ui Button's own press and hover.
// - Values that tick (countdowns, `$time.now`): text updates in place, no motion (it changes every second).
// - The card arriving: the chat's message motion owns it; the card adds none.

import { cleanup, computed, effect, type JSX, openUrl, signal, Text, View } from "nsh";
import { Arc, Area, Bar, Line, Plot } from "nsh/base/plot";
import {
	actionId,
	asArray,
	asBool,
	asNumber,
	asObject,
	asString,
	field,
	formatNumber,
	normalize,
	parseSpec,
	resolveDate,
	resolveItems,
	resolveNumber,
	resolveSeries,
	resolveText,
	specAction,
	surfaceData,
	visibleSlots,
	type Json,
	type Slot,
	type SurfaceAction,
	type SurfaceData,
	type SurfaceSpec,
} from "../../../js/src/surfaces/index";
import { Badge, Button, Card, duration, Icon, type IconName, transition } from "../ui";
import { clock, shortTime, styled } from "./format";
import { badgeTone, symbolIcon, tone, type Tone, type ToneName } from "./tokens";

export type SurfaceCardAction = SurfaceAction & {
	/** The action's ID in the spec (`a1.0`, `t0.2`): what a widget would hand its App Intent. */
	id: string;
};

const placeholder = "—";

/** What every slot reads: the parsed spec, the values its bindings resolve against, and where its taps go. */
type Scope = {
	spec: () => SurfaceSpec;
	data: () => SurfaceData;
	act: (id: string) => void;
	/** Whether taps do anything: without `onAction` a card is inert, as iOS chat cards are. */
	canAct: () => boolean;
};

export function SurfaceCard(props: {
	spec: unknown;
	values: Record<string, unknown>;
	onAction?(action: SurfaceCardAction): void;
	testID?: string;
}) {
	const spec = computed(() => parseSpec(normalize(props.spec)));
	const slots = computed(() => visibleSlots(spec(), "card"));
	const now = signal(new Date());
	// Timers tick every second; relative times and `$time.now` only need the minute.
	const ticksBySecond = computed(() => slots().some((slot) => ticks(slot.props)));
	effect(() => {
		const id = setInterval(() => now.set(new Date()), ticksBySecond() ? 1000 : 30_000);
		cleanup(() => clearInterval(id));
	});
	const data = computed(() => surfaceData({ doc: (asObject(normalize(props.values)) ?? {}) as Record<string, Json>, now: now() }));
	const scope: Scope = {
		spec,
		data,
		act: (id) => {
			const action = specAction(spec(), id);
			if (action !== undefined) props.onAction?.({ ...action, id });
		},
		canAct: () => props.onAction !== undefined,
	};
	return (
		<Card testID={props.testID}>
			<View class="p-3.5">
				<If when={slots().length > 0} else={<EmptySurface />}>
					<Layout slots={slots()} layout={spec().layout} scope={scope} />
				</If>
			</View>
		</Card>
	);
}

/** Whether a slot shows a live timer (a Countdown or a Text node in `timer` style). */
function ticks(value: Json | undefined): boolean {
	if (Array.isArray(value)) return value.some(ticks);
	const object = asObject(value);
	if (object === undefined) return false;
	if (object.style === "timer" || object.dateStyle === "timer") return true;
	return Object.values(object).some(ticks);
}

function EmptySurface() {
	return (
		<View class="items-center gap-1 py-4">
			<Icon name="sparkles" size="lg" tone="faint" />
			<Text class="text-xs text-muted-foreground">Nothing to show here</Text>
		</View>
	);
}

const slotKey = (slot: Slot) => `${slot.index}:${slot.component}`;

/** `stack` (the default), `row`, `split` (the first slot left, the rest stacked right) or `grid` (two columns). */
function Layout(props: { slots: Slot[]; layout: string | undefined; scope: Scope }) {
	const pairs = () => {
		const rows: Slot[][] = [];
		for (let i = 0; i < props.slots.length; i += 2) rows.push(props.slots.slice(i, i + 2));
		return rows;
	};
	const each = (slots: Slot[], wrap: string) => (
		<Each of={slots} key={slotKey}>
			{(slot) => (
				<View class={wrap}>
					<SlotView slot={slot()} scope={props.scope} />
				</View>
			)}
		</Each>
	);
	return (
		<>
			{props.layout === "row" ? (
				<View class="flex-row items-start gap-3">{each(props.slots, "min-w-0 flex-1")}</View>
			) : props.layout === "split" && props.slots.length > 1 ? (
				<View class="flex-row items-start gap-3.5">
					<View class="min-w-0 flex-1">
						<SlotView slot={props.slots[0]!} scope={props.scope} />
					</View>
					<View class="min-w-0 flex-1 gap-2">{each(props.slots.slice(1), "")}</View>
				</View>
			) : props.layout === "grid" ? (
				<View class="gap-2.5">
					<Each of={pairs()} key={(row) => row.map(slotKey).join("|")}>
						{(row) => (
							<View class="flex-row items-start gap-3">
								{each(row(), "min-w-0 flex-1")}
								<If when={row().length === 1}>
									<View class="flex-1" />
								</If>
							</View>
						)}
					</Each>
				</View>
			) : (
				<View class="gap-2.5">{each(props.slots, "")}</View>
			)}
		</>
	);
}

type SlotProps = { slot: Slot; scope: Scope };

/** One slot: its component. A row is keyed by its component, so the switch is read once. */
function SlotView(props: SlotProps) {
	switch (props.slot.component) {
		case "MetricTile":
			return <MetricTile {...props} />;
		case "Ring":
			return <Ring {...props} />;
		case "Sparkline":
			return <Sparkline {...props} />;
		case "BarStrip":
			return <BarStrip {...props} />;
		case "NextUp":
			return <NextUp {...props} />;
		case "Countdown":
			return <Countdown {...props} />;
		case "Checklist":
			return <Checklist {...props} />;
		case "Timeline":
			return <Timeline {...props} />;
		case "Quote":
			return <Quote {...props} />;
		case "StatGrid":
			return <StatGrid {...props} />;
		case "Header":
			return <Header {...props} />;
		case "Badge":
			return <BadgeSlot {...props} />;
		case "ActionRow":
			return <ActionRow {...props} />;
		case "ImageCard":
			return <ImageCard {...props} />;
		case "Custom":
			return <NodeView node={props.slot.props.tree ?? null} scope={props.scope} />;
		default:
			return <></>;
	}
}

/** Typed reads of a slot's props through the data (`SlotReader`). */
function reader(props: SlotProps) {
	const value = (key: string) => props.slot.props[key];
	return {
		text: (key: string) => resolveText(props.scope.data(), value(key)),
		number: (key: string) => resolveNumber(props.scope.data(), value(key)),
		date: (key: string) => resolveDate(props.scope.data(), value(key)),
		/** A literal option (`trend`, `style`, symbols): never bound. */
		literal: (key: string) => asString(value(key)),
		int: (key: string) => {
			const n = asNumber(value(key));
			return n === undefined ? undefined : Math.trunc(n);
		},
		icon: (key = "symbol") => symbolIcon(asString(value(key))),
		/** The slot's tint, else the spec's, else the component's own color. */
		tint: (fallback: ToneName): Tone => tone(asString(value("tint")) ?? props.scope.spec().tint, fallback),
		now: () => props.scope.data().now,
	};
}

function SymbolLabel(props: { icon: IconName | undefined; tone: Tone; text: string; class: string }) {
	return (
		<View class="min-w-0 flex-row items-center gap-1">
			<If when={props.icon}>{(name) => <Icon name={name()} size="sm" tone={props.tone.icon} />}</If>
			<Text class={`line-clamp-1 min-w-0 shrink ${props.class}`}>
				{props.text}
			</Text>
		</View>
	);
}

function MetricTile(props: SlotProps) {
	const r = reader(props);
	const trend = () => r.literal("trend") ?? (r.text("delta") !== undefined ? "flat" : undefined);
	return (
		<View class="gap-0.5">
			<SymbolLabel icon={r.icon()} tone={r.tint("primary")} text={r.text("label") ?? ""} class="text-xs font-semibold text-muted-foreground" />
			<View class="flex-row items-baseline gap-1">
				<Text class="line-clamp-1 shrink text-3xl font-bold text-foreground" style={{ fontVariant: ["tabular-nums"] }} adjustsFontSizeToFit minimumFontScale={0.5}>
					{r.text("value") ?? placeholder}
				</Text>
				<If when={r.text("unit")}>{(unit) => <Text class="text-sm font-semibold text-muted-foreground">{unit()}</Text>}</If>
			</View>
			<If when={trend()}>
				{(direction) => (
					<View class="flex-row items-center gap-0.5">
						<If when={direction() === "up" || direction() === "down"}>
							<Icon name={direction() === "up" ? "arrow-up" : "arrow-down"} size="sm" tone={direction() === "up" ? "success" : "destructive"} />
						</If>
						<If when={r.text("delta")}>
							{(delta) => (
								<Text class={`text-xs font-semibold ${direction() === "up" ? "text-success" : direction() === "down" ? "text-destructive" : "text-muted-foreground"}`}>
									{delta()}
								</Text>
							)}
						</If>
					</View>
				)}
			</If>
		</View>
	);
}

function Ring(props: SlotProps) {
	const r = reader(props);
	const goal = () => Math.max(r.number("goal") ?? 1, 0.0001);
	const progress = () => Math.min(Math.max((r.number("value") ?? 0) / goal(), 0), 1);
	const value = () => {
		const n = r.number("value");
		return n === undefined ? placeholder : formatNumber(n);
	};
	const t = () => r.tint("success");
	return (
		<View class="items-center gap-1.5">
			<View class="size-28 items-center justify-center">
				<Plot
					data={[]}
					interactive={false}
					motion={{ update: { duration: duration.base, easing: "easeInOut" } }}
					accessibilityLabel={`${r.text("label") ?? "Progress"}: ${value()} of ${formatNumber(goal())}`}
					class="absolute inset-0"
				>
					<Arc innerRadius="84%" class={t().track} />
					<Arc innerRadius="84%" endAngle={progress() * 2 * Math.PI} cornerRadius={8} class={t().fill} />
				</Plot>
				<View class="items-center px-3">
					<If when={r.icon()}>{(name) => <Icon name={name()} size="sm" tone={t().icon} />}</If>
					<Text class="line-clamp-1 text-base font-bold text-foreground" style={{ fontVariant: ["tabular-nums"] }} adjustsFontSizeToFit minimumFontScale={0.5}>
						{value()}
					</Text>
					<Text class="line-clamp-1 text-xs text-muted-foreground">
						/ {formatNumber(goal())}
					</Text>
				</View>
			</View>
			<If when={r.text("label")}>
				{(label) => (
					<Text class="line-clamp-1 text-xs font-semibold text-muted-foreground">
						{label()}
					</Text>
				)}
			</If>
		</View>
	);
}

function Sparkline(props: SlotProps) {
	const r = reader(props);
	const series = () => resolveSeries(props.scope.data(), props.slot.props.series).values;
	const marked = () => {
		const values = series();
		if (values.length === 0) return undefined;
		switch (r.literal("highlight") ?? "last") {
			case "none":
				return undefined;
			case "max":
				return values.indexOf(Math.max(...values));
			case "min":
				return values.indexOf(Math.min(...values));
			default:
				return values.length - 1;
		}
	};
	const markedText = () => {
		const index = marked();
		if (index === undefined) return undefined;
		const unit = r.text("unit");
		return formatNumber(series()[index]!) + (unit === undefined ? "" : ` ${unit}`);
	};
	const t = () => r.tint("primary");
	return (
		<View class="gap-1">
			<View class="flex-row items-baseline justify-between gap-1">
				<Text class="line-clamp-1 shrink text-xs font-semibold text-muted-foreground">
					{r.text("label") ?? ""}
				</Text>
				<If when={markedText()}>{(text) => <Text class="text-sm font-bold text-foreground">{text()}</Text>}</If>
			</View>
			<If when={series().length >= 2} else={<Text class="text-muted-foreground">{placeholder}</Text>}>
				<Plot
					data={series().map((v) => ({ v }))}
					y="v"
					interactive={false}
					accessibilityLabel={`${r.text("label") ?? "Trend"}: ${series().map(formatNumber).join(", ")}`}
					class="h-10 self-stretch"
				>
					<Area y1="v" class={t().track} />
					<Line y="v" class={`${t().stroke} stroke-2`} />
				</Plot>
			</If>
		</View>
	);
}

function BarStrip(props: SlotProps) {
	const r = reader(props);
	const series = () => resolveSeries(props.scope.data(), props.slot.props.series);
	const labels = () => {
		const own = asArray(props.slot.props.labels);
		return own === undefined ? series().labels : own.map((label) => asString(label) ?? "");
	};
	/** The last bar solid, the rest washed: two stacked bars so each row has one. */
	const rows = () => {
		const values = series().values;
		return values.map((v, i) => (i === values.length - 1 ? { last: v } : { rest: v }));
	};
	const t = () => r.tint("warning");
	return (
		<View class="gap-1">
			<If when={r.text("label")}>
				{(label) => (
					<Text class="line-clamp-1 text-xs font-semibold text-muted-foreground">
						{label()}
					</Text>
				)}
			</If>
			<If when={series().values.length > 0} else={<Text class="text-muted-foreground">{placeholder}</Text>}>
				<Plot
					data={rows()}
					xScale={{ type: "band", paddingInner: 0.3 }}
					interactive={false}
					accessibilityLabel={`${r.text("label") ?? "Bars"}: ${series().values.map(formatNumber).join(", ")}`}
					class="h-12 self-stretch"
				>
					<Bar value="rest" stack="bars" cornerRadii={3} class={t().track} />
					<Bar value="last" stack="bars" cornerRadii={3} class={t().fill} />
				</Plot>
				<If when={labels().length > 0}>
					<View class="flex-row">
						<Each of={series().values.map((_, i) => labels()[i] ?? "")}>
							{(label) => <Text class="flex-1 text-center text-xs text-muted-foreground">{label()}</Text>}
						</Each>
					</View>
				</If>
			</If>
		</View>
	);
}

function NextUp(props: SlotProps) {
	const r = reader(props);
	const items = () => resolveItems(props.scope.data(), props.slot.props.source);
	const countdown = () => asBool(props.slot.props.showCountdown) ?? false;
	const t = () => r.tint("destructive");
	const when = (date: Date | undefined) => {
		if (date === undefined) return undefined;
		return countdown() && date > r.now() ? styled(date, "relative", r.now()) : shortTime(date, r.now());
	};
	return (
		<View class="gap-1.5">
			<SymbolLabel icon="clock" tone={t()} text={r.text("title") ?? "Up next"} class={`text-xs font-semibold ${t().text}`} />
			<If when={items().length === 0}>
				<Text class="text-sm text-muted-foreground">Nothing coming up</Text>
			</If>
			<Each of={items().slice(0, r.int("maxItems") ?? 4)} key={(item) => item.position}>
				{(item) => (
					<View class="flex-row gap-1.5">
						<View class={`w-1 self-stretch rounded-full ${t().solid}`} />
						<View class="min-w-0 flex-1 gap-px">
							<Text class="line-clamp-1 text-sm font-semibold text-foreground">
								{item().title}
							</Text>
							<Text class="line-clamp-1 text-xs text-muted-foreground">
								{[when(item().date), item().subtitle].filter((part) => part !== undefined).join("  ")}
							</Text>
						</View>
					</View>
				)}
			</Each>
		</View>
	);
}

function Countdown(props: SlotProps) {
	const r = reader(props);
	const t = () => r.tint("primary");
	return (
		<View class="gap-0.5">
			<If when={r.text("label")}>{(label) => <SymbolLabel icon={r.icon()} tone={t()} text={label()} class="text-xs font-semibold text-muted-foreground" />}</If>
			<Text
				class={`line-clamp-1 text-3xl font-bold ${r.date("date") === undefined ? "text-muted-foreground" : t().text}`}
				style={{ fontVariant: ["tabular-nums"] }}
				adjustsFontSizeToFit
				minimumFontScale={0.5}
				role="timer"
			>
				{(() => {
					const date = r.date("date");
					return date === undefined ? placeholder : styled(date, r.literal("style"), r.now());
				})()}
			</Text>
		</View>
	);
}

function Checklist(props: SlotProps) {
	const r = reader(props);
	const items = () => resolveItems(props.scope.data(), props.slot.props.items);
	const max = () => r.int("maxItems") ?? 6;
	const t = () => r.tint("warning");
	/** Rows of a $doc list flip their done; rows of $reminders.* complete the reminder. */
	const rowAction = (position: number, done: boolean, nativeId: string | undefined) => {
		const binding = asString(props.slot.props.items) ?? "";
		if (binding.startsWith("$doc.")) return actionId.item(props.slot.index, position);
		if (binding.startsWith("$reminders.") && !done && nativeId !== undefined) return actionId.reminder(props.slot.index, nativeId);
		return undefined;
	};
	return (
		<View class="gap-1">
			<If when={r.text("title")}>
				{(title) => (
					<Text class={`line-clamp-1 text-xs font-semibold ${t().text}`}>
						{title()}
					</Text>
				)}
			</If>
			<If when={items().length === 0}>
				<Text class="text-sm text-muted-foreground">All done</Text>
			</If>
			<Each of={items().slice(0, max())} key={(item) => item.position}>
				{(item) => {
					const id = () => (props.scope.canAct() ? rowAction(item().position, item().done, item().nativeId) : undefined);
					return (
						<View
							role="checkbox"
							accessibilityLabel={item().title}
							accessibilityState={{ checked: item().done, disabled: id() === undefined }}
							onPress={() => {
								const action = id();
								if (action !== undefined) props.scope.act(action);
							}}
							class={`min-h-8 flex-row items-center gap-2 rounded-(--radius-sm) ${id() === undefined ? "" : transition.press}`}
						>
							<If when={item().done} else={<View class={`size-4 rounded-full border-2 border-border-strong ${transition.colors}`} />}>
								<Icon name="circle-check" size="md" tone={t().icon} />
							</If>
							<Text class={`line-clamp-1 min-w-0 flex-1 text-sm ${item().done ? "text-muted-foreground line-through" : "text-foreground"}`}>
								{item().title}
							</Text>
						</View>
					);
				}}
			</Each>
			<If when={items().length > max()}>
				<Text class="text-xs text-muted-foreground">+{items().length - max()} more</Text>
			</If>
		</View>
	);
}

function Timeline(props: SlotProps) {
	const r = reader(props);
	const items = () => resolveItems(props.scope.data(), props.slot.props.items).slice(0, r.int("maxItems") ?? 6);
	const t = () => r.tint("primary");
	return (
		<View>
			<If when={r.text("title")}>
				{(title) => (
					<Text class={`line-clamp-1 pb-1 text-xs font-semibold ${t().text}`}>
						{title()}
					</Text>
				)}
			</If>
			<If when={items().length === 0}>
				<Text class="text-sm text-muted-foreground">Nothing scheduled</Text>
			</If>
			<Each of={items()} key={(item) => item.position}>
				{(item, index) => (
					<View class="flex-row gap-2">
						<Text class="w-11 text-right text-xs text-muted-foreground" style={{ fontVariant: ["tabular-nums"] }}>
							{item().date === undefined ? "" : shortTime(item().date!, r.now())}
						</Text>
						<View class="items-center">
							<View class={`mt-1 size-2 rounded-full ${t().solid}`} />
							<If when={index() < items().length - 1}>
								<View class={`w-px flex-1 ${t().solid} opacity-30`} />
							</If>
						</View>
						<View class="min-w-0 flex-1 pb-1.5">
							<Text class="line-clamp-1 text-sm font-medium text-foreground">
								{item().title}
							</Text>
							<If when={item().subtitle}>
								{(subtitle) => (
									<Text class="line-clamp-1 text-xs text-muted-foreground">
										{subtitle()}
									</Text>
								)}
							</If>
						</View>
					</View>
				)}
			</Each>
		</View>
	);
}

function Quote(props: SlotProps) {
	const r = reader(props);
	const emphasis = () => r.literal("emphasis") ?? "primary";
	const color = () => (emphasis() === "secondary" ? "text-muted-foreground" : emphasis() === "accent" ? tone(props.scope.spec().tint).text : "text-foreground");
	return (
		<View class="gap-1">
			<If when={r.icon()}>{(name) => <Icon name={name()} size="lg" tone={tone(props.scope.spec().tint).icon} />}</If>
			<Text class={`text-base ${color()}`}>{r.text("text") ?? placeholder}</Text>
			<If when={r.text("attribution")}>
				{(attribution) => (
					<Text class="line-clamp-1 text-xs text-muted-foreground">
						— {attribution()}
					</Text>
				)}
			</If>
		</View>
	);
}

function StatGrid(props: SlotProps) {
	const r = reader(props);
	const entries = () =>
		(asArray(props.slot.props.items) ?? []).slice(0, 4).map((item, position) => ({
			position,
			label: resolveText(props.scope.data(), field(item, "label")) ?? "",
			value: resolveText(props.scope.data(), field(item, "value")) ?? placeholder,
			unit: resolveText(props.scope.data(), field(item, "unit")),
			icon: symbolIcon(asString(field(item, "symbol"))),
		}));
	const rows = () => {
		const all = entries();
		const pairs: (typeof all)[] = [];
		for (let i = 0; i < all.length; i += 2) pairs.push(all.slice(i, i + 2));
		return pairs;
	};
	return (
		<View class="gap-2.5">
			<Each of={rows()} key={(row) => row[0]!.position}>
				{(row) => (
					<View class="flex-row gap-3.5">
						<Each of={row()} key={(entry) => entry.position}>
							{(entry) => (
								<View class="min-w-0 flex-1">
									<SymbolLabel icon={entry().icon} tone={r.tint("primary")} text={entry().label} class="text-xs font-medium text-muted-foreground" />
									<View class="flex-row items-baseline gap-0.5">
										<Text class="line-clamp-1 shrink text-lg font-bold text-foreground" style={{ fontVariant: ["tabular-nums"] }} adjustsFontSizeToFit minimumFontScale={0.6}>
											{entry().value}
										</Text>
										<If when={entry().unit}>{(unit) => <Text class="text-xs text-muted-foreground">{unit()}</Text>}</If>
									</View>
								</View>
							)}
						</Each>
						<If when={row().length === 1}>
							<View class="flex-1" />
						</If>
					</View>
				)}
			</Each>
		</View>
	);
}

function Header(props: SlotProps) {
	const r = reader(props);
	return (
		<View class="flex-row items-center gap-1.5">
			<If when={r.icon()}>{(name) => <Icon name={name()} size="lg" tone={r.tint("primary").icon} />}</If>
			<View class="min-w-0 flex-1">
				<Text role="header" class="line-clamp-1 text-base font-semibold text-foreground">
					{r.text("title") ?? ""}
				</Text>
				<If when={r.text("subtitle")}>
					{(subtitle) => (
						<Text class="line-clamp-1 text-xs text-muted-foreground">
							{subtitle()}
						</Text>
					)}
				</If>
			</View>
			<If when={r.date("updatedAt")}>{(date) => <Text class="text-xs text-muted-foreground">{clock(date())}</Text>}</If>
		</View>
	);
}

function BadgeSlot(props: SlotProps) {
	const r = reader(props);
	return <Badge label={r.text("text") ?? placeholder} tone={badgeTone(r.literal("tone"))} />;
}

function ActionRow(props: SlotProps) {
	const buttons = () => (asArray(props.slot.props.actions) ?? []).slice(0, 3);
	return (
		<View class="flex-row gap-2">
			<Each of={buttons()}>
				{(button, index) => (
					<View class="min-w-0 flex-1">
						<Button
							label={resolveText(props.scope.data(), field(button(), "title")) ?? ""}
							icon={symbolIcon(asString(field(button(), "symbol")))}
							variant="secondary"
							size="sm"
							block
							disabled={asString(field(button(), "url")) === undefined && !props.scope.canAct()}
							onPress={() => {
								const url = asString(field(button(), "url"));
								if (url !== undefined) void openUrl(url);
								else props.scope.act(actionId.button(props.slot.index, index()));
							}}
						/>
					</View>
				)}
			</Each>
		</View>
	);
}

function ImageCard(props: SlotProps) {
	const r = reader(props);
	return (
		<View class="items-center gap-1.5">
			<View class={`size-16 items-center justify-center rounded-full ${r.tint("primary").wash}`}>
				<Icon name={r.icon() ?? "sparkles"} size="xl" tone={r.tint("primary").icon} />
			</View>
			<If when={r.text("caption")}>
				{(caption) => (
					<Text class="line-clamp-3 text-center text-sm font-medium text-foreground">
						{caption()}
					</Text>
				)}
			</If>
		</View>
	);
}

// Layer 0: a `Custom` slot's primitive tree (Render/Primitives.swift). Unknown nodes draw nothing.

const fontClass: Record<string, string> = {
	largeTitle: "text-3xl font-bold",
	title: "text-2xl font-semibold",
	title2: "text-xl font-semibold",
	title3: "text-lg font-semibold",
	headline: "text-base font-semibold",
	body: "text-base",
	callout: "text-sm",
	subheadline: "text-sm",
	footnote: "text-xs",
	caption: "text-xs",
	caption2: "text-xs",
};
const weightClass: Record<string, string> = { regular: "font-normal", medium: "font-medium", semibold: "font-semibold", bold: "font-bold", heavy: "font-extrabold" };
const designClass: Record<string, string> = { monospaced: "font-mono", serif: "font-serif" };
const horizontal: Record<string, string> = { leading: "items-start", trailing: "items-end" };
const vertical: Record<string, string> = { top: "items-start", bottom: "items-end" };

function NodeView(props: { node: Json; scope: Scope }): JSX.Element {
	const node = () => asObject(props.node) ?? {};
	const children = () => asArray(node().children) ?? [];
	const color = () => {
		const name = asString(node().color);
		return name === undefined ? undefined : tone(name);
	};
	const number = (key: string) => asNumber(node()[key]);
	const data = () => props.scope.data();
	// Modifiers every node may carry: padding, background, cornerRadius, opacity, fill.
	const box = () => {
		const background = asString(node().background);
		return `${node().fill === true ? "flex-1 self-stretch" : ""} ${background === undefined ? "" : tone(background).wash}`;
	};
	const boxStyle = () => ({ padding: number("padding") ?? 0, borderRadius: number("cornerRadius") ?? 0, opacity: number("opacity") ?? 1, gap: number("spacing") });
	const kids = () => <Each of={children()}>{(child) => <NodeView node={child()} scope={props.scope} />}</Each>;
	/** A ZStack lays its first child out and the others over it, centered. */
	const layered = () => (
		<Each of={children()}>
			{(child, index) => (
				<View class={index() > 0 ? "absolute inset-0 items-center justify-center" : ""}>
					<NodeView node={child()} scope={props.scope} />
				</View>
			)}
		</Each>
	);
	const fraction = (value: number | undefined, low: number, high: number) => Math.min(Math.max(((value ?? low) - low) / Math.max(high - low, 0.0001), 0), 1);
	// A node's type decides its whole structure, so it is read once; a new tree is a new slot.
	switch (asString(node().t)) {
		case "VStack":
			return (
				<View class={`${horizontal[asString(node().align) ?? ""] ?? "items-center"} ${box()}`} style={boxStyle()}>
					{kids()}
				</View>
			);
		case "HStack":
			return (
				<View class={`flex-row ${vertical[asString(node().align) ?? ""] ?? "items-center"} ${box()}`} style={boxStyle()}>
					{kids()}
				</View>
			);
		case "ZStack":
			return (
				<View class={`relative items-center justify-center ${box()}`} style={boxStyle()}>
					{layered()}
				</View>
			);
		case "Text":
			return (
				<Text
					class={`${fontClass[asString(node().font) ?? "body"] ?? "text-base"} ${weightClass[asString(node().weight) ?? ""] ?? ""} ${designClass[asString(node().design) ?? ""] ?? ""} ${color()?.text ?? "text-foreground"} ${box()}`}
					style={{ ...boxStyle(), numberOfLines: number("lineLimit") ?? 0 }}
				>
					{(() => {
						const style = asString(node().dateStyle);
						const date = style === undefined ? undefined : resolveDate(data(), node().text);
						return date === undefined ? (resolveText(data(), node().text) ?? placeholder) : styled(date, style, data().now);
					})()}
				</Text>
			);
		case "Image":
			return (
				<View class={box()} style={boxStyle()}>
					<Icon
						name={symbolIcon(asString(node().symbol)) ?? "sparkles"}
						size={(number("size") ?? 17) >= 22 ? "xl" : (number("size") ?? 17) >= 18 ? "lg" : (number("size") ?? 17) >= 15 ? "md" : "sm"}
						tone={color()?.icon ?? "foreground"}
					/>
				</View>
			);
		case "Spacer":
			return <View class="flex-1" style={{ minWidth: number("minLength") ?? 0, minHeight: number("minLength") ?? 0 }} />;
		case "Divider":
			return <View class="h-px self-stretch bg-border" />;
		case "Progress":
		case "Gauge": {
			const value = () => resolveNumber(data(), node().value);
			const share = () =>
				asString(node().t) === "Progress" ? fraction(value(), 0, Math.max(number("total") ?? 1, 0.0001)) : fraction(value(), number("min") ?? 0, number("max") ?? 1);
			return (
				<View class={`gap-1 self-stretch ${box()}`} style={boxStyle()}>
					<If when={resolveText(data(), node().label)}>{(label) => <Text class="text-xs text-muted-foreground">{label()}</Text>}</If>
					<View class={`h-1.5 overflow-hidden rounded-full ${(color() ?? tone(undefined)).wash}`} role="progressbar" accessibilityValue={{ min: 0, max: 100, now: Math.round(share() * 100) }}>
						<View class={`h-full rounded-full ${(color() ?? tone(undefined)).solid}`} style={{ width: `${share() * 100}%` }} />
					</View>
				</View>
			);
		}
		case "Chart": {
			const values = () => resolveSeries(data(), node().series).values.map((v) => ({ v }));
			const kind = asString(node().kind);
			const t = () => color() ?? tone(undefined);
			return (
				<Plot data={values()} y="v" interactive={false} xScale={kind === "bar" || kind === "sector" ? { type: "band", paddingInner: 0.3 } : undefined} class={`h-16 self-stretch ${box()}`} style={boxStyle()}>
					{kind === "bar" || kind === "sector" ? (
						<Bar value="v" cornerRadii={3} class={t().fill} />
					) : (
						<>
							{kind === "area" ? <Area y1="v" class={t().track} /> : <></>}
							<Line y="v" dot={kind === "point"} class={`${t().stroke} stroke-2`} />
						</>
					)}
				</Plot>
			);
		}
		case "Link":
			return (
				<View
					role="link"
					onPress={() => {
						const url = asString(node().url);
						if (url !== undefined) void openUrl(url);
					}}
					class={`${transition.press} ${box()}`}
					style={boxStyle()}
				>
					{kids()}
				</View>
			);
		default:
			return <></>;
	}
}
