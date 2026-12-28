--[[
	Compares NamedSignal with other signal libraries inside Roblox, for the benchmarks page of the docs. Run from the
	repository root:

	1. `lute run bench/libraries.luau` downloads the libraries (needs `curl`) and builds
	   `bench/.versions/libraries.rbxl` with Rojo.
	2. Open that file in Roblox Studio and press Run (F8). It takes a few minutes and prints its results as JSON to the
	   output, between two markers. Leave Studio and the computer alone meanwhile.
	3. Save the JSON to a file and run `lute run bench/libraries.luau import <files...>`, which writes
	   `docs/src/data/benchmarks.json`. Given several runs, it keeps the lowest time of each measurement, as noise only
	   ever adds time, and the median for scenarios that report a difference. `connect` needs that the most, since the garbage collector can run in the middle of it.

	Libraries are pinned to a commit in LIBRARIES, or copied to `bench/vendor` if they have no repository. After bumping one, update its version too and measure again.

	Libraries that can't do an operation have no time for it, and are listed under `failures` instead.

	NamedSignal is measured twice: with `ERROR_INFO_MODE` set to "Warn", which is what "Auto" uses on live servers, and
	with "Full", which is what it uses in Studio.

	To compare versions of NamedSignal with each other, use `bench/signal.luau`, which doesn't need Roblox.
]]

const fs = require("@std/fs")
const json = require("@std/json")
const process = require("@std/process")

const manifest = require("../default.pkg")

type Repository = {
	repository: string,
	commit: string,
	-- Path in the repository, by path in the ModuleScript
	files: { [string]: string },
}
-- The path of a folder with the files of the ModuleScript
type Vendored = string
type Library = {
	id: string,
	name: string,
	version: string,
	url: string,
	source: Repository | Vendored,
	-- The one scenario to measure it in, if it isn't for all of them
	only: string?,
}

const FOLDER = "bench/.versions/libraries"
const PLACE_FILE = "bench/.versions/libraries.rbxl"
const PROJECT_FILE = "bench/.versions/libraries.project.json"
const DATA_FILE = "docs/src/data/benchmarks.json"
const ERROR_INFO_MODE = '= "Auto"\n'

const LIBRARIES: { Library } = {
	{
		id = "GoodSignal",
		name = "GoodSignal",
		version = "0.3.1",
		url = "https://github.com/stravant/goodsignal",
		source = {
			repository = "stravant/goodsignal",
			commit = "99497c8cd6e5b50c5f4f12796d4ebc3e7dbf9d1f",
			files = { ["init.luau"] = "src/init.lua" },
		},
	},
	{
		id = "RbxUtilSignal",
		name = "RbxUtil Signal",
		version = "2.0.3",
		url = "https://sleitnick.github.io/RbxUtil/api/Signal/",
		source = {
			repository = "Sleitnick/RbxUtil",
			commit = "5437776752daaeb2f6e43b23c03be2ee5af71a56",
			files = { ["init.luau"] = "modules/signal/init.luau" },
		},
	},
	{
		id = "FastSignal",
		name = "FastSignal",
		version = "10.4.0",
		url = "https://rblxutils.github.io/FastSignal/",
		source = {
			repository = "RBLXUtils/FastSignal",
			commit = "21b1cf7b7a4e0fc38d47c3c66b3b12363099dd48",
			files = {
				["init.luau"] = "src/ReplicatedStorage/FastSignal/init.lua",
				["Immediate.luau"] = "src/ReplicatedStorage/FastSignal/Immediate.lua",
				["Deferred.luau"] = "src/ReplicatedStorage/FastSignal/Deferred.lua",
			},
		},
	},
	{
		id = "SignalPlus",
		name = "Signal+",
		version = "3.7.2",
		url = "https://alexxander.gitbook.io/signalplus",
		source = {
			repository = "AlexanderLindholt/SignalPlus",
			commit = "535b9fdfbc218f826703092b6b5bd6f8675aecf0",
			files = { ["init.luau"] = "source/init.luau" },
		},
	},
	{
		id = "LemonSignal",
		name = "LemonSignal",
		version = "2.0.0",
		url = "https://data-oriented-house.github.io/LemonSignal/",
		source = {
			repository = "Data-Oriented-House/LemonSignal",
			commit = "540ce9dc5fdce5cb275a7c69c66669706d9c9bd2",
			files = { ["init.luau"] = "src/LemonSignal.lua" },
		},
	},
	{
		-- Its API has other names and returns functions to disconnect with, which `compare.server.luau` adapts to
		id = "LuauSignal",
		name = "LuauSignal",
		version = "0.7.0",
		url = "https://ffrostfall.github.io/luausignal/docs/intro",
		source = {
			repository = "ffrostfall/LuauSignal",
			commit = "84a9672aed30c0e142a14fe3221eece4dda2516f",
			files = { ["init.luau"] = "src/init.luau" },
		},
	},
	{
		-- Only published on the Creator Store, which can't be downloaded without Studio and only has the latest version
		id = "SomeSignal",
		name = "SomeSignal",
		version = "3.0.2",
		url = "https://devforum.roblox.com/t/4368633",
		source = "bench/vendor/SomeSignal",
	},
	{
		-- The last version where Connect takes arguments to pass to the listener. Fires copy the payload for each of those.
		-- Otherwise it's as fast as v2, so there's no need to measure it in the rest.
		id = "LemonSignalV1",
		name = "LemonSignal v1 (extra argument)",
		only = "firePayload",
		version = "1.11.0",
		url = "https://github.com/Data-Oriented-House/LemonSignal/tree/v1.11.0",
		source = {
			repository = "Data-Oriented-House/LemonSignal",
			commit = "c3057935d73c437040a61dd85f111001f29156bc",
			files = { ["init.luau"] = "src/LemonSignal.lua" },
		},
	},
}

