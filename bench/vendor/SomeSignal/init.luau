--!optimize 2
--!nonstrict

--[[
	BSD Zero Clause License

	Copyright (c) 2026 6inch9inch

	Permission to use, copy, modify, and/or distribute this software for any
	purpose with or without fee is hereby granted.
	 
	THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH
	REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY
	AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT,
	INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM
	LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR
	OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR
	PERFORMANCE OF THIS SOFTWARE.
]]--

-- SomeSignal, some... mutation queue based signal with opt-in priority insertion
-- made by a bored person
-- Current version of this module is 3.0.2

--[[
	Note from creator:
	This does work on both new and old type solver, although beware that on old solver
	the self argument for signal methods / signal value in connection is `any`
	Also, thanks MaddestCat for helping with this along the way
]]--

type callType = "Sync" | "Async"
type priorityInsert = "NormalInsert" | "DefaultPriority" | number

export type SignalConnection<A... = ...any> = {
	_nextLink: SignalConnection<A...>?,
	_previousLink: SignalConnection<A...>?,
	_callback: (A...) -> (),
	_fromSignal: SignalObject<A...>,

	_thread: thread?,
	_isLinked: boolean,
	_queuedPriority: number?,

	Connected: boolean,
	Priority: number,
	-- METHODS
	Disconnect: typeof(
		--[[
			Immediate for queued connections, even if signal is firing.
			Queued as a mutation for connected connections when signal is firing.
			Ignored if <em>DiscardAllMutations</em> was called.
		]]--
		function(self: SignalConnection<A...>)
		end
	),
	DisconnectNow: typeof(
		--[[
			Mutation which bypasses mutation queue
			Ignored if <em>DiscardAllMutations</em> was called.
		]]--
		function(self: SignalConnection<A...>)
		end
	),

	Reconnect: typeof(
		--[[
			Queues a disconnected connection for reconnection as a mutation if signal is firing.
			Ignored if <em>DiscardAllMutations</em> was called.
		]]--
		function(self: SignalConnection<A...>, priorityInsert: priorityInsert?)
		end
	),
	ReconnectNow: typeof(
		--[[
			Reconnects a disconnected connection.
			Mutation which bypasses mutation queue.
			<strong>priorityInsert</strong> of this method is "NormalInsert"
			Ignored if <em>DiscardAllMutations</em> was called.
		]]--
		function(self: SignalConnection<A...>)
		end
	),

	ChangePriority: typeof(
		--[[
			Immediate for queued connections, even if signal is firing.
			Queued as a mutation for connected connections when signal is firing.
			Ignored if <em>DiscardAllMutations</em> was called.
		]]--
		function(self: SignalConnection<A...>, type: priorityInsert)
		end
	)
}

