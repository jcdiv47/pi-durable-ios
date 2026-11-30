// Apple tools: JS stubs whose work happens in Swift (Packages/PiAppleTools) through `hostCall`.
// Reads are replay-safe. calendar_create_event and reminders_create are replay-safe too: Swift tags the item with the
// tool task's ID and finds it instead of creating a second one when a crash makes the call run again.
// reminders_complete sets a state, so running it twice is the same as once. alarms_set derives the alarm's ID from the
// task's ID, and alarms_cancel succeeds when the alarm is already gone.

import { arr, bool, int, lit, num, obj, opt, str, union } from "@earendil-works/pi-schema";
import { defineExtension, defineTool, section } from "@earendil-works/pi-durable";
import { hostCall } from "../host/hostcall.ts";

function json(value: unknown) {
	return { output: [{ type: "text" as const, text: JSON.stringify(value, null, 1) }] };
}

const isoDate = (description: string) => str({ description: `${description}, ISO 8601 with a UTC offset` });

const calendarQuery = defineTool({
	name: "calendar_query",
	description: "List calendar events that overlap a time range, optionally filtered by text in the title, location or notes.",
	parameters: obj({
		start: isoDate("Range start"),
		end: isoDate("Range end"),
		search: opt(str({ description: "Case-insensitive text to match" })),
		limit: opt(num({ description: "Maximum events to return (default 50)" })),
	}),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("calendar.query", args, context.abortSignal)),
});

const remindersQuery = defineTool({
	name: "reminders_query",
	description: "List reminders. By default only incomplete ones; optionally only those due before a date, or in one list.",
	parameters: obj({
		includeCompleted: opt(bool()),
		dueBefore: opt(isoDate("Only reminders due before this")),
		list: opt(str({ description: "Exact reminder list name; use listId when names are ambiguous" })),
		listId: opt(str({ description: "List ID from reminders_lists; use either list or listId" })),
		limit: opt(num({ description: "Maximum reminders to return (default 50)" })),
	}),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("reminders.query", args, context.abortSignal)),
});

const calendarCreateEvent = defineTool({
	name: "calendar_create_event",
	description: "Create a calendar event in the default calendar. The user may be asked to approve it first.",
	parameters: obj({
		title: str(),
		start: isoDate("Start"),
		end: isoDate("End"),
		allDay: opt(bool()),
		location: opt(str()),
		notes: opt(str()),
	}),
	replay: "safe",
	execute: async (args, api, context) =>
		json(await hostCall("calendar.createEvent", { ...args, idempotencyKey: `task-${api.taskId}` }, context.abortSignal)),
});

const remindersCreate = defineTool({
	name: "reminders_create",
	description: "Add a reminder, by default to the default list. The user may be asked to approve it first.",
	parameters: obj({
		title: str(),
		due: opt(
			str({ description: "When it is due: an ISO 8601 date-time with a UTC offset (alerts then), or a date YYYY-MM-DD (no alert)" }),
		),
		list: opt(str({ description: "Exact reminder list name; use listId when names are ambiguous" })),
		listId: opt(str({ description: "List ID from reminders_lists; use either list or listId" })),
		notes: opt(str()),
		priority: opt(union([lit("none"), lit("low"), lit("medium"), lit("high")])),
	}),
	replay: "safe",
	execute: async (args, api, context) =>
		json(await hostCall("reminders.create", { ...args, idempotencyKey: `task-${api.taskId}` }, context.abortSignal)),
});

const remindersLists = defineTool({
	name: "reminders_lists",
	description: "List Apple Reminders lists with IDs, account names and whether they are writable. Use IDs to distinguish lists with the same name.",
	parameters: obj({}),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("reminders.lists", args, context.abortSignal)),
});

