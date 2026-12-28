--[[
	-- NamedSignal --
	
	v2.4.0

	A signal implementation for Luau, with a nice balance of ergonomics, performance, and features.
	Most notably, you can use function types to get named parameters!

	Comprehensive documentation and additional info is available at:
		https://docs.averlyst.dev/NamedSignal

	This software is licensed under the MIT License:
		https://github.com/averlyst/NamedSignal/blob/main/LICENSE
]]

--!strict
--!optimize 2

-- Configuration --
--[[
	> [!WARNING] No Stability Guarantee
	> Flags are unstable and subject to change or removal.
	> They are set to the recommended values by default, only change these if you know what you're doing.
]]

--[[
	Controls the quality of error information provided in the output in exchange for performance.
	- "Auto" uses "Full" in Roblox Studio, and "Warn" in production.
	- "Full" uses task.spawn when available, providing the full error traceback with jump-to functionality, at the cost of worse performance.
	- "Warn" uses coroutine.resume but outputs the error message with a simplified traceback. Better performance than "Full".
	- "None" uses coroutine.resume but provides no error information. Best performance but not recommended for typical use.
	"Auto" is the recommended default.

	This only affects listener dispatch. Threads resumed by Wait/WaitNow always use task.spawn when available.
]]
const ERROR_INFO_MODE: "Auto" | "Full" | "Warn" | "None" = "Auto"

-- Imports --
-- NOTE: Not every package manager accounts for imported types/aliases when re-exporting.
-- This only occurs here on `Types.DefaultSignature`, replace usage of it in type exports with `(...any) -> ()`.
const Types = require("@self/Types")

-- Deferred Mutation Helpers --

--[[
	Queues a mutation at the last mutation level, or creates a new one if one does not exist.
]]
const function enqueueMutation(mutationList: { { Types.SignalMutation } }, mutation: Types.SignalMutation): ()
	const levels = #mutationList
	const lastMutations = mutationList[levels]

	if lastMutations then
		table.insert(lastMutations, mutation) -- add mutation to existing last level
	else
		mutationList[1] = { mutation }
	end
end

--[[
	Queues a mutation and starts a new mutation level.
]]
const function enqueueMutationLevel(mutationList: { { Types.SignalMutation } }, mutation: Types.SignalMutation): ()
	const levels = #mutationList
	const lastMutations = mutationList[levels]

	if lastMutations then
		table.insert(lastMutations, mutation) -- add mutation to existing last level
		mutationList[levels + 1] = {}
	else
		mutationList[1] = { mutation }
		mutationList[2] = {} -- new level
	end
end

-- Thread Logic --

const function isThreadResumable(co: thread): boolean
	return coroutine.status(co) == "suspended"
end

--[[
	A dispatcher thread and the connection it's currently calling, kept together for the lifetime of the thread so that
	firing doesn't need to allocate shared state.

	`connection` is false when the thread is idle, or when a listener yielded and the firing thread took over the rest of
	the dispatch.

	`outer` is the dispatcher that was running when this one started, see `activeDispatcher`.

	Both are false rather than nil when unset, because writing to a nil field is slower.
]]
type Dispatcher = {
	connection: InternalConnection | false,
	outer: Dispatcher | false,
	thread: thread,
}

-- The innermost dispatcher that is calling a listener right now, across all signals
local activeDispatcher: Dispatcher | false = false

local dispatcherL1: Dispatcher?
const dispatcherL2: { Dispatcher? } = {}
local dispatcherL2N = 0

--[[
	Finds the connection to call after one that is no longer in the list.

	The list is always sorted by `_order`, as connections are only ever linked at the end, and a disconnected connection
	keeps its last `_order`. That makes this independent of what listeners did to the list. `_next` is just a shortcut to
	a nearby place to start from.
]]
const function findNextConnection(connection: InternalConnection, signal: InternalSignal): InternalConnection?
	const order = connection._order

	-- The pointers of disconnected connections are no longer updated, but they always lead to later connections
	local nxt = connection._next
	while nxt and not nxt.Connected do
		nxt = nxt._next
	end

	nxt = nxt or signal._tail
	if not nxt or nxt._order <= order then return nil end

	-- Go back to the earliest connection that is still after the given one
	local prv = nxt._prev
	while prv and prv._order > order do
		nxt = prv
		prv = prv._prev
	end

	-- A listener that moved its own connection isn't called again right after itself, as it would never end
	if nxt == connection._movedTo then
		nxt = nxt._next
	end

	return nxt :: InternalConnection?