export type SignalObject<A... = ...any> = {
	_headConnection: SignalConnection<A...>?,
	_tailConnection: SignalConnection<A...>?,

	_callType: callType,
	-- METHODS
	Connect: typeof(
		--[[
			Queued as a mutation if signal is firing.
			Returns disconnected if <em>DiscardAllMutations</em> was called.
		]]--
		function(
			self: SignalObject<A...>,
			callback: (A...) -> (),
			priorityInsert: priorityInsert?
		): SignalConnection<A...>
			return {}:: any
		end
	),
	ConnectNow: typeof(
		--[[
			Mutation which bypasses mutation queue
			<strong>priorityInsert</strong> of this method is "NormalInsert".
			Returns disconnected if <em>DiscardAllMutations</em> was called.
		]]--
		function(self: SignalObject<A...>, callback: (A...) -> ()): SignalConnection<A...>
			return {}:: any
		end
	),

	Once: typeof(
		--[[
			A one-use connection.
			Queued as a mutation if signal is firing.
			Returns disconnected if <em>DiscardAllMutations</em> was called.
		]]--
		function(
			self: SignalObject<A...>,
			callback: (A...) -> (),
			priorityInsert: priorityInsert?
		): SignalConnection<A...>
			return {}:: any
		end
	),
	OnceNow: typeof(
		--[[
			A one-use connection.
			Mutation which bypasses mutation queue.
			<strong>priorityInsert</strong> of this method is "NormalInsert".
			Returns disconnected if <em>DiscardAllMutations</em> was called.
		]]--
		function(self: SignalObject<A...>, callback: (A...) -> ()): SignalConnection<A...>
			return {}:: any
		end
	),

	Wait: typeof(
		--[[
			Creates a one-time connection to the signal and yields the thread until it's resumed with provided parameters.
			Queued as a mutation if signal is firing.
			If connection gets disconnected/discarded, it resumes the thread no parameters.
			If timeout is specified and gets exceeded, it resumes the thread no parameters.
			Resumes the thread with nothing if <em>DiscardAllMutations</em> was called.
		]]--
		function(self: SignalObject<A...>, timeout: number?, priorityInsert: priorityInsert?): A...
			return coroutine.yield()
		end
	),

	Fire: typeof(
		--[[
			When calling this function while signal is firing is counted as <strong>Re-entrant fire.</strong>
			<strong>Re-entrant fire</strong> is queued and yielded until current fire is done firing.
		]]--
		function(self: SignalObject<A...>, ...: A...): ()
		end
	),
	FireNow: typeof(
		--[[
			Fire which doesn't respect if signal is firing.
			Runs on it's own seperate mutation queue for mutation safety.
			Preferably use <strong>Fire</strong> or <strong>FireAsync</strong> if trying to use FireNow on firing signal. 
		]]--
		function(self: SignalObject<A...>, ...: A...): ()

		end
	),
	FireAsync: typeof(
		--[[
			When calling this function while signal is firing is counted as <strong>Re-entrant fire.</strong>
			<strong>Re-entrant fire</strong> is queued and will resume after current fire is done firing.
		]]--
		function(self: SignalObject<A...>, ...: A...): ()
		end
	),

	DisconnectConnected: typeof(
		--[[
			Disconnects connections which are currently connected at the end of fire if signal is firing.
			Ignored if <em>DiscardAllMutations</em> was called.
		]]--
		function(self: SignalObject<A...>): ()
		end
	),
	DisconnectConnectedNow: typeof(
		--[[
			Disconnects connections which are currently connected.
			Mutation which bypasses mutation queue
			Ignored if <em>DiscardAllMutations</em> was called.
		]]--
		function(self: SignalObject<A...>): ()
		end
	),

	DisconnectQueued: typeof(
		--[[
			Disconnects connections which are currently in mutation queue at the end of fire if signal is firing.
			Ignored if <em>DiscardAllMutations</em> was called.
		]]--
		function(self: SignalObject<A...>): ()
		end
	),
	DisconnectQueuedNow: typeof(
		--[[
			Disconnects connections which are currently in mutation queue.
			Mutation which bypasses mutation queue
			Ignored if <em>DiscardAllMutations</em> was called.
		]]--
		function(self: SignalObject<A...>): ()
		end
	),

	DiscardCurrentMutations: (self: SignalObject<A...>) -> (),
	DiscardAllMutations: typeof(
		--[[
			Blocks any mutation and discards remaining ones at the end of fire if signal is firing.
		]]--
		function(self: SignalObject<A...>): ()
		end
	),

	DiscardQueuedFires: typeof(
		--[[
			Resumes all threads before clearing queue.
		]]--
		function(self: SignalObject<A...>): ()
		end
	),
}

type mutationQueueRecord = {
	connection: SignalConnection,
	func: (self: SignalConnection, signal: SignalObject) -> ()
}

-- THREAD RE-USE FEATURE

local localThread: thread?
local threadCache: {thread} = {}

local function callAndCacheThread(callback: (...any) -> (), thread: thread, ...)
	callback(...)

	if localThread then
		table.insert(threadCache, thread)
	else
		localThread = thread
	end
end

local function loopedCallAndCacheThread(...)
	callAndCacheThread(...)
	while true do
		callAndCacheThread(coroutine.yield())
	end
end

localThread = coroutine.create(loopedCallAndCacheThread)

