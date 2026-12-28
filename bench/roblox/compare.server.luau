--[[
	Compares signal libraries inside Roblox. Part of the place that `lute run bench/libraries.luau` builds, see there for
	how to run it.

	How it measures:
	* Each library is loaded several times, as where a copy ends up in memory can change its speed. Every copy keeps its
	  best time over many short rounds, since noise only ever adds time, and the median of the copies is reported.
	* Libraries take turns within each round, so that a slow moment doesn't hit only one of them.
	* Signals are fired with two numbers. Listeners do nothing, or yield right away and are resumed by the benchmark.
	* `firePayload` fires 10 listeners with more and more numbers instead. Only what the numbers add is reported: every
	  round also times firing without any, and the difference of the best times is used.
	* `fireClosed` also closes the thread of every listener once it finished, so a cached thread is never usable again.
	  Libraries that try to use one anyway fail it. They are listed in `failures` instead of getting a time.
	* `firePayload` is also failed by libraries that don't pass on every argument.
	* Libraries with another API are adapted without wrapping their functions, as that would add to their times.

	Prints the results as one line of JSON between two markers.
]]

--!optimize 2

const HttpService = game:GetService("HttpService")
const ServerStorage = game:GetService("ServerStorage")

-- Some libraries return a function that disconnects instead of an object
type Connection = { Disconnect: (self: any) -> () } | () -> ()
-- What listeners connect to and what gets fired, which differ only for BindableEvent
type Pair = { event: any, signal: any }
-- `only` is the id of the one scenario to measure the library in, if it isn't for all of them
type Library = { id: string, only: string?, new: () -> Pair }
-- Runs an operation `iterations` times. `prepare` does the part that shouldn't be timed.
-- `baseline` is the part of `run` that isn't of interest, which is timed separately and subtracted.
type Benchmark = {
	prepare: ((iterations: number) -> ())?,
	run: (iterations: number) -> (),
	baseline: ((iterations: number) -> ())?,
}
type Scenario = {
	id: string,
	-- What to repeat it with, passed to `create`. The number of listeners, unless the scenario says otherwise.
	counts: { number },
	create: (library: Library, count: number) -> Benchmark,
	-- Errors if the library can't do this. Such scenarios get their own copies of the libraries, as they can break them.
	verify: ((library: Library) -> ())?,
	-- Whether its benchmarks have a `baseline`
	isDifference: boolean?,
}

const COPIES = 5
const ROUNDS = 15
-- For scenarios with a baseline. Differences are small, so noise matters more.
const DIFFERENCE_ROUNDS = 60
-- Seconds each round should take at least
const ROUND_TIME = 0.0004
const COUNTS = { 1, 2, 5, 10, 20, 50, 100, 200, 500, 1000 }
-- Fewer add too little time to tell apart from noise
const ARGUMENT_COUNTS = { 5, 10, 20, 50, 100 }
const MODULES = ServerStorage:WaitForChild("Libraries")

const function noop(): () end

const function connectAll(event: any, count: number, listener: (...any) -> ()): { Connection }
	const connections = table.create(count)
	for i = 1, count do
		connections[i] = event:Connect(listener)
	end
	return connections
end

--- Returns a function that fires `count` listeners that yield, then resumes them, and the threads they last ran on
const function createYieldingFire(library: Library, count: number): (() -> (), { thread })
	const pair = library.new()
	const signal = pair.signal
	const threads: { thread } = table.create(count)
	local yielded = 0
	connectAll(pair.event, count, function()
		yielded += 1
		threads[yielded] = coroutine.running()
		coroutine.yield()
	end)
	const function fire(): ()
		yielded = 0
		signal:Fire(1, 2)
		for i = 1, count do
			coroutine.resume(threads[i])
		end
	end
	return fire, threads
end

