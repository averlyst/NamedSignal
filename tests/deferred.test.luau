--[[
	Deferred mutation tests: what a listener changes with the methods that don't end in `Now` applies after the fire.
	Run from the repository root:
		lute test tests/deferred.test.luau

	Covers snapshots (connecting, disconnecting and destroying in a listener), the order of re-entrant fires and the
	mutations around them, `CancelAllMutations`, and arguments of queued fires.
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

test.suite("Snapshots", function(suite)
	suite:case("Connect and Once in a listener wait for the next fire", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		local added: { any } = {}
		signal:Once(function()
			table.insert(log, "A")
			added = { signal:Connect(logger(log, "C")), signal:Once(logger(log, "D")) }
			table.insert(log, tostring(added[1].Connected))
		end)
		signal:Connect(logger(log, "B"))

		signal:Fire()
		assert.eq(flush(log), "A false B")
		assert.eq(added[1].Connected and added[2].Connected, true)
		signal:Fire()
		assert.eq(flush(log), "B C D")
	end)

	suite:case("Disconnect in a listener still lets the listener run in this fire", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		local b: any
		signal:Connect(function()
			table.insert(log, "A")
			b:Disconnect()
			table.insert(log, tostring(b.Connected))
		end)
		b = signal:Connect(logger(log, "B"))

		signal:Fire()
		assert.eq(flush(log), "A true B")
		assert.eq(b.Connected, false)
		signal:Fire()
		assert.eq(flush(log), "A false")
	end)

	suite:case("DisconnectAll in a listener applies after the fire", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		signal:Connect(function()
			table.insert(log, "A")
			signal:DisconnectAll()
		end)
		signal:Connect(logger(log, "B"))
		signal:Fire()
		signal:Fire()
		assert.eq(flush(log), "A B")
	end)

	suite:case("Disconnect then Reconnect moves the connection to the end", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		local a: any
		local moved = false
		a = signal:Connect(function()
			table.insert(log, "A")
			if not moved then
				moved = true
				a:Disconnect()
				a:Reconnect()
			end
		end)
		signal:Connect(logger(log, "B"))
		signal:Fire()
		signal:Fire()
		assert.eq(flush(log), "A B B A")
	end)

	suite:case("Destroy in a listener applies after the fire", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		signal:Connect(function()
			table.insert(log, "A")
			signal:Destroy()
		end)
		signal:Connect(logger(log, "B"))
		signal:Fire()
		assert.eq(flush(log), "A B")
		assert.eq(next(signal :: any), nil)
	end)

	suite:case("Connection:Destroy in a listener applies after the fire", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		local b: any
		signal:Once(function()
			table.insert(log, "A")
			b:Destroy()
		end)
		b = signal:Connect(logger(log, "B"))
		signal:Connect(logger(log, "C"))
		signal:Fire()
		assert.eq(next(b :: any), nil)
		signal:Fire()
		assert.eq(flush(log), "A B C C")
	end)
end)

test.suite("Re-entrant fires", function(suite)
	suite:case("run after the current fire, without yielding", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		signal:Connect(function(depth: any)
			table.insert(log, `A{depth}`)
			if depth < 3 then
				signal:Fire(depth + 1)
				table.insert(log, "queued")
			end
		end)
		signal:Connect(function(depth: any)
			table.insert(log, `B{depth}`)
		end)
		signal:Fire(1)
		assert.eq(flush(log), "A1 queued B1 A2 queued B2 A3 B3")
	end)

	suite:case("keep the order of mutations before and after them", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		signal:Once(function()
			table.insert(log, "A")
			signal:Connect(logger(log, "before"))
			signal:Fire()
			signal:Connect(logger(log, "after"))
		end)
		signal:Fire()
		assert.eq(flush(log), "A before")
		signal:Fire()
		assert.eq(flush(log), "before after")
	end)

	suite:case("keep the mutations after them when no connections are left", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		signal:Connect(function()
			table.insert(log, "A")
			signal:DisconnectAll()
			signal:Fire()
			signal:Connect(logger(log, "X"))
		end)
		signal:Fire()
		assert.eq(flush(log), "A")
		signal:Fire()
		assert.eq(flush(log), "X")
	end)

	suite:case("pass every argument, including trailing nils", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		local first = true
		signal:Connect(function(...: any)
			table.insert(log, tostring(select("#", ...)))
			if first then
				first = false
				signal:Fire(nil, 1, nil)
			end
		end)
		signal:Fire()
		assert.eq(flush(log), "0 3")
	end)

	suite:case("can go through another signal", function(assert)
		const first, second = Signal.new(), Signal.new()
		const log: Log = {}
		first:Connect(function(value: any)
			table.insert(log, `first{value}`)
			if value == 1 then second:Fire() end
		end)
		first:Connect(function(value: any)
			table.insert(log, `last{value}`)
		end)
		second:Connect(function()
			table.insert(log, "second")
			first:Fire(2)
		end)
		first:Fire(1)
		assert.eq(flush(log), "first1 second last1 first2 last2")
	end)
end)

test.suite("CancelAllMutations", function(suite)
	suite:case("drops queued mutations and fires, but not later ones", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		signal:Once(function()
			table.insert(log, "A")
			signal:Connect(logger(log, "cancelled"))
			signal:Fire()
			signal:Connect(logger(log, "cancelled"))
			signal:CancelAllMutations()
			signal:Connect(logger(log, "kept"))
		end)
		signal:Fire()
		assert.eq(flush(log), "A")
		signal:Fire()
		assert.eq(flush(log), "kept")
	end)

	suite:case("does nothing outside of a fire", function(assert)
		const signal = Signal.new()
		signal:Connect(function() end)
		signal:CancelAllMutations()
		assert.eq(#signal:GetConnections(), 1)
	end)
end)