local function getThread(): thread
	local thread = localThread
	if thread then
		localThread = nil
	else
		local len = #threadCache
		thread = threadCache[len]
		threadCache[len] = nil
	end

	if thread and coroutine.status(thread) == "suspended" then
		return thread
	else
		return coroutine.create(loopedCallAndCacheThread)
	end
end

-- SHARED SIGNAL STATES

local mutationQueue: {mutationQueueRecord} = {}
local firingIndex: number, firingQueue: {thread} = 0, {}
local signalMutationState: {[SignalObject]: string} = {}

-- Fixed edge case of fire ending early because first and only connection disconnected before new connection
local dispatchedConnection: SignalConnection? = nil
local isSignalFiring = false
local shouldDiscardMutations = false

local _DEFAULT_PRIORITY = 0
local _DEFAULT_PRIORITY_INSERT: priorityInsert = "NormalInsert"

local _DISCARD_CURRENT = "Current"
local _DISCARD_QUEUED = "Queued"
local _DISCARD_ALL = "All"

-- SIGNAL CONNECTION IMPLEMENTATION

-- head -> old (previous) -> current -> new (next) <- tail
-- in priority being that head has highest priority and tail has lowest

local function unlinkConnection(self: SignalConnection, signal: SignalObject)
	self.Connected = false
	self._isLinked = false
	local next = self._nextLink
	local previous = self._previousLink

	if previous then
		previous._nextLink = next
	else
		signal._headConnection = next
	end

	if next then
		next._previousLink = previous
	else
		signal._tailConnection = previous
	end
end

-- Helper to priorityLinkConnection
local function linkConnection(self: SignalConnection, signal: SignalObject)
	local tail = signal._tailConnection
	self._previousLink = tail

	if tail then
		tail._nextLink = self
	else
		signal._headConnection = self
	end
	signal._tailConnection = self
end

local function getPriority(signal: SignalObject, priorityInsert: priorityInsert)
	if priorityInsert == "NormalInsert" then
		local tail = signal._tailConnection
		return if tail then tail.Priority else _DEFAULT_PRIORITY
	elseif priorityInsert == "DefaultPriority" then
		return _DEFAULT_PRIORITY
	else
		return priorityInsert
	end
end

local function priorityLinkConnection(self: SignalConnection, signal: SignalObject)
	if self.Connected and self._isLinked then
		unlinkConnection(self, signal)
	end

	local thisPriority = self._queuedPriority or self.Priority
	self.Connected = true
	self._isLinked = true
	self.Priority = thisPriority
	self._queuedPriority = nil

	local tail = signal._tailConnection
	if tail == nil or thisPriority <= tail.Priority then
		linkConnection(self, signal)
		return
	end

	if thisPriority > _DEFAULT_PRIORITY then
		local node = signal._headConnection
		while node do
			if thisPriority > node.Priority then
				break
			end
			node = node._nextLink
		end

		if node then
			local prev = node._previousLink:: SignalConnection
			if prev == nil then
				signal._headConnection = self
			end
			self._previousLink = prev
			self._nextLink = node
			node._previousLink = self
		else
			linkConnection(self, signal)
		end
	else
		local node = signal._tailConnection
		while node do
			if thisPriority <= node.Priority then
				break
			end
			node = node._previousLink
		end

		if node then
			local next = node._nextLink:: SignalConnection
			if next == nil then
				signal._tailConnection = self
			end
			self._nextLink = next
			self._previousLink = node
			node._nextLink = self
		else
			local head = signal._headConnection:: SignalConnection
			signal._headConnection = self
			self._nextLink = head
			head._previousLink = self
		end
	end
end

local function DisconnectNow(self: SignalConnection)
	if not self.Connected or shouldDiscardMutations then
		return
	end
	if not self._isLinked then
		self.Connected = false
		return
	end
	unlinkConnection(self, self._fromSignal)
end

