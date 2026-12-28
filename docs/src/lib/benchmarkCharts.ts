// Draws the charts of Benchmarks.astro and updates them when a control changes.
import {
	MAIN,
	SCENARIOS,
	VARIANT,
	formatCount,
	formatTime,
	getCounts,
	getLibraries,
	getTime,
	hasCounts,
	type Library,
	type Scenario,
} from "./benchmarks";

const SVG = "http://www.w3.org/2000/svg";
const HEIGHT = 320;
const MARGIN = { top: 12, right: 16, bottom: 44, left: 60 };

function html<K extends keyof HTMLElementTagNameMap>(tag: K, className = "", text = ""): HTMLElementTagNameMap[K] {
	const element = document.createElement(tag);
	if (className) element.className = className;
	if (text) element.textContent = text;
	return element;
}

function svg(tag: string, attributes: Record<string, string | number>, text = ""): SVGElement {
	const element = document.createElementNS(SVG, tag);
	for (const [name, value] of Object.entries(attributes)) element.setAttribute(name, String(value));
	if (text) element.textContent = text;
	return element;
}

/** The colored key next to a library's name. */
function swatch(library: Library): HTMLElement {
	const element = html("span", "swatch");
	element.dataset.library = library.id;
	return element;
}

/** Values of 1, 2 and 5 times a power of ten that are within a range. */
function logTicks(min: number, max: number): number[] {
	const ticks: number[] = [];
	for (let power = Math.floor(Math.log10(min)); power <= Math.ceil(Math.log10(max)); power++) {
		for (const step of [1, 2, 5]) {
			const value = step * 10 ** power;
			if (value >= min * 0.999 && value <= max * 1.001) ticks.push(value);
		}
	}
	return ticks;
}

interface Result {
	library: Library;
	time: number;
}

