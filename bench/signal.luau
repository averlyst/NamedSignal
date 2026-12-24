--[[
	Signal benchmark: compares the working tree's `src` with other versions of it. Run from the repository root:
		lute run bench/signal.luau [git ref...]

	`<git ref>` is any tag, branch or commit (`v2.2.0`, `HEAD`, `main~3`), and defaults to the latest release tag. Lower
	is better throughout, and percentages are relative to `src`.

	The `same` column is a second copy of `src`: its percentage is the noise, so differences around that size mean
	nothing.

	How it measures:
	* Versions are copied to `bench/.versions` (ignored by git) and loaded side by side.
	* Each case alternates between them over many short rounds and keeps the best time of each, as noise only ever
	  adds time.
	* That repeats in several processes, one at a time and with the versions loaded in a different order, and the
	  median is reported. A single process isn't enough: where its tables and code end up in memory can make one
	  version up to 50% slower for the whole process.

	Cases are named after the Speed Certification of Gohan's Certification where they match, but the numbers aren't
	comparable with it: that runs in Roblox, with `task.spawn` and other iteration counts.
]]

--!optimize 2

const fs = require("@std/fs")
const process = require("@std/process")

type Setup = (Signal: any) -> (n: number) -> ()
type Case = { name: string, setup: Setup }

const VERSIONS_FOLDER = "bench/.versions"
const SOURCE_FILES = { "init.luau", "Types.luau" }
const PROCESSES = 7
const ROUNDS = 75
-- Seconds each round should take at least, well above the clock's resolution
const ROUND_TIME = 0.001
-- Signals created per version to measure memory
const MEMORY_SAMPLES = 10000

-- Cases --

const function noop(): () end

--- Returns a signal with `count` listeners
const function newWithListeners(Signal: any, count: number, listener: (...any) -> ()): any
	const signal = Signal.new()
	for _ = 1, count do
		signal:Connect(listener)
	end
	return signal
end

const function fireCase(name: string, count: number): Case
	return {
		name = name,
		setup = function(Signal)
			const signal = newWithListeners(Signal, count, noop)
			return function(n)
				for _ = 1, n do
					signal:Fire(1, 2)
				end
			end
		end,
	}
end

--[[
	Fires listeners that yield, then resumes them so that their threads can be reused. With `isClosing`, the threads are
	closed after that, which is the worst case for the thread cache: every listener needs a new thread.
]]
const function yieldCase(name: string, count: number, isClosing: boolean?): Case
	return {
		name = name,
		setup = function(Signal)
			const threads: { thread } = {}
			local yielded = 0
			const signal = newWithListeners(Signal, count, function()
				yielded += 1
				threads[yielded] = coroutine.running()
				coroutine.yield()
			end)
			return function(n)
				for _ = 1, n do
					yielded = 0
					signal:Fire(1, 2)
					for i = 1, count do
						coroutine.resume(threads[i])
					end
					if not isClosing then continue end
					for i = 1, count do
						coroutine.close(threads[i])
					end
				end
			end
		end,
	}
end