const remindersUpdate = defineTool({
	name: "reminders_update",
	description: "Edit a reminder or move it to an existing list. First query the source list for current reminder IDs; use reminders_lists for destination list IDs. Omitted fields stay unchanged; notes: empty string clears notes. Setting due replaces time-based alarms (date-time adds one, date-only adds none); clearDue removes the deadline and time-based alarms. Location alarms are preserved. Cannot reorder reminders within a list. Requires approval by default. If interrupted, query again to check whether the change took effect before retrying.",
	parameters: obj({
		id: str({ description: "Current reminder ID from reminders_query" }),
		title: opt(str()),
		notes: opt(str()),
		priority: opt(union([lit("none"), lit("low"), lit("medium"), lit("high")])),
		due: opt(str({ description: "ISO 8601 date-time with UTC offset, or YYYY-MM-DD" })),
		clearDue: opt(bool()),
		list: opt(str({ description: "Destination list's exact name; use either list or listId" })),
		listId: opt(str({ description: "Destination list ID from reminders_lists" })),
	}),
	// A move may change the EventKit identifier. Do not blindly replay after an interrupted save.
	execute: async (args, _api, context) => json(await hostCall("reminders.update", args, context.abortSignal)),
});

const remindersComplete = defineTool({
	name: "reminders_complete",
	description: "Mark a reminder done, or not done with completed: false. Takes the id from reminders_query.",
	parameters: obj({
		id: str({ description: "The reminder's id" }),
		completed: opt(bool({ description: "Default true" })),
	}),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("reminders.complete", args, context.abortSignal)),
});

const healthMetrics = [
	"steps",
	"activeEnergy",
	"distanceWalkingRunning",
	"flightsClimbed",
	"heartRate",
	"restingHeartRate",
	"bodyMass",
	"sleep",
] as const;

const healthQuery = defineTool({
	name: "health_query",
	description:
		"Read Apple Health data for a time range. Cumulative metrics (steps, activeEnergy kcal, distanceWalkingRunning m, flightsClimbed) are summed; " +
		"heartRate and restingHeartRate (bpm) and bodyMass (kg) are averaged with min and max; sleep gives hours asleep. " +
		"`interval` splits the range into days or hours. The first Health read asks the user for permission for all of these metrics in one sheet.",
	parameters: obj({
		metric: union(healthMetrics.map((m) => lit(m))),
		start: isoDate("Range start"),
		end: isoDate("Range end"),
		interval: opt(union([lit("total"), lit("day"), lit("hour")])),
	}),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("health.query", args, context.abortSignal)),
});

const locationCurrent = defineTool({
	name: "location_current",
	description:
		"The iPhone's current location: coordinates, accuracy and, unless placeName is false, the address and city. " +
		"Only when the user's request needs it (weather, nearby places, travel time). The first call asks the user for permission.",
	parameters: obj({
		placeName: opt(bool({ description: "Look up the address too (default true)" })),
	}),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("location.current", args, context.abortSignal)),
});

// Where the weather is for: a place name, coordinates, or (with neither) the iPhone's location.
const weatherPlace = {
	place: opt(str({ description: "A city, address or landmark, e.g. \"Kyoto\" or \"Union Square, San Francisco\"" })),
	latitude: opt(num()),
	longitude: opt(num()),
};

const weatherCurrent = defineTool({
	name: "weather_current",
	description:
		"Current conditions from Apple Weather: temperature, feels-like, condition, wind, humidity, UV, today's high and low, " +
		"and any active weather alerts. Give a place name or coordinates; with neither, uses the iPhone's location " +
		"(the first call asks for permission). Numbers are in the units the result's `units` names. The user sees it as a weather card.",
	parameters: obj(weatherPlace),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("weather.current", args, context.abortSignal)),
});

const weatherForecast = defineTool({
	name: "weather_forecast",
	description:
		"Forecast from Apple Weather: hour by hour from now, and day by day from today, with condition, temperatures and " +
		"chance of precipitation (percent). Use it for questions like \"will it rain this afternoon\" or \"what's the weekend like\". " +
		"Give a place name or coordinates; with neither, uses the iPhone's location. Times are the place's local time. " +
		"The user sees it as a weather card.",
	parameters: obj({
		...weatherPlace,
		hours: opt(int({ description: "Hours of hourly forecast from now (default 12, at most 48, 0 for none)" })),
		days: opt(int({ description: "Days of daily forecast from today (default 5, at most 10, 0 for none)" })),
	}),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("weather.forecast", args, context.abortSignal)),
});

