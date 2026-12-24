// The benchmark results and everything the page and the charts both need. The data is written by
// `lute run bench/libraries.luau import <files...>`, see there for how it's measured.
import data from "../data/benchmarks.json";

export interface Library {
	id: string;
	name: string;
	version: string;
	url: string;
	/** The one scenario it was measured in, if it's not in all of them. */
	only?: string;
}

export interface Scenario {
	id: string;
	label: string;
	/** What one operation is. `{n}` is replaced with e.g. "10 listeners". */
	description: string;
	/** What the benchmark is for and why it matters. */
	purpose: string;
	/** What the counts of the scenario are. */
	unit: "listener" | "argument";
}

/** The library everything is compared with. */
export const MAIN = "NamedSignal";
/** The same library with other settings, which doesn't count as a competitor. */
export const VARIANT = "NamedSignalFull";
/** What most people switch from, so speedups are relative to these. */
export const BASELINES = ["BindableEvent", "GoodSignal"];
/** The number of listeners or arguments that is selected at first. */
export const DEFAULT_COUNT = 10;

const scenarios: (Omit<Scenario, "unit"> & Partial<Scenario>)[] = [
	{
		id: "fire",
		label: "Fire",
		description: "Time to fire a signal with {n}.",
		purpose: "What signals usually spend the most time on. The listeners do nothing, so this is only the cost of calling them.",
	},
	{
		id: "fireYielding",
		label: "Fire (yielding)",
		description: "Time to fire a signal with {n}, including yielding and resuming each.",
		purpose: "Listeners that yield, such as with task.wait, each need their own thread. This shows how well a library reuses those.",
	},
	{
		id: "firePayload",
		label: "Fire (payload size)",
		description: "Time that {n} add to firing a signal with 10 listeners.",
		purpose: "Shows what passing data costs, as some libraries copy it for every listener. The cost of calling them is left out.",
		unit: "argument",
	},
	{
		id: "fireClosed",
		label: "Fire (threads closed)",
		description: "Time to fire a signal with {n} that yield and resume, closing every thread after a single use.",
		purpose: "The worst case for reusing threads, as none are left. This shows if a library can handle that, and what new threads cost.",
	},
	{
		id: "connect",
		label: "Connect",
		description: "Time to connect {n} to a new signal.",
		purpose: "Matters for code that connects often, such as for every player or object that gets added.",
	},
	{
		id: "disconnect",
		label: "Disconnect",
		description: "Time to disconnect {n}, oldest first.",
		purpose: "Matters when cleaning up. Some libraries have to search for the connection, which takes the longest in this order.",
	},
	{
		id: "create",
		label: "Create",
		description: "Time to create a signal.",
		purpose: "Matters when many objects have signals of their own.",
	},
	{
		id: "once",
		label: "Once",
		description: "Time to connect a listener with Once, then fire the signal.",
		purpose: "For events that only need to be handled one time. Covers connecting, firing and disconnecting together.",
	},
	{
		id: "wait",
		label: "Wait",
		description: "Time to fire a signal and resume a thread that calls Wait in a loop.",
		purpose: "For code that pauses until something happens. Covers resuming it and starting to wait again.",
	},
];
export const SCENARIOS: Scenario[] = scenarios.map((scenario) => ({ unit: "listener", ...scenario }));

// A fixed order, which also decides the colors (see Benchmarks.astro)
const ORDER = [MAIN, VARIANT, "GoodSignal", "RbxUtilSignal", "FastSignal", "SignalPlus", "LemonSignal", "LemonSignalV1", "LuauSignal", "SomeSignal", "BindableEvent"];

export const LIBRARIES: Library[] = (data.libraries as Library[]).toSorted((a, b) => ORDER.indexOf(a.id) - ORDER.indexOf(b.id));
export const { date, runs, studio } = data;

const results: Record<string, Record<string, number[] | undefined>> = data.results;

/** The numbers of listeners or arguments that a scenario was measured with. */
export function getCounts(scenario: string): number[] {
	return (data.counts as Record<string, number[]>)[scenario];
}

/** Whether a scenario was measured with several counts, rather than just once. */
export function hasCounts(scenario: string): boolean {
	return getCounts(scenario).length > 1;
}

/** The libraries that a scenario was measured for, including those that failed it. */
export function getLibraries(scenario: string): Library[] {
	return LIBRARIES.filter(({ only }) => !only || only === scenario);
}

/**
 * Nanoseconds that one operation takes, or undefined if the library fails to do it. `index` is a position in its counts, and
 * ignored for scenarios without counts.
 */
export function getTime(scenario: string, library: string, index: number): number | undefined {
	const times = results[scenario][library];
	if (!times) return undefined;
	return times.length > 1 ? times[index] : times[0];
}

export function formatTime(nanoseconds: number): string {
	const [value, unit] =
		nanoseconds < 999.5 ? [nanoseconds, "ns"] : nanoseconds < 999_500 ? [nanoseconds / 1e3, "µs"] : [nanoseconds / 1e6, "ms"];
	return `${value < 9.995 ? value.toFixed(2) : value < 99.95 ? value.toFixed(1) : Math.round(value)} ${unit}`;
}

export function formatCount(count: number, unit: Scenario["unit"]): string {
	return `${count.toLocaleString("en-US")} ${unit}${count === 1 ? "" : "s"}`;
}

/** At least how many times as fast NamedSignal fires as another library, rounded down. */
export function fireSpeedup(library: string, count: number): number {
	const index = getCounts("fire").indexOf(count);
	return Math.floor(getTime("fire", library, index)! / getTime("fire", MAIN, index)!);
}