const function fail(message: string): never
	print(`bench: {message}`)
	return process.exit(1)
end

const function run(args: { string }): string
	const result = process.run(args)
	if not result.ok then fail(`'{table.concat(args, " ")}' failed:\n{result.stdout}{result.stderr}`) end
	return result.stdout
end

const function makeFolder(path: string): ()
	if not fs.exists(path) then fs.createDirectory(path, { makeParents = true }) end
end

--- Writes a copy of `src` with the given `ERROR_INFO_MODE`
const function writeNamedSignal(folder: string, mode: string): ()
	makeFolder(folder)
	const source = fs.readFileToString("src/init.luau")
	const from, to = string.find(source, ERROR_INFO_MODE, 1, true)
	if not from or not to then fail('no `ERROR_INFO_MODE` set to "Auto" in src/init.luau') end
	const before, after = string.sub(source, 1, (from :: number) - 1), string.sub(source, (to :: number) + 1)
	fs.writeStringToFile(`{folder}/init.luau`, `{before}= "{mode}"\n{after}`)
	fs.writeStringToFile(`{folder}/Types.luau`, fs.readFileToString("src/Types.luau"))
end

--- Downloads a library if needed, and returns the path of its folder
const function getSource(library: Library): string
	const source = library.source
	if type(source) == "string" then return source end

	-- The commit is in the path, so that bumping it downloads the files again
	const folder = `{FOLDER}/{library.id}-{string.sub(source.commit, 1, 12)}`
	makeFolder(folder)
	for name, path in source.files do
		const file = `{folder}/{name}`
		if not fs.exists(file) then
			print(`downloading {source.repository}/{path}`)
			const url = `https://raw.githubusercontent.com/{source.repository}/{source.commit}/{path}`
			fs.writeStringToFile(file, run({ "curl", "--fail", "--silent", "--show-error", "--location", url }))
		end
	end
	return folder
end

const function build(): ()
	makeFolder(FOLDER)
	writeNamedSignal(`{FOLDER}/NamedSignal`, "Warn")
	writeNamedSignal(`{FOLDER}/NamedSignalFull`, "Full")

	const modules: { [string]: any } = {
		["$className"] = "Folder",
		NamedSignal = { ["$path"] = "libraries/NamedSignal" },
		NamedSignalFull = { ["$path"] = "libraries/NamedSignalFull" },
	}
	for _, library in LIBRARIES do
		modules[library.id] = {
			-- Relative to the project file
			["$path"] = `../../{getSource(library)}`,
			["$attributes"] = if library.only then { Only = library.only } else nil,
		}
	end

	const project: any = {
		name = "NamedSignal library benchmark",
		tree = {
			["$className"] = "DataModel",
			Workspace = { ["$properties"] = { SignalBehavior = "Immediate" } },
			-- Without a baseplate, characters would keep falling into the void and respawning when started with Play
			Players = { ["$properties"] = { CharacterAutoLoads = false } },
			ServerStorage = { Libraries = modules },
			ServerScriptService = { Compare = { ["$path"] = "../roblox/compare.server.luau" } },
		},
	}
	fs.writeStringToFile(PROJECT_FILE, json.serialize(project))
	run({ "rojo", "build", PROJECT_FILE, "--output", PLACE_FILE })
	print(`built {PLACE_FILE}. Open it in Roblox Studio and press Run (F8)`)
