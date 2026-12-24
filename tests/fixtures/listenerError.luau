-- Fires a signal with listeners that error, twice. Run by tests/threads.test.luau, which checks what it prints.

const Signal = require("../../src")

const log: { string } = {}
const signal = Signal.new()

signal:Connect(function()
	table.insert(log, "A")
	error("string error")
end)

signal:Connect(function()
	table.insert(log, "B")
	error(setmetatable({}, {
		__tostring = function()
			return "table error"
		end,
	}) :: any)
end)

signal:Connect(function()
	table.insert(log, "C")
end)

signal:Fire()
signal:Fire()
print(`[{table.concat(log, " ")}]`)
