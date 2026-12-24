--[[
	Random program tests. Run from the repository root:
		lute test tests/random.test.luau

	Deferred methods: each program connects, disconnects, reconnects, waits, fires and so on, both between fires and
	inside listeners (some of which yield and are resumed later), once on NamedSignal and once on
	tests/lib/referenceSignal.luau. Both must call the same listeners in the same order.

	Immediate methods have no reference to compare with, so their programs check rules instead: a listener never runs
	while disconnected or twice in one fire, one connected with `ConnectNow` by a listener runs in that same fire unless
	it is disconnected first, reconnecting a listener never makes a fire skip the others, `GetConnections` lists exactly the connected ones, and destroying a signal
	leaves it empty.

	Programs depend only on their seed. A failure names it, so set FIRST_SEED to it and PROGRAMS to 1 to debug it.
]]

const process = require("@std/process")
const test = require("@std/test")

const Signal = require("../src")
const referenceSignal = require("./lib/referenceSignal")

const FIRST_SEED = 1
const PROGRAMS = 4000
-- Steps per program, each followed by a fire half of the time
const STEPS = 25
-- How many changes listeners may make in total, so that re-entrant programs end
const LISTENER_CHANGES = 60
-- More listener calls than any correct program makes
const MAX_CALLS = 20000

type Random = (n: number) -> number