local function Disconnect(self: SignalConnection)
	if not self.Connected or shouldDiscardMutations then
		return
	end
	if not self._isLinked then
		self.Connected = false
		return
	elseif isSignalFiring then
		table.insert(mutationQueue, {
			connection = self,
			func = unlinkConnection
		})
		return
	end
	unlinkConnection(self, self._fromSignal)
end

local function ChangePriority(self: SignalConnection, type: priorityInsert)
	if not self.Connected or shouldDiscardMutations then
		return
	end

	local priority = getPriority(self._fromSignal, type)

	if isSignalFiring then
		if self._isLinked then
			self._queuedPriority = priority
			table.insert(mutationQueue, {
				connection = self,
				func = priorityLinkConnection
			})
		else
			self.Priority = priority
		end
		return
	elseif self._nextLink == nil and self._previousLink == nil then
		self.Priority = priority
		return
	end

	self.Priority = priority
	priorityLinkConnection(self, self._fromSignal)
end

local function Reconnect(self: SignalConnection, priorityInsert: priorityInsert?)
	if self.Connected or shouldDiscardMutations then
		return
	end

	local signal = self._fromSignal
	self.Priority = if priorityInsert
		then getPriority(signal, priorityInsert)
		else self.Priority

	if isSignalFiring then
		self.Connected = true
		table.insert(mutationQueue, {
			func = priorityLinkConnection,
			connection = self
		})
		return
	end
	priorityLinkConnection(self, signal)
end

local function ReconnectNow(self: SignalConnection)
	if self.Connected or shouldDiscardMutations then
		return
	end
	local signal = self._fromSignal
	local priority = getPriority(signal, "NormalInsert")
	self.Priority = priority
	priorityLinkConnection(self, signal)
end

local connectionMetatable = {
	__metatable = "Cannot access signal connection metatable",
	-- METHODS
	Disconnect = Disconnect,
	DisconnectNow = DisconnectNow,
	ChangePriority = ChangePriority,
	Reconnect = Reconnect,
	ReconnectNow = ReconnectNow
}
connectionMetatable.__index = connectionMetatable

-- SIGNAL OBJECT IMPLEMENTATION

local function Connect(self: SignalObject, callback: (...any) -> (), priorityInsert: priorityInsert?)
	local connectionData: SignalConnection = {
		_fromSignal = self,
		_callback = callback,
		_isLinked = false,
		Priority = getPriority(self, priorityInsert or _DEFAULT_PRIORITY_INSERT)
	} :: SignalConnection
	local connection: SignalConnection = setmetatable(connectionData, connectionMetatable) :: any

	if shouldDiscardMutations then
		connection.Connected = false
	elseif isSignalFiring then
		connection.Connected = true
		table.insert(mutationQueue, {
			connection = connection,
			func = priorityLinkConnection
		})
	else
		priorityLinkConnection(connection, self)
	end

	return connection
end

local function ConnectNow(self: SignalObject, callback: (...any) -> ())
	local connectionData: SignalConnection = {
		_fromSignal = self,
		_callback = callback,
		_isLinked = false,
		Priority = getPriority(self, "NormalInsert")
	} :: SignalConnection
	local connection: SignalConnection = setmetatable(connectionData, connectionMetatable) :: any

	if shouldDiscardMutations then
		connection.Connected = false
	else
		local head = self._headConnection
		priorityLinkConnection(connection, self)

		-- This would cause fire to end early
		if dispatchedConnection 
			and not dispatchedConnection._isLinked
			and head == nil
		then
			dispatchedConnection._nextLink = connection
		end
	end
	return connection
end

local function Once(self: SignalObject, callback: (...any) -> (), priorityInsert: priorityInsert?)
	local connection: SignalConnection
	connection = Connect(self, function(...)
		unlinkConnection(connection, self)
		callback(...)
	end, priorityInsert)
	return connection
end

local function OnceNow(self: SignalObject, callback: (...any) -> ())
	local connection: SignalConnection
	connection = ConnectNow(self, function(...)
		unlinkConnection(connection, self)
		callback(...)
	end)
	return connection
end

