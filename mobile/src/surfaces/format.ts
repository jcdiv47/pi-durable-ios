// Dates as the surface components print them (Render/Components.swift): Swift's `Text(date, style:)` and `shortTime`,
// written out by hand because the app's JavaScript engine has no `Intl`.

const weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const two = (n: number) => String(n).padStart(2, "0");

const sameDay = (a: Date, b: Date) => a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();

export const clock = (date: Date) => `${two(date.getHours())}:${two(date.getMinutes())}`;

/** Today: "14:30"; later: "Thu 14:30". */
export const shortTime = (date: Date, now: Date) => (sameDay(date, now) ? clock(date) : `${weekdays[date.getDay()]} ${clock(date)}`);

export const longDate = (date: Date) => `${months[date.getMonth()]} ${date.getDate()}, ${date.getFullYear()}`;

/** "in 2 hr 5 min", "3 days ago": the largest two units, as `Text(date, style: .relative)`. */
export function relative(date: Date, now: Date): string {
	const seconds = Math.round((date.getTime() - now.getTime()) / 1000);
	let left = Math.abs(seconds);
	const parts: string[] = [];
	for (const [unit, size] of [
		["day", 86_400],
		["hr", 3_600],
		["min", 60],
		["sec", 1],
	] as const) {
		const count = Math.floor(left / size);
		if (count > 0 && parts.length < 2) {
			parts.push(`${count} ${unit === "day" && count !== 1 ? "days" : unit}`);
			left -= count * size;
		} else if (parts.length > 0) break;
	}
	if (parts.length === 0) return "now";
	return seconds >= 0 ? `in ${parts.join(" ")}` : `${parts.join(" ")} ago`;
}

/** "1:05:09" counting down to (or up from) the date. */
export function timer(date: Date, now: Date): string {
	const left = Math.abs(Math.round((date.getTime() - now.getTime()) / 1000));
	const h = Math.floor(left / 3600);
	const m = Math.floor((left % 3600) / 60);
	const s = left % 60;
	return h > 0 ? `${h}:${two(m)}:${two(s)}` : `${m}:${two(s)}`;
}

/** A date in a Countdown's or a Text node's `style`. */
export function styled(date: Date, style: string | undefined, now: Date): string {
	switch (style) {
		case "timer":
			return timer(date, now);
		case "date":
			return longDate(date);
		case "time":
			return clock(date);
		default:
			return relative(date, now);
	}
}