end

--[[
	Returns the connection to call after the given one, which must have already been called.

	Reading `_next` only after the call means that connections changed by the listener are always accounted for.
]]
const function getNextConnection(connection: InternalConnection, signal: InternalSignal): InternalConnection?
	-- NOTE: This is inlined into the dispatch loop, where returning early instead would cost an extra jump per listener.
	local nxt = connection._next
	if not connection.Connected then
		nxt = findNextConnection(connection :: InternalConnection, signal)
	end

	return nxt :: InternalConnection?
end

--[[
	Leaves a stand-in at the position of a disconnected connection for every dispatch that is currently calling it.
	Has to be called before moving or clearing the connection, as those dispatches would lose their place.
]]
const function preservePosition(connection: InternalConnection): ()
	local dispatcher = activeDispatcher
	while dispatcher do
		if dispatcher.connection == connection then
			dispatcher.connection = {
				Connected = false,
				_order = connection._order,
				_movedTo = connection,
			} :: any
		end
		dispatcher = dispatcher.outer
	end
end

const function cacheDispatcher(dispatcher: Dispatcher): ()
	if not dispatcherL1 then
		dispatcherL1 = dispatcher
	else
		dispatcherL2N += 1
		dispatcherL2[dispatcherL2N] = dispatcher
	end
end

--[[
	Removes a dispatcher from the cache if present.
]]
const function uncacheDispatcher(dispatcher: Dispatcher): ()
	if dispatcherL1 == dispatcher then
		dispatcherL1 = nil
		return
	end

	const index = table.find(dispatcherL2, dispatcher)
	if index then -- Swap-remove, the pool is unordered
		const last = dispatcherL2N
		dispatcherL2[index] = dispatcherL2[last]
		dispatcherL2[last] = nil
		dispatcherL2N -= 1
	end
end

--[[
	Runs a single listener cycle on the current thread, then caches its dispatcher.
]]
const function runListenerCycle(dispatcher: Dispatcher, signal: InternalSignal, ...: unknown): ()
	local connection = dispatcher.connection
	-- Only a fire sets the connection. Without one, something else resumed the thread while it was idle, such as an engine
	-- method finishing after the listener that called it. Ignore it, as the dispatcher would be cached twice.
	if not connection then return end

	while connection do
		connection.Callback(...)

		-- Read it back, as it's a stand-in if the connection was moved (see preservePosition).
		-- False if the listener yielded, and the firing thread has already taken over the remaining connections.
		connection = dispatcher.connection
		if not connection then break end

		connection = getNextConnection(connection :: InternalConnection, signal) or false
		dispatcher.connection = connection :: InternalConnection | false
	end

	cacheDispatcher(dispatcher)
end

--[[
	Indefinitely looping function body of dispatcher coroutines.
]]
const function dispatcherBody(dispatcher: Dispatcher): ()
	while true do
		runListenerCycle(dispatcher, coroutine.yield())
	end
end

--[[
	Creates a dispatcher with a suspended coroutine of `dispatcherBody`, and returns it.
]]
const function spawnDispatcher(): Dispatcher
	const thread = coroutine.create(dispatcherBody)
	const dispatcher: Dispatcher = { connection = false, outer = false, thread = thread }

	-- Resume it immediately with its dispatcher as the only argument
	coroutine.resume(thread, dispatcher)

	-- Eagerly remove the dispatcher from the cache if its thread dies while idle, so it can't be picked while dead. It can
	-- be closed externally, or get an error from an engine method that fails after the listener that called it finished.
	coroutine.finally(thread, function(_status: string): ()
		uncacheDispatcher(dispatcher)
	end)

	return dispatcher
end