--- Returns a function giving random integers from 1 to `n`
const function newRandom(seed: number): Random
	return function(n: number): number
		seed = (seed * 1664525 + 1013904223) % 4294967296
		return (seed // 65536) % n + 1
	end
end

--- Ends the run, as a fire that never ends can't be stopped by an error in a listener
const function abortRunaway(seed: number): never
	print(`random.test: seed {seed} called over {MAX_CALLS} listeners, a fire probably never ends`)
	return process.exit(1)
end

--- Runs the program for `seed` with deferred methods, returning everything observable about it
const function runDeferred(newSignal: () -> any, seed: number, yields: boolean): string
	const random = newRandom(seed)
	const signal = newSignal()
	const log: { string } = {}
	const connections: { any } = {}
	const threads: { thread } = {}
	local changes, calls, lastId = LISTENER_CHANGES, 0, 0
	local change: () -> ()

	const function newListener(): (...any) -> ()
		lastId += 1
		const id = lastId
		return function(...: any)
			calls += 1
			if calls > MAX_CALLS then abortRunaway(seed) end
			table.insert(log, `{id}({select("#", ...)} {(...)})`)
			if changes > 0 and random(3) == 1 then
				changes -= 1
				change()
			end
			if yields and random(4) == 1 then
				table.insert(threads, coroutine.running())
				coroutine.yield()
				table.insert(log, `{id}+`)
				if changes > 0 and random(3) == 1 then
					changes -= 1
					change()
				end
			end
		end
	end

	const function fire(): ()
		const value = random(100)
		if random(4) == 1 then
			signal:Fire(value, nil)
		else
			signal:Fire(value)
		end
	end

	const operations: { () -> () } = {
		function()
			table.insert(connections, (signal:Connect(newListener())))
		end,
		function()
			table.insert(connections, (signal:Once(newListener())))
		end,
		function()
			if #connections > 0 then connections[random(#connections)]:Disconnect() end
		end,
		function()
			if #connections > 0 then connections[random(#connections)]:Reconnect() end
		end,
		function()
			if random(4) == 1 then signal:DisconnectAll() end
		end,
		function()
			if random(6) == 1 then signal:CancelAllMutations() end
		end,
		fire,
		function()
			lastId += 1
			const id = lastId
			coroutine.wrap(function()
				table.insert(log, `wait{id}({(signal:Wait())})`)
			end)()
		end,
		function()
			-- Connections made by Wait aren't in `connections`, and show as nil
			for _, connection in signal:GetConnections() do
				table.insert(log, `#{table.find(connections, connection)}`)
			end
		end,
	}

	function change(): ()
		operations[random(#operations)]()
	end

	for _ = 1, STEPS do
		change()
		if random(2) == 1 then fire() end
		if #threads > 0 and random(2) == 1 then
			coroutine.resume(table.remove(threads, random(#threads)) :: thread)
		end
	end

	for _, connection in connections do
		table.insert(log, tostring(connection.Connected))
	end
	return table.concat(log, " ")
end

--- Runs the program for `seed` with immediate methods, returning the first broken rule
const function runImmediate(seed: number): string?
	const random = newRandom(seed)
	const signal = Signal.new() :: any
	const connections: { any } = {}
	local changes, calls, fires = LISTENER_CHANGES, 0, 0
	local destroyed = false
	local problem: string? = nil
	-- Checks that listeners connected during a fire ran in it, for after the fire
	const pending: { () -> () } = {}
	-- Connections that were disconnected or reconnected explicitly since the last fire ended
	const touched: { [any]: boolean } = {}
	-- Connections that were ever reconnected, which may run several times in one fire
	const reconnected: { [any]: boolean } = {}
	const seenBy: { [any]: { [number]: boolean } } = {}
	local change: (fireId: number?) -> ()

	const function connect(method: string, currentFire: number?): ()
		const seen: { [number]: boolean } = {}
		local connection: any
		connection = signal[method](signal, function(fireId: any)
			calls += 1
			if calls > MAX_CALLS then abortRunaway(seed) end
			const isOnce = method == "Once" or method == "OnceNow"
			if connection.Connected == isOnce then problem = problem or "a listener ran with the wrong Connected" end
			if seen[fireId] and not reconnected[connection] then
				problem = problem or "a listener ran twice in one fire"
			end
			seen[fireId] = true
			if changes > 0 and random(2) == 1 then
				changes -= 1
				change(fireId)
			end
		end)
		table.insert(connections, connection)
		seenBy[connection] = seen

		if currentFire and (method == "ConnectNow" or method == "OnceNow") then
			table.insert(pending, function()
				if connection.Connected and not touched[connection] and not seen[currentFire] then
					problem = problem or `{method} missed the fire it was called in`
				end
			end)
		end
	end

	const function fire(method: string): ()
		fires += 1
		signal[method](signal, fires)
	end

	const function pick(): any
		const connection = connections[random(#connections)]
		touched[connection] = true
		return connection
	end

	const operations: { (fireId: number?) -> () } = {
		function()
			connect("Connect")
		end,
		function()
			connect("Once")
		end,
		function(fireId)
			connect("ConnectNow", fireId)
		end,
		function(fireId)
			connect("OnceNow", fireId)
		end,
		function()
			pick():DisconnectNow()
		end,
		function()
			pick():DisconnectNow()
		end,
		function()
			pick():Disconnect()
		end,
		function()
			const connection = pick()
			reconnected[connection] = true
			connection[if random(3) == 1 then "Reconnect" else "ReconnectNow"](connection)
		end,
		function()
			if random(4) == 1 then
				signal:DisconnectAllNow()
				for _, connection in connections do
					touched[connection] = true
				end
			end
		end,
		function()
			fire("Fire")
		end,
		function()
			fire("FireNow")
		end,
		function()
			if random(10) == 1 then
				destroyed = true
				signal[if random(2) == 1 then "Destroy" else "DestroyNow"](signal)
			end
		end,
	}

	function change(fireId: number?): ()
		if not destroyed then operations[random(#operations)](fireId) end
	end

	const function checkPending(): ()
		for _, check in pending do
			check()
		end
		table.clear(pending)
	end

	for _ = 1, 3 do
		connect("Connect")
	end

	for _ = 1, STEPS do
		change()
		if destroyed then break end
		checkPending()
		table.clear(touched)
		const before = signal:GetConnections()
		const fireId = fires + 1
		fire("Fire")
		if not destroyed then
			for _, connection in before do
				-- A Once may have been used up by a nested FireNow, and is no longer connected then
				if connection.Connected and not touched[connection] and not seenBy[connection][fireId] then
					problem = problem or "a fire skipped a listener"
				end
			end
		end
		checkPending()
		if destroyed then break end

		const listed: { [any]: boolean } = {}
		for _, connection in signal:GetConnections() do
			listed[connection] = true
		end
		for _, connection in connections do
			if connection.Connected ~= (listed[connection] == true) then
				problem = problem or "GetConnections doesn't match Connected"
			end
		end
	end

	if destroyed and next(signal) ~= nil then problem = problem or "a destroyed signal has fields" end
	return problem
end

test.suite("Random programs", function(suite)
	for _, yields in { false, true } do
		const name = if yields then "deferred methods, with listeners that yield" else "deferred methods"
		suite:case(`{name}, match the reference signal`, function(assert)
			for seed = FIRST_SEED, FIRST_SEED + PROGRAMS - 1 do
				const expected = runDeferred(referenceSignal.new, seed, yields)
				const actual = runDeferred(Signal.new, seed, yields)
				if actual ~= expected then
					assert.that(false, `seed {seed}:\n\texpected {expected}\n\tgot      {actual}`)
				end
			end
		end)
	end

	suite:case("immediate methods keep the rules", function(assert)
		for seed = FIRST_SEED, FIRST_SEED + PROGRAMS - 1 do
			const problem = runImmediate(seed)
			if problem then assert.that(false, `seed {seed}: {problem}`) end
		end
	end)
end)