export function setupBenchmarks(root: HTMLElement): void {
	const find = <T extends Element = HTMLElement>(name: string): T => {
		const element = root.querySelector<T>(`[data-part="${name}"]`);
		if (!element) throw new Error(`The benchmarks have no "${name}" part`);
		return element;
	};
	const scenarioInputs = [...root.querySelectorAll<HTMLInputElement>('input[name="benchmark-scenario"]')];
	const libraryInputs = [...root.querySelectorAll<HTMLInputElement>('input[name="benchmark-library"]')];
	const slider = find<HTMLInputElement>("slider");
	const plot = find("plot");
	const tooltip = find("tooltip");

	/** Position in the counts that the pointer or keyboard is at in the scaling chart. */
	let hovered: number | undefined;
	/** Redraws the parts of the scaling chart that follow `hovered`. */
	let updateHover = (): void => {};

	const getScenario = () => SCENARIOS.find(({ id }) => scenarioInputs.some((input) => input.checked && input.value === id)) ?? SCENARIOS[0];
	const getSelectedLibraries = (scenario: string) =>
		getLibraries(scenario).filter(({ id }) => libraryInputs.some((input) => input.checked && input.value === id));
	/** The counts that the slider currently goes through. */
	let counts = getCounts(SCENARIOS[0].id);

	function drawBars(scenario: string, index: number, libraries: Library[]): void {
		const sorted = libraries
			.flatMap((library) => {
				const time = getTime(scenario, library.id, index);
				return time === undefined ? [] : [{ library, time }];
			})
			.sort((a, b) => a.time - b.time);
		const failed = libraries.filter(({ id }) => getTime(scenario, id, index) === undefined);
		// Speeds are relative to the slowest library
		const baseline = getCompetitors(sorted).at(-1);
		const longest = sorted.at(-1)?.time ?? 1;

		find("bars").replaceChildren(
			...sorted.map(({ library, time }) => {
				const row = html("li", "bar-row");
				const track = html("span", "bar-track");
				const bar = html("span", "bar");
				bar.dataset.library = library.id;
				bar.style.width = `${(time / longest) * 100}%`;
				track.append(bar);
				row.append(html("span", "bar-name", library.name), track, html("span", "bar-time", formatTime(time)));
				if (baseline) row.append(html("span", "bar-ratio", library === baseline.library ? "—" : `${formatRatio(baseline.time / time)}×`));
				return row;
			}),
			...failed.map((library) => {
				const row = html("li", "bar-row failed");
				row.append(html("span", "bar-name", library.name), html("span", "bar-track"), html("span", "bar-time", "Fails"));
				return row;
			}),
		);
		find("ratio-label").textContent = baseline ? `Speed vs. ${baseline.library.name}` : "";
		find("summary").textContent = [summarize(sorted, failed), summarizeFailed(failed)].filter(Boolean).join(" ");
	}

	/** How NamedSignal compares with the fastest and slowest of the other libraries. */
	function summarize(sorted: Result[], failed: Library[]): string {
		if (!sorted.length && !failed.length) return "Select a library to compare.";
		const main = sorted.find(({ library }) => library.id === MAIN);
		const competitors = getCompetitors(sorted);
		if (!main || !competitors.length) return "";

		const compare = ({ library, time }: Result): string => {
			const speedup = time / main.time;
			if (speedup >= 1.05) return `${formatRatio(speedup)}× faster than ${library.name}`;
			if (speedup > 1 / 1.05) return `about as fast as ${library.name}`;
			return `${formatRatio(1 / speedup)}× slower than ${library.name}`;
		};
		const fastest = competitors[0];
		const slowest = competitors[competitors.length - 1];
		if (fastest === slowest) return `NamedSignal is ${compare(fastest)}.`;

		// NamedSignal can be the fastest or slowest itself, then it's compared with the one next to it
		const fastestRank = fastest.time < main.time ? "fastest" : "next fastest";
		const slowestRank = slowest.time > main.time ? "slowest" : "next slowest";
		return `NamedSignal is ${compare(fastest)} (${fastestRank}) and ${compare(slowest)} (${slowestRank}).`;
	}

	/** The results of other libraries, in the same order. */
	function getCompetitors(results: Result[]): Result[] {
		return results.filter(({ library }) => library.id !== MAIN && library.id !== VARIANT);
	}

	function summarizeFailed(failed: Library[]): string {
		if (!failed.length) return "";
		const names = new Intl.ListFormat("en").format(failed.map(({ name }) => name));
		return `${names} ${failed.length === 1 ? "fails" : "fail"} to do this.`;
	}

	function drawScaling({ id: scenario, unit }: Scenario, selected: number, selectedLibraries: Library[]): void {
		const libraries = selectedLibraries.filter(({ id }) => getTime(scenario, id, 0) !== undefined);
		const width = Math.max(plot.clientWidth, 260);
		const times = (library: Library) => counts.map((count, index) => getTime(scenario, library.id, index)! / count);
		const all = libraries.flatMap(times);
		plot.querySelector("svg")?.remove();
		tooltip.hidden = true;
		updateHover = () => {};
		if (!all.length) return;

		const min = Math.min(...all) / 1.15;
		const max = Math.max(...all) * 1.15;
		const right = width - MARGIN.right;
		const bottom = HEIGHT - MARGIN.bottom;
		const x = (index: number) =>
			MARGIN.left + (Math.log10(counts[index] / counts[0]) / Math.log10(counts[counts.length - 1] / counts[0])) * (right - MARGIN.left);
		const y = (time: number) => bottom - (Math.log10(time / min) / Math.log10(max / min)) * (bottom - MARGIN.top);

		const chart = svg("svg", { width, height: HEIGHT, viewBox: `0 0 ${width} ${HEIGHT}`, "aria-hidden": "true" });
		for (const tick of logTicks(min, max)) {
			chart.append(
				svg("line", { class: "grid", x1: MARGIN.left, x2: right, y1: y(tick), y2: y(tick) }),
				svg("text", { class: "tick", x: MARGIN.left - 8, y: y(tick), "text-anchor": "end", "dominant-baseline": "middle" }, formatTick(tick)),
			);
		}
		counts.forEach((count, index) => {
			// Only powers of ten fit on small screens
			if (width < 440 && !Number.isInteger(Math.log10(count))) return;
			chart.append(svg("text", { class: "tick", x: x(index), y: bottom + 18, "text-anchor": "middle" }, String(count)));
		});
		chart.append(
			svg("line", { class: "axis", x1: MARGIN.left, x2: right, y1: bottom, y2: bottom }),
			svg("text", { class: "axis-label", x: (MARGIN.left + right) / 2, y: HEIGHT - 6, "text-anchor": "middle" }, unitName(unit)),
		);

		const crosshair = svg("line", { class: "crosshair", y1: MARGIN.top, y2: bottom });
		chart.append(crosshair);
		// NamedSignal goes last, so that it's on top
		const lines = libraries.toReversed().map((library) => {
			const values = times(library);
			const points = values.map((time, index) => `${x(index)},${y(time)}`).join(" ");
			const marker = svg("circle", { class: "marker", r: 5, "data-library": library.id });
			chart.append(svg("polyline", { class: "line", points, "data-library": library.id }));
			return { library, values, marker };
		});
		chart.append(...lines.map(({ marker }) => marker));

		updateHover = () => {
			const index = hovered ?? selected;
			crosshair.setAttribute("x1", String(x(index)));
			crosshair.setAttribute("x2", String(x(index)));
			for (const { values, marker } of lines) {
				marker.setAttribute("cx", String(x(index)));
				marker.setAttribute("cy", String(y(values[index])));
			}

			tooltip.hidden = hovered === undefined;
			if (tooltip.hidden) return;
			tooltip.replaceChildren(
				html("strong", "tooltip-title", formatCount(counts[index], unit)),
				...lines
					.toSorted((a, b) => a.values[index] - b.values[index])
					.map(({ library, values }) => {
						const row = html("span", "tooltip-row");
						row.append(swatch(library), html("strong", "", formatTime(values[index])), html("span", "", library.name));
						return row;
					}),
			);
			// Beside the crosshair, on the side with more room
			const isLeft = x(index) > width / 2;
			tooltip.style.left = isLeft ? "" : `${x(index) + 12}px`;
			tooltip.style.right = isLeft ? `${width - x(index) + 12}px` : "";
		};
		plot.prepend(chart);
		updateHover();
	}

	/** Changes what the slider goes through, staying as close as possible to the selected count. */
	function updateCounts(next: number[]): void {
		if (next === counts) return;
		const selected = counts[Number(slider.value)];
		counts = next;
		const last = counts.findLastIndex((count) => count <= selected);
		slider.max = String(counts.length - 1);
		slider.value = String(Math.max(last, 0));
		hovered = undefined;
	}

	function render(): void {
		const scenario = getScenario();
		const libraries = getSelectedLibraries(scenario.id);
		const scales = hasCounts(scenario.id);
		if (scales) updateCounts(getCounts(scenario.id));
		const index = Number(slider.value);
		const count = formatCount(counts[index], scenario.unit);

		// Some libraries are only part of one benchmark
		const available = getLibraries(scenario.id);
		for (const input of libraryInputs) input.closest("label")!.hidden = !available.some(({ id }) => id === input.value);

		find("listeners").hidden = !scales;
		find("scaling").hidden = !scales;
		find("unit").textContent = unitName(scenario.unit);
		find("count").textContent = count;
		slider.setAttribute("aria-valuetext", count);
		find("description").textContent = scenario.description.replace("{n}", count);
		find("purpose").textContent = scenario.purpose;
		const { unit } = scenario;
		find("scaling-title").textContent = `Time per ${unit}, by number of ${unit}s`;
		find("scaling-hint").textContent =
			`Lower is faster. A flat line means the time grows evenly with the number of ${unit}s. Both axes are logarithmic.`;

		drawBars(scenario.id, index, libraries);
		if (scales) drawScaling(scenario, index, libraries);
		for (const table of root.querySelectorAll<HTMLElement>("[data-table]")) table.hidden = table.dataset.table !== scenario.id;
	}

	function nearestIndex(event: PointerEvent): number {
		const left = event.clientX - plot.getBoundingClientRect().left;
		const share = (left - MARGIN.left) / (plot.clientWidth - MARGIN.right - MARGIN.left);
		const target = share * Math.log10(counts[counts.length - 1] / counts[0]);
		const distances = counts.map((count) => Math.abs(Math.log10(count / counts[0]) - target));
		return distances.indexOf(Math.min(...distances));
	}

	function setHovered(index: number | undefined): void {
		if (index === hovered) return;
		hovered = index;
		updateHover();
	}

	function select(index: number): void {
		slider.value = String(index);
		render();
	}

	root.addEventListener("input", render);
	plot.addEventListener("pointermove", (event) => setHovered(nearestIndex(event)));
	plot.addEventListener("pointerleave", () => setHovered(undefined));
	plot.addEventListener("click", (event) => select(nearestIndex(event as PointerEvent)));
	plot.addEventListener("focus", () => {
		// Clicking also focuses it, but then the pointer decides
		if (plot.matches(":focus-visible")) setHovered(Number(slider.value));
	});
	plot.addEventListener("blur", () => setHovered(undefined));
	plot.addEventListener("keydown", (event) => {
		const step = { ArrowLeft: -1, ArrowRight: 1 }[event.key];
		if (event.key === "Escape") setHovered(undefined);
		if (!step) return;
		event.preventDefault();
		hovered = Math.min(Math.max((hovered ?? Number(slider.value)) + step, 0), counts.length - 1);
		select(hovered);
	});

	// Point out a library's line while its checkbox is hovered or focused
	for (const input of libraryInputs) {
		const label = input.closest("label")!;
		const highlight = () => {
			for (const line of root.querySelectorAll<SVGElement>(".line, .marker")) {
				line.classList.toggle("dimmed", input.checked && line.dataset.library !== input.value);
			}
		};
		const reset = () => {
			for (const line of root.querySelectorAll(".dimmed")) line.classList.remove("dimmed");
		};
		label.addEventListener("pointerenter", highlight);
		label.addEventListener("pointerleave", reset);
		input.addEventListener("focus", () => input.matches(":focus-visible") && highlight());
		input.addEventListener("blur", reset);
	}

	let lastWidth = 0;
	new ResizeObserver(() => {
		if (plot.clientWidth === lastWidth) return;
		lastWidth = plot.clientWidth;
		render();
	}).observe(plot);

	render();
	root.dataset.ready = "";
}

function formatRatio(ratio: number): string {
	if (ratio < 0.95) return ratio.toFixed(2);
	return ratio < 9.95 ? ratio.toFixed(1) : String(Math.round(ratio));
}

function unitName(unit: Scenario["unit"]): string {
	return unit === "listener" ? "Listeners" : "Arguments";
}

/** Axis labels are round numbers, so they need no decimals. */
function formatTick(nanoseconds: number): string {
	return nanoseconds < 1000 ? `${nanoseconds} ns` : `${nanoseconds / 1000} µs`;
}