// Apple Music: search the catalog or the user's library, list playlist songs, and control the Music app. music_play and
// music_control are not replay-safe: after a crash, playing or skipping again could restart or skip what the user is
// listening to, so an interrupted call comes back as interrupted and the model checks music_now_playing.
const musicSearch = defineTool({
	name: "music_search",
	description:
		"Search Apple Music for songs, albums, artists and playlists, or with library: true the user's own library. " +
		"Returns each match's id (for music_play), title, artist and more. Playing from the catalog needs an Apple Music " +
		"subscription; the result says when the user has none. The first call asks for Apple Music access. The user sees the matches as a card.",
	parameters: obj({
		query: str({ description: "What to look for, e.g. \"OK Computer\", \"Bonobo\" or \"lofi study\"" }),
		types: opt(
			arr(union([lit("songs"), lit("albums"), lit("artists"), lit("playlists")]), { description: "Kinds to search (default all four)" }),
		),
		library: opt(bool({ description: "Search the user's library instead of the Apple Music catalog" })),
		limit: opt(int({ description: "Matches per kind (default 5, at most 25)" })),
	}),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("music.search", args, context.abortSignal)),
});

const musicPlaylistSongs = defineTool({
	name: "music_playlist_songs",
	description:
		"List songs in an Apple Music catalog or library playlist, in playlist order (including repeats), without starting playback. " +
		"Find the playlist ID with music_search. For the full list, keep passing nextOffset as offset until nextOffset is absent, " +
		"even if a page has no songs. Music videos and entries whose song MusicKit cannot resolve are omitted.",
	parameters: obj({
		id: str({ description: "A playlist ID from music_search" }),
		offset: opt(int({ description: "Start at this zero-based playlist entry offset (default 0); use the previous nextOffset" })),
		limit: opt(int({ description: "Playlist entries per page, including skipped entries (default 25, at most 50)" })),
	}),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("music.playlistSongs", args, context.abortSignal)),
});

const musicPlay = defineTool({
	name: "music_play",
	description:
		"Play a song, album, playlist or artist (their top songs) in the Music app, replacing what was queued. Takes an id from music_search. " +
		"Music keeps playing when Pi is closed, and shows in Control Center and on the Lock Screen.",
	parameters: obj({
		id: str({ description: "An id from music_search" }),
		shuffle: opt(bool({ description: "Shuffle the songs (default false)" })),
	}),
	execute: async (args, _api, context) => json(await hostCall("music.play", args, context.abortSignal)),
});

const musicControl = defineTool({
	name: "music_control",
	description:
		"Control the Music app: pause, resume what was paused, skip to the next or previous song, or restart the current one. " +
		"Returns what plays now. To play something new, use music_search and music_play.",
	parameters: obj({
		action: union([lit("pause"), lit("resume"), lit("next"), lit("previous"), lit("restart")]),
	}),
	execute: async (args, _api, context) => json(await hostCall("music.control", args, context.abortSignal)),
});

const musicNowPlaying = defineTool({
	name: "music_now_playing",
	description: "What the Music app is playing now: the song, artist and album, and whether it is playing or paused.",
	parameters: obj({}),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("music.status", args, context.abortSignal)),
});

const photosSearch = defineTool({
	name: "photos_search",
	description:
		"Search the user's photo library by what the photos show (\"whiteboard with a diagram\", \"receipt from a ramen place\", \"my bike\"), " +
		"with an on-device image model. Returns the best matches' IDs, dates and similarity scores; the user sees them as thumbnails. " +
		"You never see the photos, so describe what you searched for, not what they show. Scores above about 0.25 are usually good matches. " +
		"The first call asks the user for permission.",
	parameters: obj({
		query: str({ description: "What the photos show, as a short description in English" }),
		from: opt(isoDate("Only photos taken at or after this")),
		to: opt(isoDate("Only photos taken before this")),
		favoritesOnly: opt(bool()),
		screenshotsOnly: opt(bool()),
		limit: opt(num({ description: "Maximum matches (default 8, at most 24)" })),
	}),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("photos.search", args, context.abortSignal)),
});

const weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"] as const;

const alarmsSet = defineTool({
	name: "alarms_set",
	description:
		"Set an alarm that rings like the Clock app's, through silent mode and Focus. Give exactly one of: `at` (a one-off alarm at a date-time), " +
		"`afterSeconds` (a timer: rings that many seconds from now and counts down on the Lock Screen), or `time` (HH:mm, 24-hour: the next such time, or every listed weekday with `weekdays`). " +
		"For a reminder that should not ring loudly, use reminders_create instead. The user may be asked to approve it first. The first call asks for permission.",
	parameters: obj({
		label: str({ description: "Shown when it rings, e.g. \"Take the bread out\"" }),
		at: opt(isoDate("When it rings")),
		afterSeconds: opt(num({ description: "Seconds from now, at most 604800 (a week)" })),
		time: opt(str({ description: "Time of day, HH:mm in 24-hour local time" })),
		weekdays: opt(arr(union(weekdays.map((d) => lit(d))), { description: "Repeat every week on these days; needs time" })),
	}),
	replay: "safe",
	execute: async (args, api, context) =>
		json(await hostCall("alarms.set", { ...args, idempotencyKey: `task-${api.taskId}` }, context.abortSignal)),
});

const alarmsList = defineTool({
	name: "alarms_list",
	description: "List the alarms Pi has set that have not rung yet or that repeat, with IDs, labels and when each rings next. The Clock app's own alarms are not included.",
	parameters: obj({}),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("alarms.list", args, context.abortSignal)),
});

const alarmsCancel = defineTool({
	name: "alarms_cancel",
	description: "Cancel an alarm Pi set, by its id from alarms_list.",
	parameters: obj({ id: str({ description: "The alarm's id" }) }),
	replay: "safe",
	execute: async (args, _api, context) => json(await hostCall("alarms.cancel", args, context.abortSignal)),
});

const currentTime = defineTool({
	name: "current_time",
	description: "The current local date and time, with the time zone.",
	parameters: obj({}),
	replay: "safe",
	execute: async () => json(now()),
});

function now() {
	const date = new Date();
	const timeZone = Intl.DateTimeFormat().resolvedOptions().timeZone;
	const offset = -date.getTimezoneOffset();
	const sign = offset >= 0 ? "+" : "-";
	const pad = (n: number) => String(Math.floor(Math.abs(n))).padStart(2, "0");
	const local = new Date(date.getTime() + offset * 60_000).toISOString().slice(0, 19);
	return {
		local: `${local}${sign}${pad(offset / 60)}:${pad(offset % 60)}`,
		weekday: date.toLocaleDateString("en-US", { weekday: "long", timeZone }),
		timeZone,
	};
}

/** Changes once a day, so the prompt stays cache-friendly; the model calls current_time for the time. */
const contextSection = section("context", () => {
	const { local, weekday, timeZone } = now();
	return [
		"You are Pi, a personal assistant running on the user's iPhone.",
		`Today is ${weekday}, ${local.slice(0, 10)}. Time zone: ${timeZone}.`,
		"Use the Apple tools to read the user's calendar, reminders and health data, to check the weather and to find photos when it helps, to add events, reminders and alarms when asked, and to find and play music in the Music app. Call current_time when the exact time matters.",
		"Keep answers short; they are read on a phone.",
	].join("\n");
});

export const AppleTools = defineExtension({
	name: "apple",
	sections: [contextSection],
	tools: [currentTime, locationCurrent, weatherCurrent, weatherForecast, musicSearch, musicPlaylistSongs, musicPlay, musicControl, musicNowPlaying, photosSearch, calendarQuery, remindersQuery, calendarCreateEvent, remindersCreate, remindersLists, remindersUpdate, remindersComplete, alarmsSet, alarmsList, alarmsCancel, healthQuery],
});

/** Tool names with what they do, for the approval settings screen. */
export const appleToolInfo = AppleTools.tools!.map((tool) => ({ name: tool.name, description: tool.description }));