const CASES: { Case } = {
	{
		name = "Create",
		setup = function(Signal)
			return function(n)
				for _ = 1, n do
					Signal.new()
				end
			end
		end,
	},
	{
		name = "Connect (10 on a new signal)",
		setup = function(Signal)
			return function(n)
				for _ = 1, n do
					newWithListeners(Signal, 10, noop)
				end
			end
		end,
	},
	{
		name = "Connect, Disconnect",
		setup = function(Signal)
			const signal = newWithListeners(Signal, 10, noop)
			return function(n)
				for _ = 1, n do
					signal:Connect(noop):Disconnect()
				end
			end
		end,
	},
	{
		name = "DisconnectAll (10 connected)",
		setup = function(Signal)
			return function(n)
				for _ = 1, n do
					newWithListeners(Signal, 10, noop):DisconnectAll()
				end
			end
		end,
	},
	{
		name = "Once, Fire",
		setup = function(Signal)
			const signal = Signal.new()
			return function(n)
				for _ = 1, n do
					signal:Once(noop)
					signal:Fire(1, 2)
				end
			end
		end,
	},
	{
		name = "Wait, Fire",
		setup = function(Signal)
			const signal = Signal.new()
			coroutine.wrap(function()
				while true do
					signal:Wait()
				end
			end)()
			return function(n)
				for _ = 1, n do
					signal:Fire(1, 2)
				end
			end
		end,
	},
	fireCase("Fire none", 0),
	fireCase("Fire one", 1),
	fireCase("Fire 10", 10),
	fireCase("Fire 100", 100),
	yieldCase("Fire one, yielding", 1),
	yieldCase("Fire 10, yielding", 10),
	yieldCase("Fire one, thread closed", 1, true),
	yieldCase("Fire 10, threads closed", 10, true),
	{
		name = "Fire one, re-entrant",
		setup = function(Signal)
			const signal = Signal.new()
			local outer = true
			signal:Connect(function()
				outer = not outer
				if not outer then signal:Fire(1, 2) end
			end)
			return function(n)
				for _ = 1, n do
					signal:Fire(1, 2)
				end
			end
		end,
	},
	{
		name = "Connect, Disconnect in a fire",
		setup = function(Signal)
			const signal = Signal.new()
			signal:Connect(function()
				signal:Connect(noop):Disconnect()
			end)
			return function(n)
				for _ = 1, n do
					signal:Fire(1, 2)
				end
			end
		end,
	},
}

-- Bytes per item kept alive
const MEMORY_CASES: { { name: string, create: (Signal: any) -> any } } = {
	{
		name = "Signal",
		create = function(Signal)
			return Signal.new()
		end,
	},
	{
		name = "Signal, 1 connection",
		create = function(Signal)
			return newWithListeners(Signal, 1, noop)
		end,
	},
	{
		name = "Signal, 10 connections",
		create = function(Signal)
			return newWithListeners(Signal, 10, noop)
		end,
	},
}

-- Measuring (child process) --

const function time(run: (n: number) -> (), n: number): number
	const start = os.clock()
	run(n)
	return os.clock() - start
end

--[[
	Returns the bytes in use by live objects. Lute has no `collectgarbage`, but allocating drives the collector, so
	allocate until a weakly held table is gone, a few times over. The buffers allocated for that count as memory in use
	too until they are collected, so keep the lowest reading, taken right after a collection.
]]
const function measureLiveBytes(): number
	local lowest = math.huge
	for _ = 1, 4 do
		const weak = setmetatable({ {} }, { __mode = "v" }) :: { any }
		while weak[1] do
			buffer.create(1024)
			lowest = math.min(lowest, gcinfo())
		end
	end
	return lowest * 1024
end

const function measureMemory(create: (Signal: any) -> any, Signal: any): number
	const kept = table.create<<any>>(MEMORY_SAMPLES)
	const before = measureLiveBytes()
	for i = 1, MEMORY_SAMPLES do
		kept[i] = create(Signal)
	end
	const bytes = (measureLiveBytes() - before) / MEMORY_SAMPLES
	table.clear(kept)
	return bytes
end

--- Measures every case for the versions in `folders`, printing `kind<TAB>case<TAB>folder<TAB>value` lines
const function runChild(folders: { string }): ()
	const modules: { any } = {}
	for i, folder in folders do
		modules[i] = (require :: any)(`./.versions/{folder}`)
	end

	for caseIndex, case in CASES do
		const runs: { (n: number) -> () } = {}
		const best: { number } = {}
		for i, Signal in modules do
			runs[i] = case.setup(Signal)
			best[i] = math.huge
		end

		-- All versions get the same number of iterations, enough for the fastest to fill a round
		local n = 1
		for _, run in runs do
			while time(run, n) < ROUND_TIME do
				n *= 2
			end
		end

		for round = 1, ROUNDS do
			for offset = 1, #runs do
				const i = (round + offset) % #runs + 1
				best[i] = math.min(best[i], time(runs[i], n))
			end
		end

		for i, folder in folders do
			print(`time\t{caseIndex}\t{folder}\t{best[i] / n * 1e9}`)
		end
	end

	for caseIndex, case in MEMORY_CASES do
		for i, folder in folders do
			print(`memory\t{caseIndex}\t{folder}\t{measureMemory(case.create, modules[i])}`)
		end
	end
