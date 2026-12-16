// How times, sizes and money read in the app.

const relative = new Intl.RelativeTimeFormat(undefined, { numeric: "auto" });
const day = new Intl.DateTimeFormat(undefined, { month: "short", day: "numeric" });
const time = new Intl.DateTimeFormat(undefined, { hour: "numeric", minute: "2-digit" });

/** "now", "5 min ago" today, "yesterday", then the date. */
export function ago(at: number, now: number = Date.now()): string {
  const seconds = Math.round((at - now) / 1000);
  if (Math.abs(seconds) < 60) return "now";
  if (Math.abs(seconds) < 3600) return relative.format(Math.round(seconds / 60), "minute");
  const today = new Date(now).toDateString() === new Date(at).toDateString();
  if (today) return time.format(at);
  if (Math.abs(seconds) < 2 * 86400) return relative.format(Math.round(seconds / 86400), "day");
  return day.format(at);
}

/** A date and time, for schedules: "Dec 15, 9:00 AM". */
export function when(at: number): string {
  return `${day.format(at)}, ${time.format(at)}`;
}

const usd = new Intl.NumberFormat(undefined, { style: "currency", currency: "USD", maximumFractionDigits: 4 });
const count = new Intl.NumberFormat(undefined, { notation: "compact", maximumFractionDigits: 1 });

export function money(amount: number): string {
  return usd.format(amount);
}

export function tokens(n: number): string {
  return count.format(n);
}