--[[
	Returns a dispatcher, grabbing from cache or creating a new one.
	Set its connection to the first one to call, then resume its thread with the Signal and fire arguments.
]]
const function getDispatcher(): Dispatcher
	local dispatcher = dispatcherL1
	if dispatcher then
		dispatcherL1 = nil
	elseif dispatcherL2N ~= 0 then
		dispatcher = dispatcherL2[dispatcherL2N]
		dispatcherL2[dispatcherL2N] = nil
		dispatcherL2N -= 1
	end

	-- NOTE:
	-- Threads can be closed externally, even with coroutine.finally we should still check if we can resume it, as the
	-- consumer can register a callback that runs before ours (they're called in LIFO order).
	if not dispatcher or not isThreadResumable(dispatcher.thread) then
		-- Wrap return in parentheses to make it clear to the compiler that it's a single value.
		return (spawnDispatcher())
	end

	return dispatcher
end

-- StyLua's chained if-expression layout is much harder to read
-- stylua: ignore
const resumeThread = task and (
	if ERROR_INFO_MODE == "Full"
		or ERROR_INFO_MODE == "Auto" and typeof(game) == "Instance" and game:GetService("RunService"):IsStudio()
		then task.spawn
		else nil -- Fallback to below
) or (
	if ERROR_INFO_MODE ~= "None" then
		(function(): ((thread, ...unknown) -> ()) -- "Auto" in production or "Warn" ERROR_INFO_MODE
			const log = warn or print -- Portability, the environment might not have warn.

			return function(co: thread, ...: unknown): ()
				const success, err = coroutine.resume(co, ...)
				if success then return end

				-- About as close as we can get to normal error semantics, just with some minor styling differences.
				-- Avoiding tostring conversions to get proper outputs of non-string error messages.
				log(
					"Error occurred during invocation:",
					if err ~= nil then err else "Error occurred, no output from Luau.",
					debug.traceback(co, "\nStack Begin") .. "Stack End"
				)
			end
		end)()
	else coroutine.resume
)

--[[
	Resumes threads awaiting a signal (<code>Wait</code>/<code>WaitNow</code>).
	These threads are owned by the caller rather than NamedSignal, so <code>task.spawn</code> is always used when
	available regardless of <code>ERROR_INFO_MODE</code>, falling back to <code>resumeThread</code> for portability.
]]
const resumeAwaitingThread = if task then task.spawn else resumeThread

-- Connection Class --
const Connection = {}
Connection.__index = Connection

--- The UDTF-managed <code>Connection</code> type. Use <code>GenericConnection</code> for self-recursive <code>Connection</code> types.
export type Connection<Signature = (...any) -> ()> = Types.Connection<Signature>

--- The pure generics <code>Connection</code> type.
export type GenericConnection<Params...> = Types.GenericConnection<Params...>

--- A <code>Connection</code> type that infers a signature from the given <code>RBXScriptSignal</code>.
export type WrapConnection<OtherSignal> = Types.WrapConnection<OtherSignal>

--[[
	LUAU FIXME:	
	Narrowed `InternalConnection`s and `InternalSignal`s (after `if x then`, `while x do`, or a field check such as
	`if connection.Connected`) are cast back to their type where they are passed or stored. Luau 0.750 (luau-lsp
	1.71.0) otherwise reports "Code is too complex to typecheck" on them. Remove the casts once Luau fixes it.
]]
type InternalConnection = Types.InternalConnection

-- Shared by all signals, only the order within a signal matters
local lastOrder = 0

--[[
	Returns the `_order` for a connection that is being linked, higher than any before it.
]]
const function nextOrder(): number
	const order = lastOrder + 1
	lastOrder = order
	return order
end

const function baseLinkConnection(connection: InternalConnection, signal: InternalSignal, tail: InternalConnection?): ()
	if tail then -- Link the connection to the tail connection if it exists
		tail._next = connection
		connection._prev = tail :: InternalConnection
	else -- Otherwise, this is the first connection, set signal head to this.
		signal._head = connection
		connection._prev = nil
	end

	connection._next = nil -- A reconnected connection still has its old pointers, which would form a cycle

	-- A connection that was linked before is being moved
	if connection._order ~= 0 and signal._firing then
		preservePosition(connection :: InternalConnection)
	end

	connection._order = nextOrder()
	signal._tail = connection
end

const function linkConnection(connection: InternalConnection, signal: InternalSignal): ()
	if connection.Connected then return end
	connection.Connected = true

	baseLinkConnection(connection :: InternalConnection, signal, signal._tail)
end

const function baseUnlinkConnection(prv: InternalConnection?, nxt: InternalConnection?, signal: InternalSignal): ()
	if prv then
		prv._next = nxt
	else -- This was the first link in the list, set head to next
		signal._head = nxt
	end
end

const function unlinkConnection(connection: InternalConnection, signal: InternalSignal): ()
	if not connection.Connected then return end
	connection.Connected = false

	-- Bridge gaps, set prev next to this one's next and vice versa.
	-- Do NOT clear pointers, as it can cause iterator invalidation.
	const prv, nxt = connection._prev, connection._next

	baseUnlinkConnection(prv, nxt, signal)

	if nxt then
		nxt._prev = prv
	else -- This was the last link in the list, set tail to previous
		signal._tail = prv
	end
end

function Connection.Disconnect(self: InternalConnection): ()
	const signal = self.Signal
	if signal._firing then
		enqueueMutation(signal._mutations, {
			f = unlinkConnection,
			c = self,
		})
	else
		unlinkConnection(self, signal :: InternalSignal)
	end
end

function Connection.DisconnectNow(self: InternalConnection): ()
	unlinkConnection(self, self.Signal :: InternalSignal)
end

function Connection.Reconnect(self: InternalConnection): ()
	const signal = self.Signal
	if signal._firing then
		enqueueMutation(signal._mutations, {
			f = linkConnection,
			c = self,
		})
	else
		linkConnection(self, signal :: InternalSignal)
	end
end

function Connection.ReconnectNow(self: InternalConnection): ()
	linkConnection(self, self.Signal :: InternalSignal)
end

const function clearConnection(connection: InternalConnection): ()
	preservePosition(connection)
	table.clear(connection)
end

const function destroyConnection(connection: InternalConnection): ()
	unlinkConnection(connection, connection.Signal :: InternalSignal)
	clearConnection(connection)
	setmetatable(connection, nil)
end

function Connection.Destroy(self: InternalConnection): ()
	const signal = self.Signal
	if signal._firing then
		enqueueMutation(signal._mutations, {
			f = destroyConnection,
			c = self,
		})
	else
		destroyConnection(self)
	end
end

function Connection.DestroyNow(self: InternalConnection): ()
	const signal = self.Signal
	if signal._firing then
		unlinkConnection(self, signal :: InternalSignal)

		-- Clear the table only after dispatch, so that running listeners can still read its fields.
		enqueueMutation(signal._mutations, {
			f = clearConnection,
			c = self,
		})

		setmetatable(self, nil)
	else
		destroyConnection(self, signal)
	end
end

table.freeze(Connection)

-- Signal Class --
const Signal = {}
Signal.__index = Signal

--- The UDTF-managed <code>Signal</code> type. Use <code>GenericSignal</code> for self-recursive <code>Signal</code> types.
export type Signal<Signature = (...any) -> ()> = Types.Signal<Signature>

--- The pure generics <code>Signal</code> type.
export type GenericSignal<Params...> = Types.GenericSignal<Params...>

--- A <code>Signal</code> type that infers a signature from the given <code>RBXScriptSignal</code>.
export type WrapSignal<OtherSignal> = Types.WrapSignal<OtherSignal>

type InternalSignal = Types.InternalSignal

function Signal.GetConnections(self: InternalSignal): { Connection }
	const connectionList: { InternalConnection } = {}
	local connection = self._head
	while connection do
		table.insert(connectionList :: { any }, connection)
		-- We don't need to account for disconnected connections as we don't dispatch any listeners here.
		connection = connection._next
	end

	return connectionList :: { Connection }
end

const function cancelAllMutations(self: InternalSignal): ()
	if not self._firing then return end

	const mutations = self._mutations

	-- Make sure to clear the first level if one exists, so any active process gets cancelled.
	const firstLevel = mutations[1]
	if firstLevel then
		table.clear(firstLevel)
	end

	table.clear(mutations)
end

Signal.CancelAllMutations = cancelAllMutations

const function disconnectAll(signal: InternalSignal): ()
	local connection = signal._head
	while connection do
		connection.Connected = false
		connection = connection._next -- Iterate
	end

	signal._head = nil
	signal._tail = nil
end

function Signal.DisconnectAll(self: InternalSignal): ()
	if self._firing then
		enqueueMutation(self._mutations, {
			f = disconnectAll,
			c = nil,
		})
	else
		disconnectAll(self)
	end
end

Signal.DisconnectAllNow = disconnectAll

const function destroySignal(signal: InternalSignal): ()
	const wrapConnection = signal._wrapConnection
	if wrapConnection then
		wrapConnection:Disconnect()
	end

	cancelAllMutations(signal)
	disconnectAll(signal)

	table.clear(signal)
	setmetatable(signal, nil)
end

function Signal.Destroy(self: InternalSignal): ()
	if self._firing then
		enqueueMutation(self._mutations, {
			f = destroySignal,
			c = nil,
		})
	else
		destroySignal(self)
	end
end

Signal.DestroyNow = destroySignal

--[[
	Returns a new unlinked Connection, used for deferred connections that are scheduled to connect at a later time.
]]
const function newUnlinkedConnection(signal: InternalSignal, func: (...unknown) -> ()): InternalConnection
	return setmetatable({
		Connected = false,
		Callback = func,
		Signal = signal,
		_order = 0,
		_prev = nil, -- Reserves the fields, so that linking it doesn't resize the table
		_next = nil,
	}, Connection) :: any
end

const function newLinkedConnection(signal: InternalSignal, func: (...unknown) -> ()): InternalConnection
	const tail = signal._tail
	const connection: InternalConnection = setmetatable({
		Connected = true,
		Callback = func,
		Signal = signal,
		_order = nextOrder(),
		_prev = tail,
		_next = nil, -- Reserves the field, so that linking the next connection doesn't resize the table
	}, Connection) :: any

	if tail then
		tail._next = connection
	else
		signal._head = connection
	end

	signal._tail = connection

	return connection
end

--[[
	Connects the given function to the <code>Signal</code> and returns a <code>Connection</code> that represents it.
	Depending on the signal's fire state, returns a queued unlinked connection, or an immediately linked connection.
]]
const function signalConnect(signal: InternalSignal, func: (...unknown) -> ()): InternalConnection
	if signal._firing then
		const unlinked = newUnlinkedConnection(signal, func)
		enqueueMutation(signal._mutations, {
			f = linkConnection,
			c = unlinked,
		})

		return unlinked
	else
		return newLinkedConnection(signal, func)
	end
end

Signal.Connect = signalConnect
Signal.ConnectNow = newLinkedConnection

const function signalOnce(signal: InternalSignal, func: (...unknown) -> ()): InternalConnection
	local connection: InternalConnection
	connection = signalConnect(signal, function(...: unknown): ()
		-- Even though this is not the immediate-mode method, we still unlink immediately, as the disconnection
		-- happens during dispatch-time (it's effectively equivalent to DisconnectNow).
		unlinkConnection(connection :: InternalConnection, signal)
		func(...)
	end)

	return connection
end

const function signalOnceNow(signal: InternalSignal, func: (...unknown) -> ()): InternalConnection
	local connection: InternalConnection
	connection = newLinkedConnection(signal, function(...: unknown): ()
		unlinkConnection(connection :: InternalConnection, signal)
		func(...)
	end)

	return connection
end

Signal.Once = signalOnce
Signal.OnceNow = signalOnceNow

--[[
	Unlinks the connection of a waiting thread after it resumes, and returns the arguments it was resumed with.
]]
const function finishAwait<T...>(connection: InternalConnection, signal: InternalSignal, ...: T...): T...
	-- NOTE:
	-- If the waiting thread is closed, its connection stays linked until the next fire, which unlinks it and skips the
	-- dead thread. coroutine.finally can't clean this up eagerly, as it would register on the caller's thread: callbacks
	-- can't be removed (they'd pile up on threads calling Wait multiple times), and a coroutine.wrap'ped thread with one
	-- errors when it finishes.
	unlinkConnection(connection, signal) -- Attempt unlink after resuming to account for external resumption
	return ...
end

function Signal.Wait(self: InternalSignal): ...unknown
	const thisThread = coroutine.running()
	local connection: InternalConnection
	connection = signalConnect(self, function(...: unknown): ()
		unlinkConnection(connection :: InternalConnection, self)

		-- Check that the thread is resumable to avoid nuisance errors.
		if isThreadResumable(thisThread) then
			resumeAwaitingThread(thisThread, ...)
		end
	end)

	return finishAwait(connection, self, coroutine.yield())
end

function Signal.WaitNow(self: InternalSignal): ...unknown
	const thisThread = coroutine.running()
	local connection: InternalConnection
	connection = newLinkedConnection(self, function(...: unknown): ()
		unlinkConnection(connection :: InternalConnection, self)

		if isThreadResumable(thisThread) then
			resumeAwaitingThread(thisThread, ...)
		end
	end)

	return finishAwait(connection, self, coroutine.yield())
end

--[[
	Calls all currently connected functions and processes first-level mutations.
]]
const function processDispatch(signal: InternalSignal, mutationList: { { Types.SignalMutation } }, ...: unknown): ()
	-- Dispatcher with minimized thread resumption, multiple listeners are dispatched within a thread until one yields.
	-- NOTE: Don't return early without a head, a re-entrant fire still has to process the mutations queued after it.
	local connection = signal._head
	while connection do
		const dispatcher = getDispatcher()
		dispatcher.connection = connection :: InternalConnection
		const outer = activeDispatcher
		dispatcher.outer = outer
		activeDispatcher = dispatcher
		resumeThread(dispatcher.thread, signal, ...)
		activeDispatcher = outer

		-- Only still set if the listener yielded or errored. Clear it to take over the remaining connections, so that a
		-- yielded thread doesn't call them again once it resumes.
		const stopped = dispatcher.connection
		if not stopped then break end

		dispatcher.connection = false
		connection = getNextConnection(stopped :: InternalConnection, signal)
	end

	-- Apply first-level mutations.
	-- While table.remove would return the firstMutations array if it exists, the majority of use cases will see no
	-- mutations, so it would generally be more performant to index first, then call table.remove.
	const firstMutations = mutationList[1]
	if not firstMutations then return end

	table.remove(mutationList, 1)

	for _, mutation in firstMutations do
		const func = mutation.f
		if not func then
			local _: typeof(assert(mutation.f == nil))
			-- The function is only undefined for re-entrant firing.
			-- As re-entrant firing creates a new mutation level, no more mutations will be on this level.
			processDispatch(signal, mutationList, table.unpack(mutation, 1, mutation.n))
			return
		end

		local _: typeof(assert(mutation.f))
		const conn = mutation.c
		if conn then
			(func :: any)(conn, signal)
		else
			(func :: any)(signal)
		end
	end
end

function Signal.Fire(self: InternalSignal, ...: unknown): ()
	if self._firing then
		enqueueMutationLevel(self._mutations, table.pack(...) :: any)
	elseif self._head then
		self._firing = true
		processDispatch(self :: InternalSignal, self._mutations, ...)

		-- Only the first non-reentrant fire is not queued, and as it's "blocking" we can safely clear _firing
		-- since all other operations will have completed during invocation.
		-- Already cleared if the signal was destroyed, avoid adding the field back.
		if self._firing then
			self._firing = false
		end
	end
end

function Signal.FireNow(self: InternalSignal, ...: unknown): ()
	if not self._head then return end

	const isOutermost = not self._firing
	self._firing = true
	processDispatch(self :: InternalSignal, self._mutations, ...)

	-- FireNow skips re-entrancy, and as such can return before the invocation it was called from completes.
	-- Only the outermost fire can reset the flag.
	if isOutermost and self._firing then
		self._firing = false
	end
end

table.freeze(Signal)

-- Interface --
const NamedSignal = {}

type function unknownFallback(ty: type, fallback: type): type
	return if ty.tag == "unknown" then fallback else ty
end

--[[
	Returns a new <code>Signal</code>.
]]
function NamedSignal.new<Signature>(): Signal<unknownFallback<Signature, Types.DefaultSignature>>
	return setmetatable({
		_mutations = {},
		_firing = false, -- Not nil, as missing fields go through the slower __index lookup
	}, Signal) :: any
end

--[[
	Returns a new <code>Signal</code> that fires when the given <code>RBXScriptSignal</code> fires.
]]
function NamedSignal.wrap<OtherSignal>(otherSignal: OtherSignal & RBXScriptSignal): WrapSignal<OtherSignal>
	const signal: InternalSignal = setmetatable({
		_mutations = {},
		_firing = false, -- Not nil, as missing fields go through the slower __index lookup
	}, Signal) :: any

	signal._wrapConnection = otherSignal:Connect(function(...: unknown): ()
		signal:Fire(...)
	end)

	return signal :: any
end

return table.freeze(NamedSignal)