end

-- Reporting (parent process) --

const function fail(message: string): never
	print(`bench: {message}`)
	return process.exit(1)
end

const function git(args: { string }): string
	const result = process.run({ "git", table.unpack(args) })
	if not result.ok then fail(`'git {table.concat(args, " ")}' failed:\n{result.stderr}`) end
	return result.stdout
end

--- Copies a version's files to `bench/.versions/<folder>`
const function writeVersion(folder: string, read: (file: string) -> string): ()
	const path = `{VERSIONS_FOLDER}/{folder}`
	if not fs.exists(path) then fs.createDirectory(path, { makeParents = true }) end
	for _, file in SOURCE_FILES do
		fs.writeStringToFile(`{path}/{file}`, read(file))
	end
end

const function median(values: { number }): number
	table.sort(values)
	const middle = #values // 2
	return if #values % 2 == 1 then values[middle + 1] else (values[middle] + values[middle + 1]) / 2
end

const function runParent(refs: { string }): ()
	if not fs.exists("src/init.luau") then fail("run this from the repository root") end
	if #refs == 0 then
		refs = { (string.gsub(git({ "describe", "--tags", "--abbrev=0" }), "%s+$", "")) }
	end

	const names = { "src", "same" }
	const folders = { "src", "same" }
	const function readWorkingTree(file: string): string
		return fs.readFileToString(`src/{file}`)
	end
	writeVersion("src", readWorkingTree)
	writeVersion("same", readWorkingTree)

	for _, ref in refs do
		const revision = git({ "rev-parse", "--verify", "--end-of-options", ref .. "^{commit}" })
		const commit = string.match(revision, "^%x+") :: string
		const folder = "commit" .. string.sub(commit, 1, 12)
		if table.find(folders, folder) then fail(`'{ref}' is listed twice, or is the same commit as another ref`) end
		writeVersion(folder, function(file)
			return git({ "show", `{commit}:src/{file}` })
		end)
		table.insert(names, ref)
		table.insert(folders, folder)
	end

	-- samples[kind .. case .. folder] = one value per process
	const samples: { [string]: { number } } = {}
	print(`{PROCESSES} processes, {#CASES} cases, versions: {table.concat(names, ", ")}`)
	for run = 1, PROCESSES do
		const args = { tostring(process.execPath()), "run", "bench/signal.luau", "--child" }
		for offset = 1, #folders do
			table.insert(args, folders[(run + offset) % #folders + 1])
		end

		const result = process.run(args)
		if not result.ok then fail(`a benchmark process failed:\n{result.stdout}{result.stderr}`) end
		for kind, case, folder, value in string.gmatch(result.stdout, "(%a+)\t(%d+)\t(%w+)\t([^\r\n]+)") do
			const key = `{kind} {case} {folder}`
			const list = samples[key] or {}
			samples[key] = list
			table.insert(list, tonumber(value) :: number)
		end
	end

	const function report(kind: string, title: string, caseNames: { string }): ()
		local header = string.format("\n%-30s", title)
		for i, name in names do
			header ..= string.format(if i == 1 then "%10s" else "%18s", name)
		end
		print(header)

		for caseIndex, caseName in caseNames do
			local line = string.format("%-30s", caseName)
			local own = 0
			for i, folder in folders do
				const value = median(samples[`{kind} {caseIndex} {folder}`])
				if i == 1 then
					own = value
					line ..= string.format("%10.0f", value)
				else
					line ..= string.format("%10.0f %+6.1f%%", value, (value / own - 1) * 100)
				end
			end
			print(line)
		end
	end

	const function namesOf(cases: { read [number]: { read name: string } }): { string }
		const list: { string } = {}
		for _, case in cases do
			table.insert(list, case.name)
		end
		return list
	end

	report("time", "Time (ns)", namesOf(CASES))
	report("memory", "Memory (bytes)", namesOf(MEMORY_CASES))
end

-- Main --

const args = { select(2, ...) }
if args[1] == "--child" then
	runChild({ table.unpack(args, 2) })
else
	runParent(args)
end