const SCENARIOS: { Scenario } = {
	{
		id = "fire",
		counts = COUNTS,
		create = function(library, count)
			const pair = library.new()
			connectAll(pair.event, count, noop)
			const signal = pair.signal
			return {
				run = function(iterations)
					for _ = 1, iterations do
						signal:Fire(1, 2)
					end
				end,
			}
		end,
	},
	{
		id = "fireYielding",
		counts = COUNTS,
		create = function(library, count)
			const fire = createYieldingFire(library, count)
			return {
				run = function(iterations)
					for _ = 1, iterations do
						fire()
					end
				end,
			}
		end,
	},
	{
		-- The worst case for a thread cache: every thread is closed after a single use, so each listener needs a new one
		id = "fireClosed",
		counts = COUNTS,
		create = function(library, count)
			const fire, threads = createYieldingFire(library, count)
			return {
				run = function(iterations)
					for _ = 1, iterations do
						fire()
						for i = 1, count do
							coroutine.close(threads[i])
						end
					end
				end,
			}
		end,
		verify = function(library)
			const count = 10
			const fire, threads = createYieldingFire(library, count)
			for _ = 1, 5 do
				table.clear(threads)
				fire()
				assert(#threads == count, `only {#threads} of {count} listeners were called`)
				for _, thread in threads do
					coroutine.close(thread)
				end
			end
		end,
	},
	{
		id = "connect",
		counts = COUNTS,
		create = function(library, count)
			const pairs: { Pair } = {}
			return {
				prepare = function(iterations)
					table.clear(pairs)
					for i = 1, iterations do
						pairs[i] = library.new()
					end
				end,
				run = function(iterations)
					for i = 1, iterations do
						const event = pairs[i].event
						for _ = 1, count do
							event:Connect(noop)
						end
					end
				end,
			}
		end,
	},
	{
		-- Oldest first, one at a time
		id = "disconnect",
		counts = COUNTS,
		create = function(library, count)
			const lists: { { Connection } } = {}
			const kept: { Pair } = {}
			const isFunction = type(library.new().event:Connect(noop)) == "function"
			return {
				prepare = function(iterations)
					for i = 1, iterations do
						kept[i] = library.new()
						lists[i] = connectAll(kept[i].event, count, noop)
					end
				end,
				run = if isFunction
					then function(iterations)
						for i = 1, iterations do
							for _, disconnect in lists[i] do
								(disconnect :: any)()
							end
						end
					end
					else function(iterations)
						for i = 1, iterations do
							for _, connection in lists[i] do
								(connection :: any):Disconnect()
							end
						end
					end,
			}
		end,
	},
	{
		id = "create",
		counts = { 1 },
		create = function(library)
			return {
				run = function(iterations)
					for _ = 1, iterations do
						library.new()
					end
				end,
			}
		end,
	},
	{
		id = "once",
		counts = { 1 },
		create = function(library)
			const pair = library.new()
			const event, signal = pair.event, pair.signal
			return {
				run = function(iterations)
					for _ = 1, iterations do
						event:Once(noop)
						signal:Fire(1, 2)
					end
				end,
			}
		end,
	},
	{
		id = "wait",
		counts = { 1 },
		create = function(library)
			const pair = library.new()
			const event, signal = pair.event, pair.signal
			task.spawn(function()
				while true do
					event:Wait()
				end
			end)
			return {
				run = function(iterations)
					for _ = 1, iterations do
						signal:Fire(1, 2)
					end
				end,
			}
		end,
	},
	{
		-- The count is the number of arguments. Runs last, as the garbage that LemonSignal v1 makes would slow down `connect`.
		id = "firePayload",
		counts = ARGUMENT_COUNTS,
		create = function(library, count)
			const pair = library.new()
			connectAll(pair.event, 10, noop)
			local withPayload = pair.signal
			if library.id == "LemonSignalV1" then
				-- Passes the 1 to the listener before the payload, which is the only thing that v2 is faster at. The baseline
				-- goes without it, as handling the payload has a fixed cost with it.
				const bound = library.new()
				for _ = 1, 10 do
					bound.event:Connect(noop, 1)
				end
				withPayload = bound.signal
			end

			const function fire(signal: any, iterations: number, ...: number): ()
				for _ = 1, iterations do
					signal:Fire(...)
				end
			end
			const payload = table.create(count, 1)
			return {
				run = function(iterations)
					fire(withPayload, iterations, table.unpack(payload))
				end,
				baseline = function(iterations)
					fire(pair.signal, iterations)
				end,
			}
		end,
		verify = function(library)
			const pair = library.new()
			for _, count in ARGUMENT_COUNTS do
				local received = 0
				const connection: any = pair.event:Connect(function(...)
					received = select("#", ...)
				end)
				pair.signal:Fire(table.unpack(table.create(count, 1)))
				if type(connection) == "function" then
					connection()
				else
					connection:Disconnect()
				end
				-- Some always pass a fixed number of arguments, so having more than needed is fine
				assert(received >= count, `only {received} of {count} arguments were passed`)
			end
		end,
		isDifference = true,
	},
}

--- Adds the usual method names to the class of LuauSignal, which only has lowercase ones
const function addAliases(signal: any): ()
	if type(signal) ~= "table" or signal.Fire or not signal.fire then return end
	const class = getmetatable(signal)
	class.Connect = class.connect
	class.Once = class.once
	class.Wait = class.wait
	class.Fire = class.fire
end

--- Loads a fresh copy of a library's module
const function load(module: ModuleScript): Library
	const copy = module:Clone()
	copy.Parent = ServerStorage
	const exported = (require :: any)(copy)
	const new = if type(exported) == "function" then exported else exported.new
	addAliases(new())
	return {
		id = module.Name,
		only = module:GetAttribute("Only") :: string?,
		new = function()
			const signal = new()
			return { event = signal, signal = signal }
		end,
	}
end

const function loadBindableEvent(): Library
	return {
		id = "BindableEvent",
		new = function()
			const bindable = Instance.new("BindableEvent")
			return { event = bindable.Event, signal = bindable }
		end,
	}
end

const function loadAll(): { Library }
	const libraries = { loadBindableEvent() }
	for _, module in MODULES:GetChildren() do
		table.insert(libraries, load(module :: ModuleScript))
	end
	return libraries
end

const function loadCopies(): { { Library } }
	const copies: { { Library } } = {}
	for copy = 1, COPIES do
		copies[copy] = loadAll()
	end
	return copies
end

--- Returns `copies` without the libraries that aren't for a scenario, or failed it
const function filterCopies(copies: { { Library } }, scenario: Scenario, failed: { string }): { { Library } }
	const filtered: { { Library } } = {}
	for i, libraries in copies do
		const kept: { Library } = {}
		for _, library in libraries do
			if library.only and library.only ~= scenario.id then continue end
			if not table.find(failed, library.id) then table.insert(kept, library) end
		end
		filtered[i] = kept
	end
	return filtered
end

--- Returns the ids of the libraries that don't pass `verify`
const function findFailures(scenario: Scenario, verify: (library: Library) -> ()): { string }
	const failed: { string } = {}
	for _, library in filterCopies({ loadAll() }, scenario, {})[1] do
		const success, message = pcall(verify, library)
		if success then continue end
		table.insert(failed, library.id)
		print(`benchmark: {library.id} failed: {message}`)
	end
	table.sort(failed)
	return failed
end

const function time(benchmark: Benchmark, iterations: number): number
	const prepare = benchmark.prepare
	if prepare then prepare(iterations) end
	const start = os.clock()
	benchmark.run(iterations)
	return os.clock() - start
end

const function timeBaseline(benchmark: Benchmark, iterations: number): number
	const baseline = benchmark.baseline
	if not baseline then return 0 end
	const start = os.clock()
	baseline(iterations)
	return os.clock() - start
end

const function median(values: { number }): number
	table.sort(values)
	return values[#values // 2 + 1]
end

const function checkImmediate(): ()
	const bindable = Instance.new("BindableEvent")
	local fired = false
	bindable.Event:Connect(function()
		fired = true
	end)
	bindable:Fire()
	bindable:Destroy()
	assert(fired, "Workspace.SignalBehavior must be Immediate, or BindableEvent's listeners run outside of the timings")
end

--- Returns the median over copies of the best nanoseconds per operation, by library
const function measure(scenario: Scenario, count: number, copies: { { Library } }): { [string]: number }
	const samples: { [string]: { number } } = {}
	for _, libraries in copies do
		const benchmarks: { Benchmark } = {}
		const iterations: { number } = {}
		const best: { number } = {}
		const bestBaseline: { number } = {}
		for i, library in libraries do
			benchmarks[i] = scenario.create(library, count)
			best[i] = math.huge
			bestBaseline[i] = math.huge

			local n = 1
			while time(benchmarks[i], n) < ROUND_TIME do
				n *= 2
			end
			iterations[i] = n
		end

		for _ = 1, if scenario.isDifference then DIFFERENCE_ROUNDS else ROUNDS do
			for i, benchmark in benchmarks do
				const n = iterations[i]
				best[i] = math.min(best[i], time(benchmark, n) / n)
				bestBaseline[i] = math.min(bestBaseline[i], timeBaseline(benchmark, n) / n)
			end
			task.wait()
		end

		for i, library in libraries do
			const list = samples[library.id] or {}
			samples[library.id] = list
			table.insert(list, (best[i] - bestBaseline[i]) * 1e9)
		end
	end

	const result: { [string]: number } = {}
	for id, list in samples do
		result[id] = median(list)
	end
	return result
end

checkImmediate()
task.wait(3) -- Let the place finish loading

const sharedCopies = loadCopies()
const results: { [string]: { [string]: { number } } } = {}
const failures: { [string]: { string } } = {}
const counts: { [string]: { number } } = {}
const differences: { string } = {}
for _, scenario in SCENARIOS do
	local copies = sharedCopies
	local failed: { string } = {}
	const verify = scenario.verify
	if verify then
		failed = findFailures(scenario, verify)
		failures[scenario.id] = failed
		copies = loadCopies()
	end
	copies = filterCopies(copies, scenario, failed)
	counts[scenario.id] = scenario.counts
	if scenario.isDifference then table.insert(differences, scenario.id) end

	const byLibrary: { [string]: { number } } = {}
	results[scenario.id] = byLibrary
	for _, count in scenario.counts do
		for id, nanoseconds in measure(scenario, count, copies) do
			const list = byLibrary[id] or {}
			byLibrary[id] = list
			table.insert(list, math.round(nanoseconds * 10) / 10)
		end
	end
	print(`benchmark: finished {scenario.id}`)
end

const output = Instance.new("StringValue")
output.Name = "BenchmarkResults"
output.Value = HttpService:JSONEncode({
	counts = counts,
	studio = version(),
	date = DateTime.now():FormatUniversalTime("YYYY-MM-DD", "en-us"),
	results = results,
	failures = failures,
	differences = differences,
})
output.Parent = ServerStorage
print("BENCHMARK RESULTS BEGIN")
print(output.Value)
print("BENCHMARK RESULTS END")
