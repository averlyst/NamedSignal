--[[
	Core behaviour tests, outside of a fire or with nothing re-entrant going on. Run from the repository root:
		lute test tests/signal.test.luau

	Covers connecting, arguments, `Once`, `Wait`, disconnecting and reconnecting in every position, `GetConnections`,
	destroying, and `wrap` (with a stand-in for `RBXScriptSignal`).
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

test.suite("Connect", function(suite)
	suite:case("calls listeners in connection order, on every fire", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		signal:Connect(logger(log, "A"))
		signal:Connect(logger(log, "B"))
		signal:Connect(logger(log, "C"))

		signal:Fire()
		assert.eq(flush(log), "A B C")
		signal:FireNow()
		assert.eq(flush(log), "A B C")
	end)

	suite:case("does nothing when fired without connections", function(assert)
		const signal = Signal.new()
		signal:Fire(1)
		signal:FireNow(1)
		assert.eq(#signal:GetConnections(), 0)
	end)

	suite:case("passes every argument, including nils", function(assert)
		const signal = Signal.new()
		local count = 0
		local second: unknown = nil
		signal:Connect(function(...: any)
			count = select("#", ...)
			second = select(2, ...)
		end)

		signal:Fire(nil, "x", nil)
		assert.eq(count, 3)
		assert.eq(second, "x" :: unknown)
		signal:Fire()
		assert.eq(count, 0)
	end)

	suite:case("exposes Signal, Connected and Callback", function(assert)
		const signal = Signal.new()
		const callback = function() end
		const connection = signal:Connect(callback)
		assert.that(connection.Signal == signal)
		assert.that(connection.Callback == callback)
		assert.eq(connection.Connected, true)
	end)

	suite:case("keeps signals independent", function(assert)
		const first, second = Signal.new(), Signal.new()
		const log: Log = {}
		first:Connect(logger(log, "first"))
		second:Connect(logger(log, "second"))
		first:Fire()
		assert.eq(flush(log), "first")
		first:DisconnectAll()
		second:Fire()
		assert.eq(flush(log), "second")
	end)
end)

test.suite("Once", function(suite)
	suite:case("runs a single time and is disconnected while it runs", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		local connection: any
		connection = signal:Once(function(value: any)
			table.insert(log, `{value} {connection.Connected}`)
		end)
		signal:Connect(logger(log, "B"))

		signal:Fire(1)
		signal:Fire(2)
		assert.eq(flush(log), "1 false B B")
	end)

	suite:case("runs once more after Reconnect", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		const connection = signal:Once(logger(log, "A"))
		signal:Fire()
		connection:Reconnect()
		signal:Fire()
		signal:Fire()
		assert.eq(flush(log), "A A")
	end)
end)

test.suite("Wait", function(suite)
	for _, method in { "Wait", "WaitNow" } do
		suite:case(`{method} yields until the next fire and returns its arguments`, function(assert)
			const signal = Signal.new() :: any
			local count, second = 0, nil :: unknown
			const thread = coroutine.create(function()
				const results = table.pack(signal[method](signal))
				count, second = results.n, results[2]
			end)

			coroutine.resume(thread)
			assert.eq(coroutine.status(thread), "suspended")
			signal:Fire(nil, 1, nil)
			assert.eq(count, 3)
			assert.eq(second, 1 :: unknown)
			assert.eq(coroutine.status(thread), "dead")
			assert.eq(#signal:GetConnections(), 0)
		end)

		suite:case(`{method} in a loop`, function(assert)
			const signal = Signal.new() :: any
			const log: Log = {}
			coroutine.wrap(function()
				for _ = 1, 3 do
					table.insert(log, tostring(signal[method](signal)))
				end
			end)()

			for i = 1, 4 do
				signal:Fire(i)
			end
			-- Immediate mode always joins the current fire, even right after being resumed by it
			assert.eq(flush(log), if method == "Wait" then "1 2 3" else "1 1 1")
		end)

		suite:case(`{method} can be resumed externally, which drops its connection`, function(assert)
			const signal = Signal.new() :: any
			local result: unknown = nil
			const thread = coroutine.create(function()
				result = signal[method](signal)
			end)

			coroutine.resume(thread)
			coroutine.resume(thread, "external")
			assert.eq(result, "external" :: unknown)
			assert.eq(#signal:GetConnections(), 0)
			signal:Fire("late")
			assert.eq(result, "external" :: unknown)
		end)

		suite:case(`{method} on a closed thread is skipped by the next fire`, function(assert)
			const signal = Signal.new() :: any
			const log: Log = {}
			const thread = coroutine.create(function()
				signal[method](signal)
				table.insert(log, "resumed")
			end)

			coroutine.resume(thread)
			signal:Connect(logger(log, "B"))
			coroutine.close(thread)
			signal:Fire()
			assert.eq(flush(log), "B")
			assert.eq(#signal:GetConnections(), 1)
		end)
	end
end)

test.suite("Disconnect and Reconnect", function(suite)
	const names = { "A", "B", "C" }
	for index, name in names do
		for _, suffix in { "", "Now" } do
			suite:case(`Disconnect{suffix} and Reconnect{suffix} {name} of A B C`, function(assert)
				const signal = Signal.new()
				const log: Log = {}
				const connections: { any } = {}
				for _, other in names do
					table.insert(connections, signal:Connect(logger(log, other)))
				end

				const others = table.clone(names)
				table.remove(others, index)
				const without = table.concat(others, " ")

				const connection = connections[index]
				connection["Disconnect" .. suffix](connection)
				connection["Disconnect" .. suffix](connection) -- Repeating it does nothing
				assert.eq(connection.Connected, false)
				signal:Fire()
				assert.eq(flush(log), without)

				connection["Reconnect" .. suffix](connection)
				connection["Reconnect" .. suffix](connection)
				assert.eq(connection.Connected, true)
				signal:Fire()
				assert.eq(flush(log), `{without} {name}`)

				connection["Disconnect" .. suffix](connection)
				signal:Fire()
				assert.eq(flush(log), without)
			end)
		end
	end

	suite:case("Reconnect works after every other connection is gone", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		const a = signal:Connect(logger(log, "A"))
		const b = signal:Connect(logger(log, "B"))
		b:Disconnect()
		a:Disconnect()
		b:Reconnect()
		signal:Fire()
		assert.eq(flush(log), "B")
		b:Disconnect()
		signal:Fire()
		assert.eq(flush(log), "")
	end)

	for _, method in { "DisconnectAll", "DisconnectAllNow" } do
		suite:case(`{method} drops every connection and leaves the signal usable`, function(assert)
			const signal = Signal.new() :: any
			const log: Log = {}
			const a = signal:Connect(logger(log, "A"))
			const b = signal:Connect(logger(log, "B"))
			signal[method](signal)
			assert.eq(a.Connected or b.Connected, false)
			signal:Fire()
			assert.eq(flush(log), "")

			signal:Connect(logger(log, "C"))
			a:Reconnect()
			signal:Fire()
			assert.eq(flush(log), "C A")
		end)
	end
end)

test.suite("GetConnections", function(suite)
	suite:case("lists active connections from oldest to newest", function(assert)
		const signal = Signal.new()
		const a = signal:Connect(function() end)
		const b = signal:Connect(function() end)
		const c = signal:Connect(function() end)

		const all = signal:GetConnections()
		assert.eq(#all, 3)
		assert.that(all[1] == a and all[2] == b and all[3] == c)

		b:Disconnect()
		const rest = signal:GetConnections()
		assert.eq(#rest, 2)
		assert.that(rest[1] == a and rest[2] == c)
		assert.eq(#all, 3, "an earlier list should not change")
	end)
end)

test.suite("Destroy", function(suite)
	for _, method in { "Destroy", "DestroyNow" } do
		suite:case(`Connection:{method} unlinks and clears the connection`, function(assert)
			const signal = Signal.new()
			const log: Log = {}
			signal:Connect(logger(log, "A"))
			const connection = signal:Connect(logger(log, "B")) :: any
			signal:Connect(logger(log, "C"))
			connection[method](connection)
			signal:Fire()
			assert.eq(flush(log), "A C")
			assert.eq(next(connection), nil)
			assert.eq(getmetatable(connection), nil)
		end)

		suite:case(`Signal:{method} disconnects everything and clears the signal`, function(assert)
			const signal = Signal.new() :: any
			const connection = signal:Connect(function() end)
			signal[method](signal)
			assert.eq(connection.Connected, false)
			assert.eq(next(signal), nil)
			assert.eq(getmetatable(signal), nil)
		end)
	end
end)

test.suite("wrap", function(suite)
	suite:case("fires with the wrapped signal and lets go of it when destroyed", function(assert)
		local handler: ((...any) -> ())? = nil
		const source = {
			Connect = function(_self: unknown, callback: (...any) -> ())
				handler = callback
				return {
					Disconnect = function()
						handler = nil
					end,
				}
			end,
		}

		const signal = (Signal.wrap :: any)(source)
		local count, first = 0, nil :: unknown
		signal:Connect(function(...: any)
			count, first = select("#", ...), (...)
		end)

		assert.that(handler)
		if handler then handler("x", nil) end
		assert.eq(count, 2)
		assert.eq(first, "x" :: unknown)

		signal:Destroy()
		assert.eq(handler, nil)
	end)
end)