local function Wait(self: SignalObject, timeout: number?, priorityInsert: priorityInsert?)
	local mainThread = coroutine.running()
	local timeoutThread = nil
	local connection: SignalConnection

	local callback = function(...)
		if timeoutThread then
			task.cancel(timeoutThread)
		end
		if coroutine.status(mainThread) == "suspended" then
			coroutine.resume(mainThread, ...)
		end
	end

	if timeout and not shouldDiscardMutations then
		timeoutThread = task.delay(timeout, function()
			warn("Timeout exceeded for Wait")
			unlinkConnection(connection, self)
			if coroutine.status(mainThread) == "suspended" then
				coroutine.resume(mainThread)
			end
		end)
	end

	connection = Once(self, callback, priorityInsert)
	connection._thread = mainThread
	return coroutine.yield()
end

local function clearConnectedConnections(self: SignalObject)
	local connection = self._headConnection
	while connection do
		local nextConnection = connection._nextLink
		local thread = connection._thread
		connection.Connected = false
		connection._isLinked = false
		connection._nextLink = nil
		connection._previousLink = nil
		if thread and coroutine.status(thread) == "suspended" then
			coroutine.resume(thread)
		end
		connection = nextConnection
	end
	self._headConnection = nil
	self._tailConnection = nil
end

local function DisconnectConnectedNow(self: SignalObject)
	if shouldDiscardMutations then
		return
	end
	clearConnectedConnections(self)
end

local function DisconnectConnected(self: SignalObject)
	if shouldDiscardMutations then
		return
	end

	if isSignalFiring then
		local state = signalMutationState[self]
		signalMutationState[self] = if state == _DISCARD_QUEUED
			then _DISCARD_ALL
			else _DISCARD_CURRENT
	else
		clearConnectedConnections(self)
	end
end

local function clearQueuedConnections(self: SignalObject)
	local len = #mutationQueue
	local shiftBy = 0
	for i = 1, len do
		local mutation = mutationQueue[i]
		mutationQueue[i] = nil
		local connection = mutation.connection
		if mutation.func == priorityLinkConnection and connection._fromSignal == self then
			local thread = connection._thread
			shiftBy += 1
			connection.Connected = false
			if thread and coroutine.status(thread) == "suspended" then
				coroutine.resume(thread)
			end
		else
			mutationQueue[i - shiftBy] = mutation
		end
	end
end

local function DisconnectQueuedNow(self: SignalObject)
	if shouldDiscardMutations then
		return
	end
	clearQueuedConnections(self)
end

local function DisconnectQueued(self: SignalObject)
	if shouldDiscardMutations then
		return
	elseif isSignalFiring then
		local state = signalMutationState[self]
		signalMutationState[self] = if state == _DISCARD_CURRENT
			then _DISCARD_ALL
			else _DISCARD_QUEUED
		return
	end
	clearQueuedConnections(self)
end

local function DiscardCurrentMutations(self: SignalObject)
	clearQueuedConnections(self)
	table.clear(mutationQueue)
	table.clear(signalMutationState)
end

local function DiscardAllMutations(self: SignalObject)
	if isSignalFiring then
		shouldDiscardMutations = true
	else
		DiscardCurrentMutations(self)
	end
end

