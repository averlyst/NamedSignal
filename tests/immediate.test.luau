--[[
	Immediate mode tests: the `Now` methods called by a listener during a fire. Run from the repository root:
		lute test tests/immediate.test.luau

	Covers who still runs in the current fire after each method, with the listener first, in the middle and last, nested
	`FireNow`, and `WaitNow` as an end-of-dispatch hook.
]]

const test = require("@std/test")

const Signal = require("../src")

type Log = { string }

--- Returns a listener that appends `name` to `log`
const function logger(log: Log, name: string): () -> ()
	return function()
		table.insert(log, name)
	end
end

--- Empties `log`, returning what it held as one string
const function flush(log: Log): string
	const text = table.concat(log, " ")
	table.clear(log)
	return text
end

test.suite("ConnectNow and OnceNow", function(suite)
	for _, method in { "ConnectNow", "OnceNow" } do
		for position = 1, 3 do
			suite:case(`{method} by listener {position} of 3 runs the new listener last in this fire`, function(assert)
				const signal = Signal.new() :: any
				const log: Log = {}
				local added = false
				for i = 1, 3 do
					signal:Connect(function()
						table.insert(log, tostring(i))
						if i == position and not added then
							added = true
							const connection = signal[method](signal, logger(log, "new"))
							assert.eq(connection.Connected, true)
						end
					end)
				end
				signal:Fire()
				assert.eq(flush(log), "1 2 3 new")
				signal:Fire()
				assert.eq(flush(log), if method == "ConnectNow" then "1 2 3 new" else "1 2 3")
			end)
		end
	end

	for _, first in { "Connect", "Once" } do
		for _, last in { "Once", "DisconnectNow", "DestroyNow" } do
			suite:case(
				`ConnectNow in a last listener gone by {last}, after a {first}, runs in this fire`,
				function(assert)
					const signal = Signal.new() :: any
					const log: Log = {}
					signal[first](signal, logger(log, "A"))
					local connection: any
					connection = signal[if last == "Once" then "Once" else "Connect"](signal, function()
						table.insert(log, "B")
						if last ~= "Once" then connection[last](connection) end
						signal:ConnectNow(logger(log, "new1"))
						signal:ConnectNow(logger(log, "new2"))
					end)
					signal:Fire()
					assert.eq(flush(log), "A B new1 new2")
					signal:Fire()
					assert.eq(flush(log), if first == "Once" then "new1 new2" else "A new1 new2")
				end
			)
		end
	end

	suite:case("WaitNow after being resumed last resumes again in this fire", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		signal:Connect(logger(log, "A"))
		coroutine.wrap(function()
			for i = 1, 3 do
				signal:WaitNow()
				table.insert(log, tostring(i))
			end
		end)()
		signal:Fire()
		assert.eq(flush(log), "A 1 2 3")
	end)

	suite:case("ConnectNow in the only listener, a Once, runs the new listener a single time", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		signal:Once(function()
			table.insert(log, "A")
			signal:ConnectNow(logger(log, "new"))
		end)
		signal:Fire()
		assert.eq(flush(log), "A new")
	end)
end)

