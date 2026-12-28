--[[
	A signal with NamedSignal's deferred semantics, written to be obviously correct rather than fast: connections are an
	array, a fire walks a copy of it with one new thread per listener, and everything a listener changes goes into one
	first-in, first-out queue that runs after the fire.

	tests/random.test.luau runs the same programs on this and on NamedSignal. It has none of the `Now` methods.
]]

type Listener = (...any) -> ()

const Connection = {}
Connection.__index = Connection

const ReferenceSignal = {}
ReferenceSignal.__index = ReferenceSignal

type ConnectionData = { Connected: boolean, Callback: Listener, Signal: SignalData }
type SignalData = { connections: { any }, queue: { () -> () }, firing: boolean }

const function link(connection: ConnectionData): ()
	if connection.Connected then return end
	connection.Connected = true
	table.insert(connection.Signal.connections, connection)
end

const function unlink(connection: ConnectionData): ()
	if not connection.Connected then return end
	connection.Connected = false
	const connections = connection.Signal.connections
	table.remove(connections, table.find(connections, connection) :: number)
end

--- Runs `mutation` now, or after the current fire
const function mutate(signal: SignalData, mutation: () -> ()): ()
	if signal.firing then
		table.insert(signal.queue, mutation)
	else
		mutation()
	end
end

const function dispatch(signal: SignalData, ...: any): ()
	for _, connection in table.clone(signal.connections) do
		coroutine.wrap(connection.Callback)(...)
	end
end

function Connection.Disconnect(self: ConnectionData): ()
	mutate(self.Signal, function()
		unlink(self)
	end)
end

function Connection.Reconnect(self: ConnectionData): ()
	mutate(self.Signal, function()
		link(self)
	end)
end

function ReferenceSignal.new(): any
	return setmetatable({ connections = {}, queue = {}, firing = false }, ReferenceSignal)
end

function ReferenceSignal.Connect(self: SignalData, callback: Listener): any
	const connection = setmetatable({ Connected = false, Callback = callback, Signal = self }, Connection)
	mutate(self, function()
		link(connection :: any)
	end)
	return connection
end

function ReferenceSignal.Once(self: SignalData, callback: Listener): any
	local connection: any
	connection = ReferenceSignal.Connect(self, function(...: any)
		unlink(connection)
		callback(...)
	end)
	return connection
end

function ReferenceSignal.Wait(self: SignalData): ...any
	const thread = coroutine.running()
	ReferenceSignal.Once(self, function(...: any)
		coroutine.resume(thread, ...)
	end)
	return coroutine.yield()
end

function ReferenceSignal.DisconnectAll(self: SignalData): ()
	mutate(self, function()
		for _, connection in self.connections do
			connection.Connected = false
		end
		table.clear(self.connections)
	end)
end

function ReferenceSignal.CancelAllMutations(self: SignalData): ()
	table.clear(self.queue)
end

function ReferenceSignal.GetConnections(self: SignalData): { any }
	return table.clone(self.connections)
end

function ReferenceSignal.Fire(self: SignalData, ...: any): ()
	if self.firing then
		const args = table.pack(...)
		table.insert(self.queue, function()
			dispatch(self, table.unpack(args, 1, args.n))
		end)
		return
	end

	self.firing = true
	dispatch(self, ...)
	while #self.queue > 0 do
		const mutation = table.remove(self.queue, 1) :: () -> ()
		mutation()
	end
	self.firing = false
end

return table.freeze({ new = ReferenceSignal.new })
