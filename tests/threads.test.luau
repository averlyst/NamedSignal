--[[
	Thread tests: listeners that yield or error, and what happens to the reused dispatch threads. Run from the
	repository root:
		lute test tests/threads.test.luau

	Error reports are printed, and can't be captured in the same process, so tests/fixtures/listenerError.luau runs in
	a child process.
]]

const process = require("@std/process")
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

test.suite("Yielding listeners", function(suite)
	suite:case("don't hold up the others, and resume where they stopped", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		const threads: { thread } = {}
		for i = 1, 3 do
			signal:Connect(function(value: any)
				table.insert(log, tostring(i))
				table.insert(threads, coroutine.running())
				coroutine.yield()
				table.insert(log, `{i}{value}`)
			end)
		end

		signal:Fire("a")
		assert.eq(flush(log), "1 2 3")
		assert.that(threads[1] ~= threads[2] and threads[2] ~= threads[3])

		-- Fire again while the first three are still suspended
		signal:Fire("b")
		assert.eq(flush(log), "1 2 3")
		for i = 6, 1, -1 do
			coroutine.resume(threads[i])
		end
		assert.eq(flush(log), "3b 2b 1b 3a 2a 1a")
	end)

	for _, method in { "Disconnect", "DisconnectNow" } do
		suite:case(`don't rerun later listeners when resumed after {method}`, function(assert)
			const signal = Signal.new()
			const log: Log = {}
			local thread: thread? = nil
			const connection = signal:Connect(function()
				table.insert(log, "A1")
				thread = coroutine.running()
				coroutine.yield()
				table.insert(log, "A2")
			end) :: any
			signal:Connect(logger(log, "B"))
			signal:Connect(logger(log, "C"))

			signal:Fire()
			connection[method](connection)
			coroutine.resume(thread :: thread)
			assert.eq(flush(log), "A1 B C A2")
		end)
	end

	suite:case("don't rerun later listeners from a Once", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		local thread: thread? = nil
		signal:Once(function()
			table.insert(log, "A1")
			thread = coroutine.running()
			coroutine.yield()
			table.insert(log, "A2")
		end)
		signal:Connect(logger(log, "B"))
		signal:Fire()
		coroutine.resume(thread :: thread)
		assert.eq(flush(log), "A1 B A2")
	end)

	suite:case("can be resumed by a later listener of the same fire", function(assert)
		const signal = Signal.new()
		const log: Log = {}
		local thread: thread? = nil
		signal:Connect(function()
			table.insert(log, "A1")
			thread = coroutine.running()
			coroutine.yield()
			table.insert(log, "A2")
		end)
		signal:Connect(function()
			table.insert(log, "B1")
			coroutine.resume(thread :: thread)
			table.insert(log, "B2")
		end)
		signal:Connect(logger(log, "C"))
		signal:Fire()
		assert.eq(flush(log), "A1 B1 A2 B2 C")
	end)
end)

test.suite("Dispatch threads", function(suite)
	suite:case("are shared by listeners that don't yield, and reused by later fires", function(assert)
		const signal = Signal.new()
		const threads: { thread } = {}
		for _ = 1, 3 do
			signal:Connect(function()
				table.insert(threads, coroutine.running())
			end)
		end
		signal:Fire()
		signal:Fire()
		assert.eq(#threads, 6)
		for _, thread in threads do
			assert.that(thread == threads[1])
		end
		assert.that(coroutine.running() ~= threads[1])
	end)

	suite:case("can be closed externally, idle or in a listener", function(assert)
		const signal = Signal.new()
		const threads: { thread } = {}
		local count = 0
		for i = 1, 5 do
			signal:Connect(function()
				count += 1
				threads[i] = coroutine.running()
				coroutine.yield()
			end)
		end

		signal:Fire()
		assert.eq(count, 5)
		for _, thread in threads do
			coroutine.resume(thread)
		end

		-- All five are idle now
		for i = 1, 5, 2 do
			coroutine.close(threads[i])
		end
		signal:Fire()
		assert.eq(count, 10)

		-- All five are in a listener now
		for _, thread in threads do
			coroutine.close(thread)
		end
		signal:Fire()
		assert.eq(count, 15)
		for _, thread in threads do
			coroutine.resume(thread)
		end
	end)

	-- Happens when a listener calls a yielding engine method and something else resumes it before the method is done
	suite:case("can be resumed externally while idle", function(assert)
		const pending = Signal.new()
		const idle: { thread } = {}
		for i = 1, 2 do
			pending:Connect(function()
				idle[i] = coroutine.running()
				coroutine.yield()
			end)
		end
		pending:Fire()
		for _, thread in idle do
			coroutine.resume(thread)
		end

		-- Both are idle now, one in each layer of the cache
		for _, thread in idle do
			for _ = 1, 3 do
				assert.that(coroutine.resume(thread, "late result"))
				assert.eq(coroutine.status(thread), "suspended")
			end
		end

		const signal = Signal.new()
		const log: Log = {}
		const threads: { thread } = {}
		for i = 1, 5 do
			signal:Connect(function()
				table.insert(log, tostring(i))
				threads[i] = coroutine.running()
				coroutine.yield()
				table.insert(log, `end{i}`)
			end)
		end
		for _ = 1, 2 do
			signal:Fire()
			assert.eq(flush(log), "1 2 3 4 5")
			-- Each has its own thread, and the idle ones are still reused
			for i, thread in threads do
				assert.eq(table.find(threads, thread), i)
			end
			for _, thread in idle do
				assert.that(table.find(threads, thread) ~= nil)
			end
			for _, thread in threads do
				coroutine.resume(thread)
			end
			assert.eq(flush(log), "end1 end2 end3 end4 end5")
		end
	end)
end)

test.suite("Listener errors", function(suite)
	suite:case("are reported once each, and don't stop the fire or later ones", function(assert)
		const result = process.run({ tostring(process.execPath()), "run", "tests/fixtures/listenerError.luau" })
		const output = result.stdout .. result.stderr
		assert.that(result.ok, output)
		assert.strContains(output, "[A B C A B C]", 1)
		assert.strContains(output, "listenerError.luau:10: string error", 2)
		assert.strContains(output, "table error", 2)
	end)
end)