test.suite("DisconnectNow and DestroyNow", function(suite)
	for _, method in { "DisconnectNow", "DestroyNow" } do
		for target = 1, 4 do
			suite:case(`{method} on listener {target} by listener 2 of 4`, function(assert)
				const signal = Signal.new()
				const log: Log = {}
				const connections: { any } = {}
				local done = false
				for i = 1, 4 do
					connections[i] = signal:Connect(function()
						table.insert(log, tostring(i))
						if i == 2 and not done then
							done = true
							connections[target][method](connections[target])
						end
					end)
				end

				const rest: { string } = {}
				for i = 1, 4 do
					if i ~= target then table.insert(rest, tostring(i)) end
				end

				signal:Fire()
				-- Listeners 1 and 2 have already been called by then
				assert.eq(flush(log), if target <= 2 then "1 2 3 4" else table.concat(rest, " "))
				signal:Fire()
				assert.eq(flush(log), table.concat(rest, " "))
			end)
		end
	end

	suite:case("DisconnectNow on every later listener stops the fire", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		const later: { any } = {}
		signal:Connect(function()
			table.insert(log, "A")
			for _, connection in later do
				connection:DisconnectNow()
			end
		end)
		table.insert(later, signal:Connect(logger(log, "B")))
		table.insert(later, signal:Connect(logger(log, "C")))
		signal:Fire()
		assert.eq(flush(log), "A")
	end)

	for _, method in { "DisconnectAllNow", "DestroyNow" } do
		suite:case(`Signal:{method} stops the fire`, function(assert)
			const signal = Signal.new() :: any
			const log: Log = {}
			signal:Connect(logger(log, "A"))
			signal:Connect(function()
				table.insert(log, "B")
				signal[method](signal)
			end)
			signal:Connect(logger(log, "C"))
			signal:Fire()
			assert.eq(flush(log), "A B")
			if method == "DestroyNow" then
				assert.eq(next(signal), nil)
			else
				assert.eq(#signal:GetConnections(), 0)
			end
		end)
	end

	suite:case("DisconnectAllNow then ConnectNow runs only the new listener", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		signal:Connect(function()
			table.insert(log, "A")
			signal:DisconnectAllNow()
			signal:ConnectNow(logger(log, "new"))
		end)
		signal:Connect(logger(log, "B"))
		signal:Fire()
		assert.eq(flush(log), "A new")
		signal:Fire()
		assert.eq(flush(log), "new")
	end)
end)

test.suite("ReconnectNow", function(suite)
	--- Connects A to D, where A runs `change` the first time, and returns who ran in one fire
	const function runWith(change: (signal: any, connections: { any }, log: Log) -> ()): string
		const signal = Signal.new() :: any
		const log: Log = {}
		const connections: { any } = {}
		local changed = false
		connections[1] = signal:Connect(function()
			table.insert(log, "A")
			if not changed then
				changed = true
				change(signal, connections, log)
			end
		end)
		for i, name in { "B", "C", "D" } do
			connections[i + 1] = signal:Connect(logger(log, name))
		end
		signal:Fire()
		return flush(log)
	end

	suite:case("on the next listener doesn't skip others when the caller is disconnected", function(assert)
		assert.eq(
			runWith(function(signal, connections, log)
				connections[1]:DisconnectNow()
				connections[2]:DisconnectNow()
				signal:ConnectNow(logger(log, "new"))
				connections[2]:ReconnectNow()
			end),
			"A C D new B"
		)
	end)

	suite:case("on the running listener doesn't skip others", function(assert)
		assert.eq(
			runWith(function(_, connections)
				connections[1]:DisconnectNow()
				connections[1]:ReconnectNow()
			end),
			"A B C D A"
		)
	end)

	suite:case("on the running listener doesn't skip others when it yields", function(assert)
		assert.eq(
			runWith(function(_, connections)
				connections[1]:DisconnectNow()
				connections[1]:ReconnectNow()
				coroutine.yield()
			end),
			"A B C D A"
		)
	end)

	suite:case("on itself in every call doesn't loop when it's the last listener", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		local connection: any
		connection = signal:Connect(function()
			table.insert(log, "A")
			assert.that(#log < 10, "the fire never ends")
			connection:DisconnectNow()
			connection:ReconnectNow()
		end)
		signal:Fire()
		assert.eq(flush(log), "A")
		signal:Fire()
		assert.eq(flush(log), "A")
	end)
end)

test.suite("FireNow", function(suite)
	suite:case("runs inside the current fire", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		signal:Connect(function(depth: any)
			table.insert(log, `A{depth}`)
			if depth == 1 then signal:FireNow(2) end
		end)
		signal:Connect(function(depth: any)
			table.insert(log, `B{depth}`)
		end)
		signal:Fire(1)
		assert.eq(flush(log), "A1 A2 B2 B1")
	end)

	for _, method in { "Destroy", "DestroyNow" } do
		suite:case(`doesn't lose the fire around it when it runs {method} on the running connection`, function(assert)
			const signal = Signal.new()
			const log: Log = {}
			local a: any
			signal:Connect(logger(log, "first"))
			a = signal:Connect(function(depth: any)
				table.insert(log, `A{depth}`)
				if depth == 1 then
					signal:FireNow(2)
				else
					a[method](a)
				end
			end)
			signal:Connect(function(depth: any)
				table.insert(log, `B{depth}`)
			end)
			signal:Fire(1)
			assert.eq(flush(log), "first A1 first A2 B2 B1")
			assert.eq(next(a :: any), nil)
		end)
	end

	suite:case("does not end deferral for the fire around it", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		local b: any
		signal:Connect(function(depth: any)
			table.insert(log, `A{depth}`)
			if depth == 1 then
				signal:FireNow(2)
				b:Disconnect()
				table.insert(log, tostring(b.Connected))
			end
		end)
		b = signal:Connect(function(depth: any)
			table.insert(log, `B{depth}`)
		end)
		signal:Fire(1)
		assert.eq(flush(log), "A1 A2 B2 true B1")
		assert.eq(b.Connected, false)
	end)
end)

test.suite("WaitNow", function(suite)
	suite:case("in a listener resumes after the other listeners of this fire", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		signal:Connect(function()
			table.insert(log, "A")
			signal:WaitNow()
			table.insert(log, "cleanup")
		end)
		signal:Connect(logger(log, "B"))
		signal:Connect(logger(log, "C"))
		signal:Fire()
		assert.eq(flush(log), "A B C cleanup")
		signal:Fire()
		assert.eq(flush(log), "A B C cleanup")
	end)
end)