local function dispatchConnections(self: SignalObject, ...)
	-- Core part of method
	local connection = self._headConnection
	if self._callType == "Async" then
		while connection do
			local thread = getThread()

			dispatchedConnection = connection
			local ok, err: string? = coroutine.resume(
				thread, connection._callback, thread, ...
			)

			if not ok then
				warn(
					err or "No error output",
					debug.traceback(thread, "\nBegin trace:\n"),
					"\nEnd trace"
				)
			end

			connection = connection._nextLink
		end
	else
		while connection do
			dispatchedConnection = connection
			local ok: boolean, err: string? = (xpcall:: any)(
				connection._callback,
				debug.traceback,
				...
			)

			if not ok then
				warn(
					"Begin trace with error message:\n\n",
					err,
					"\nEnd trace"
				)
			end

			connection = connection._nextLink
		end
	end
	dispatchedConnection = nil

	-- Core part of mutation processing
	if shouldDiscardMutations then
		for _, mutation in mutationQueue do
			if mutation.func == priorityLinkConnection then
				local thisConnection = mutation.connection
				local thread = thisConnection._thread
				thisConnection.Connected = false
				if thread and coroutine.status(thread) == "suspended" then
					coroutine.resume(thread)
				end
			end
		end
	else
		for signal, state in signalMutationState do
			if state == _DISCARD_ALL or state == _DISCARD_CURRENT then
				clearConnectedConnections(self)
			end
		end

		for _, mutation in mutationQueue do
			local thisConnection = mutation.connection
			local signal = thisConnection._fromSignal
			local state = signalMutationState[signal]
			local discard = state == _DISCARD_ALL or state == _DISCARD_QUEUED
			if mutation.func == priorityLinkConnection and discard then
				local thread = thisConnection._thread
				thisConnection.Connected = false
				if thread and coroutine.status(thread) == "suspended" then
					coroutine.resume(thread)
				end
			elseif thisConnection.Connected then
				mutation.func(thisConnection, signal)
			end
		end
	end
	shouldDiscardMutations = false
	table.clear(mutationQueue)
	table.clear(signalMutationState)
end

local function Fire(self: SignalObject, ...)
	-- Register signal
	if isSignalFiring then
		table.insert(firingQueue, coroutine.running())
		local discarded = coroutine.yield()
		if discarded then
			return
		end
	end
	isSignalFiring = true

	dispatchConnections(self, ...)

	-- Unregister and check for reentrant fires
	isSignalFiring = false
	local len = #firingQueue
	if len ~= 0 then
		firingIndex += 1
		local thread = firingQueue[firingIndex]
		if firingIndex == len then
			firingIndex = 0
			table.clear(firingQueue)
		end
		coroutine.resume(thread)
	end
end

local function FireNow(self: SignalObject, ...)
	local storedMutationQueue = mutationQueue
	local storedMutationStates = signalMutationState
	local storedIsFiring = isSignalFiring
	local storedDispatchedConnection = dispatchedConnection
	local storedDiscardMutations = shouldDiscardMutations

	shouldDiscardMutations = false
	signalMutationState = {}
	dispatchedConnection = nil
	mutationQueue = {}
	isSignalFiring = true

	dispatchConnections(self, ...)

	shouldDiscardMutations = storedDiscardMutations
	signalMutationState = storedMutationStates
	dispatchedConnection = storedDispatchedConnection
	isSignalFiring = storedIsFiring
	mutationQueue = storedMutationQueue
end

local function FireAsync(self: SignalObject, ...)
	local thread = getThread()
	coroutine.resume(thread, Fire, thread, self, ...)
end

local function DiscardQueuedFires(self: SignalObject)
	for i = firingIndex + 1, #firingQueue do
		local thread = firingQueue[i]
		if coroutine.status(thread) == "suspended" then
			coroutine.resume(thread, true)
		end
	end
	table.clear(firingQueue)
	firingIndex = 0
end

local signalMetatable = {
	__metatable = "Cannot access signal object metatable",
	-- METHODS
	Connect = Connect,
	ConnectNow = ConnectNow,

	Once = Once,
	OnceNow = OnceNow,

	Wait = Wait,

	Fire = Fire,
	FireNow = FireNow,
	FireAsync = FireAsync,

	DisconnectConnected = DisconnectConnected,
	DisconnectConnectedNow = DisconnectConnectedNow,

	DisconnectQueued = DisconnectQueued,
	DisconnectQueuedNow = DisconnectQueuedNow,

	DiscardAllMutations = DiscardAllMutations,
	DiscardCurrentMutations = DiscardCurrentMutations,

	DiscardQueuedFires = DiscardQueuedFires
}
signalMetatable.__index = signalMetatable

-- SIGNAL OBJECT CREATION

local function NewSignal(callType: callType?): SignalObject
	local signal: SignalObject = {
		_callType = callType or "Async"
	} :: SignalObject
	return setmetatable(signal, signalMetatable) :: any
end

return NewSignal