end

const function readResults(file: string): any
	const data = json.deserialize(fs.readFileToString(file)) :: any
	if type(data) ~= "table" or type(data.results) ~= "table" or type(data.failures) ~= "table" then
		fail(`{file} doesn't hold benchmark results`)
	end
	return data
end

--- Returns whether a library was run in a scenario but couldn't do it
const function hasFailed(data: any, scenario: string, id: string): boolean
	const failed = data.failures[scenario]
	return failed ~= nil and table.find(failed, id) ~= nil
end

const function median(values: { number }): number
	table.sort(values)
	const middle = #values // 2
	return if #values % 2 == 1 then values[middle + 1] else (values[middle] + values[middle + 1]) / 2
end

--[[
	Merges other runs into `data`, keeping the lowest time of each measurement. Scenarios in `data.differences` report the
	difference of two times, which noise can also lower, so those get the median instead.
]]
const function mergeResults(data: any, others: { any }): ()
	const different = "the files hold results of different benchmarks"
	-- Objects from @std/json also have a marker with a key that isn't a string
	for scenario, byLibrary in data.results do
		if type(scenario) ~= "string" then continue end
		for id, times in byLibrary do
			if type(id) ~= "string" then continue end
			const runs = { times }
			for _, other in others do
				const otherTimes = other.results[scenario] and other.results[scenario][id]
				if not otherTimes or #otherTimes ~= #times then fail(different) end
				table.insert(runs, otherTimes)
			end
			for i in times do
				const values: { number } = {}
				for _, run in runs do
					table.insert(values, run[i])
				end
				times[i] = if table.find(data.differences, scenario)
					then median(values)
					else math.min(table.unpack(values))
			end
		end
	end
	for scenario, failed in data.failures do
		if type(scenario) ~= "string" then continue end
		for _, other in others do
			const otherFailed = other.failures[scenario]
			if not otherFailed or table.concat(otherFailed, " ") ~= table.concat(failed, " ") then fail(different) end
		end
	end
end

const function import(files: { string }): ()
	const data = readResults(files[1])
	const others: { any } = {}
	for i = 2, #files do
		table.insert(others, readResults(files[i]))
	end
	mergeResults(data, others)
	data.runs = #files

	const version: string = manifest.version
	const isReleased = process.run({ "git", "diff", "--quiet", `v{version}`, "--", "src" }).ok
	const url = "https://github.com/averlyst/NamedSignal"
	const libraries: { any } = {
		{
			id = "NamedSignal",
			name = "NamedSignal",
			version = if isReleased then version else `unreleased, after {version}`,
			url = url,
		},
		{ id = "NamedSignalFull", name = "NamedSignal (Studio mode)", version = 'ERROR_INFO_MODE "Full"', url = url },
		{
			id = "BindableEvent",
			name = "BindableEvent",
			version = "engine",
			url = "https://create.roblox.com/docs/reference/engine/classes/BindableEvent",
		},
	}
	for _, library in LIBRARIES do
		table.insert(libraries, {
			id = library.id,
			name = library.name,
			version = library.version,
			url = library.url,
			only = library.only,
		})
	end
	for _, library in libraries do
		for scenario, byLibrary in data.results do
			if type(scenario) ~= "string" or byLibrary[library.id] then continue end
			if library.only and library.only ~= scenario then continue end
			if not hasFailed(data, scenario, library.id) then fail(`no {scenario} results for {library.id}`) end
		end
	end

	data.libraries = libraries
	makeFolder("docs/src/data")
	fs.writeStringToFile(DATA_FILE, json.serialize(data, true) .. "\n")
	print(`wrote {DATA_FILE}`)
end

-- Main --

if not fs.exists("src/init.luau") then fail("run this from the repository root") end
const command = select(2, ...)
const files = { select(3, ...) }
if command == nil then
	build()
elseif command == "import" and #files > 0 then
	import(files)
else
	fail("usage: lute run bench/libraries.luau [import <files...>]")
end
