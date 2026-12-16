// Every card component on one page, with sample values: the surfaces' gallery (`nsh run src/surfaces/gallery.entry.tsx`)
// and what Surface.test.tsx drives. The specs mirror PiUI's samples (Sources/PiUI/Gallery/components.json).

import { mount, Scroll, signal, Text, View } from "nsh";
import { Window } from "nsh/desktop";
import { type SurfaceCardAction, SurfaceCard } from "./Surface";

const now = new Date();
const at = (hours: number) => new Date(now.getTime() + hours * 3_600_000).toISOString();

export const gallerySpecs: Record<string, unknown> = {
	trip: {
		schema: 1,
		title: "Trip check",
		surface: "card",
		slots: [
			{ c: "Header", title: "Lisbon trip", subtitle: "In 12 days", symbol: "airplane" },
			{ c: "Checklist", title: "Packing", items: "$doc.packing" },
			{ c: "Badge", text: "2 left", tone: "warning" },
			{ c: "ActionRow", actions: [{ title: "Plan day", prompt: "Plan my day", symbol: "calendar" }, { title: "Log walk", set: "walked", value: true, symbol: "checkmark" }] },
		],
	},
	metrics: {
		surface: "card",
		layout: "split",
		tint: "green",
		slots: [
			{ c: "Ring", value: 6012, goal: 10000, label: "Steps", symbol: "figure.walk" },
			{ c: "MetricTile", value: "$doc.steps", label: "Steps", unit: "today", trend: "up", delta: "+8%" },
			{ c: "Countdown", date: at(2), label: "Design review", style: "relative", symbol: "clock" },
		],
	},
	charts: {
		surface: "card",
		layout: "grid",
		slots: [
			{ c: "Sparkline", series: [8123, 10450, 6400, 12010, 7300, 9100, 6012], label: "Steps this week", highlight: "max", tint: "blue" },
			{ c: "BarStrip", series: { values: [8, 10, 6, 12, 7, 9, 6], labels: ["W", "T", "F", "S", "S", "M", "T"] }, label: "Hours", tint: "orange" },
			{
				c: "StatGrid",
				items: [
					{ label: "Energy", value: 342, unit: "kcal", symbol: "flame.fill" },
					{ label: "Resting", value: 58, unit: "bpm" },
					{ label: "Sleep", value: 7.2, unit: "h" },
				],
			},
			{ c: "ImageCard", symbol: "sparkles", caption: "Hike on Saturday", tint: "teal" },
		],
	},
	schedule: {
		surface: "card",
		slots: [
			{ c: "NextUp", title: "Today", source: [{ title: "Design review", subtitle: "Room 4", date: at(1) }, { title: "Lunch with Sam", date: at(3) }] },
			{ c: "Timeline", title: "Schedule", items: [{ title: "Standup", date: at(0.5) }, { title: "Gym", subtitle: "Downtown", date: at(6) }] },
			{ c: "Quote", text: "$doc.nudge", attribution: "Pi", emphasis: "accent", symbol: "sparkle" },
			{
				c: "Custom",
				tree: {
					t: "HStack",
					spacing: 8,
					children: [
						{ t: "Image", symbol: "drop.fill", size: 22, color: "cyan" },
						{
							t: "VStack",
							align: "leading",
							spacing: 2,
							children: [
								{ t: "Text", text: "Water", font: "caption", color: "secondary" },
								{ t: "Text", text: "5 of 8 glasses", font: "headline" },
								{ t: "Progress", value: 5, total: 8, color: "cyan" },
							],
						},
					],
				},
			},
		],
	},
	empty: { surface: "card", slots: [{ c: "Donut" }] },
};

function Gallery() {
	const values = signal<Record<string, unknown>>({
		steps: 6012,
		nudge: "Two short walks today and you're past 10k.",
		packing: [{ title: "Passport", done: true }, { title: "Adapter" }, { title: "Book the airport taxi" }],
	});
	const last = signal("No action yet");
	const onAction = (action: SurfaceCardAction) => {
		last.set(`${action.kind} ${action.id}`);
		if (action.kind === "toggle") {
			values.update((v) => {
				const list = Array.isArray(v[action.key]) ? [...(v[action.key] as Record<string, unknown>[])] : [];
				const item = list[action.index];
				if (item !== undefined) list[action.index] = { ...item, done: item.done !== true };
				return { ...v, [action.key]: list };
			});
		}
	};
	return (
		<Scroll class="flex-1 bg-background">
			<View class="gap-4 p-4 pt-[env(safe-area-inset-top)]">
				<Text testID="last-action" class="text-sm text-muted-foreground">
					{last()}
				</Text>
				<Each of={Object.keys(gallerySpecs)}>
					{(name) => <SurfaceCard testID={`surface-${name()}`} spec={gallerySpecs[name()]} values={values()} onAction={onAction} />}
				</Each>
			</View>
		</Scroll>
	);
}

mount(() => <Window id="main">{Gallery}</Window>);
