// `DateParsing` (Validation/Validator.swift): ISO 8601 with an offset or `Z`, with or without fractional seconds, or a
// local `yyyy-MM-ddTHH:mm[:ss]` or bare `yyyy-MM-dd` (local midnight).

const zoned = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(\.\d+)?(Z|z|[+-]\d{2}:?\d{2})$/;
const local = /^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2})(?::(\d{2}))?)?$/;

function inRange(y: number, mo: number, d: number, h: number, mi: number, s: number): boolean {
	if (mo < 1 || mo > 12 || d < 1 || h > 23 || mi > 59 || s > 59) return false;
	return d <= new Date(Date.UTC(y, mo, 0)).getUTCDate();
}

export function parseDate(text: string): Date | undefined {
	const z = zoned.exec(text);
	if (z) {
		const [y, mo, d, h, mi, s] = z.slice(1, 7).map(Number) as [number, number, number, number, number, number];
		if (!inRange(y, mo, d, h, mi, s)) return undefined;
		const zone = z[8]!;
		let offset = 0;
		if (zone !== "Z" && zone !== "z") {
			const digits = zone.replace(":", "");
			const sign = digits.startsWith("-") ? -1 : 1;
			const hours = Number(digits.slice(1, 3));
			const minutes = Number(digits.slice(3, 5));
			if (hours > 23 || minutes > 59) return undefined;
			offset = sign * (hours * 60 + minutes);
		}
		const fraction = z[7] ? Number(`0${z[7]}`) * 1000 : 0;
		return new Date(Date.UTC(y, mo - 1, d, h, mi, s) + fraction - offset * 60_000);
	}
	const l = local.exec(text);
	if (!l) return undefined;
	const [y, mo, d] = l.slice(1, 4).map(Number) as [number, number, number];
	const h = l[4] === undefined ? 0 : Number(l[4]);
	const mi = l[5] === undefined ? 0 : Number(l[5]);
	const s = l[6] === undefined ? 0 : Number(l[6]);
	if (!inRange(y, mo, d, h, mi, s)) return undefined;
	return new Date(y, mo - 1, d, h, mi, s);
}

const pad = (n: number, width = 2) => String(Math.trunc(Math.abs(n))).padStart(width, "0");

/** ISO 8601 in the device's time zone, e.g. `2026-10-27T09:00:00+08:00`. */
export function formatDate(date: Date): string {
	const offset = -date.getTimezoneOffset();
	const zone = offset === 0 ? "Z" : `${offset < 0 ? "-" : "+"}${pad(offset / 60)}:${pad(offset % 60)}`;
	return (
		`${pad(date.getFullYear(), 4)}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}` +
		`T${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}${zone}`
	);
}

/** Local midnight starting `date`'s day. */
export const startOfDay = (date: Date): Date => new Date(date.getFullYear(), date.getMonth(), date.getDate());
