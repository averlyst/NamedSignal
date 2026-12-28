--[[
	-- Types --

	Provides core type definitions.

	This file is part of NamedSignal and is licensed under the MIT License:
		https://github.com/averlyst/NamedSignal/blob/main/LICENSE
]]

--!strict

-- Basic Types --
export type DefaultSignature = (...any) -> ()

-- Type Functions --
--[[
	Makes all read-only or write-only properties to be both writable and readable.

	LUAU FIXME: A top-level type function rather than a local of `internal`: Luau 0.750 types a nested local function
	that calls itself as `...never` (luau-lang/luau#3194).
]]
type function processInternal(node: type, cache: { [type]: type? }): type
	local result = cache[node]
	if result then return result end

	const nodeTag = node.tag
	if nodeTag == "table" then
		for keyType, rwType in node:properties() do
			node:setproperty(keyType, processInternal((rwType.read or rwType.write) :: type, cache))
		end

		result = node
	elseif nodeTag == "union" or nodeTag == "intersection" then
		const components = node:components()
		for i, component in components do
			components[i] = processInternal(component, cache)
		end

		result = if nodeTag == "union"
			then types.unionof(table.unpack(components))
			else types.intersectionof(table.unpack(components))
	else
		result = node
	end

	cache[node] = result

	return result :: type
end

type function internal(ty: type): type
	return processInternal(ty, {})
end

--[[
	Extracts the connection signature from a given RBXScriptSignal if available.
]]
type function fnSignatureFromSignal(connectSignature: type): type
	const connectSignatureTag = connectSignature.tag
	if connectSignatureTag ~= "function" then
		print(
			`WrapSignal<Signal> expects property 'Connect' to be a function, but got '{connectSignatureTag}' type instead.`
		)
		return DefaultSignature
	end

	const connectHead = connectSignature:parameters().head
	if not connectHead then
		print(`WrapSignal<Signal> requires the 'Connect' function to have head parameters.`)
		return DefaultSignature
	end

	const callback = connectHead[2]
	if not callback then
		print(`WrapSignal<Signal> requires the 'Connect' function to have a callback as its second parameter.`)
		return DefaultSignature
	end

	const callbackTag = callback.tag
	if callbackTag ~= "function" then
		print(
			`WrapSignal<Signal> expects the callback in the 'Connect' function to be a \`function\`, got {callbackTag} instead.`
		)
		return DefaultSignature
	end

	return callback
end

type SignatureFromSignal<Signal> = fnSignatureFromSignal<index<Signal, "Connect">>

type function SignalFireSignature(signature: type): type
	const signatureTag = signature.tag
	if signatureTag ~= "function" then
		print(`Signal<Signature> expects a 'function' type for \`Signature\`, got '{signatureTag}' type instead.`)
		return DefaultSignature
	end

	const params = signature:parameters()
	const head = params.head
	if head then
		table.insert(head, 1, types.any)
	else
		params.head = { types.any }
	end

	return types.newfunction(params)
end

type function SignalWaitSignature(signature: type): type
	const signatureTag = signature.tag
	if signatureTag ~= "function" then
		print(`Signal<Signature> expects a 'function' type for \`Signature\`, got '{signatureTag}' type instead.`)
		return DefaultSignature
	end

	return types.newfunction(
		{ head = { types.any } }, -- parameters
		signature:parameters() -- returns
	)
end

-- Connection Types --
-- StyLua mangles the documented typeof(function) members
-- stylua: ignore
type BaseConnection<Signal, Signature> = {
	--- The <code>Signal</code> that this connection is from.
	read Signal: Signal,

	--- Describes whether the <code>Connection</code> is active.
	read Connected: boolean,

	--- The callback function of this <code>Connection</code>.
	read Callback: Signature,

	read Disconnect: typeof(
		--[[
			Disconnects the <code>Connection</code> from the <code>Signal</code>.
		]]
		function(self: BaseConnection<Signal, Signature>): () end
	),
	read DisconnectNow: typeof(
		--[[
			The immediate mode equivalent of <code>Connection:Disconnect()</code>.
		]]
		function(self: BaseConnection<Signal, Signature>): () end
	),
	
	read Reconnect: typeof(
		--[[
			Reconnects the <code>Connection</code> to the <code>Signal</code>.
		]]
		function(self: BaseConnection<Signal, Signature>): () end
	),
	read ReconnectNow: typeof(
		--[[
			The immediate mode equivalent of <code>Connection:Reconnect()</code>.
		]]
		function(self: BaseConnection<Signal, Signature>): () end
	),
	
	read Destroy: typeof(
		--[[
			Destroys the <code>Connection</code>.
		]]
		function(self: BaseConnection<Signal, Signature>): () end
	),
	read DestroyNow: typeof(
		--[[
			The immediate mode equivalent of <code>Connection:Destroy()</code>.
		]]
		function(self: BaseConnection<Signal, Signature>): () end
	),
}

export type Connection<Signature = DefaultSignature> = BaseConnection<Signal<Signature>, Signature>
export type GenericConnection<Params... = ...any> = BaseConnection<GenericSignal<Params...>, (Params...) -> ()>
export type InternalConnection = internal<GenericConnection> & {
	_prev: InternalConnection?,
	_next: InternalConnection?,
	-- The signal's list is sorted by this. Kept when disconnected, and 0 until connected for the first time.
	_order: number,
	-- Only on the stand-ins made by preservePosition
	_movedTo: InternalConnection?,
	Signal: InternalSignal,
}

-- Signal Types --
-- Base signal type without Fire/Wait signatures
-- StyLua mangles the documented typeof(function) members
-- stylua: ignore
type BaseSignal<Signal, Connection, Signature> = {
	read CancelAllMutations: typeof(
		--[[
			Cancels all deferred mutations that have not yet been processed on the <code>Signal</code>.

			<strong>Note</strong>: Use with care! Can cause memory leaks or other issues if improperly used.
		]]
		function(self: Signal): () end
	),

	read DisconnectAll: typeof(
		--[[
			Disconnects all connections from the <code>Signal</code>.
		]]
		function(self: Signal): () end
	),

	read DisconnectAllNow: typeof(
		--[[
			The immediate mode equivalent of <code>Signal:DisconnectAll()</code>.
		]]
		function(self: Signal): () end
	),

	read Destroy: typeof(
		--[[
			Destroys the <code>Signal</code>, disconnecting all connections in the process, and cancelling further mutations.
		]]
		function(self: Signal): () end
	),

	read DestroyNow: typeof(
		--[[
			The immediate mode equivalent of <code>Signal:Destroy()</code>.
		]]
		function(self: Signal): () end
	),

	read Connect: typeof(
		--[[
			Connects the given function to the <code>Signal</code> and returns a <code>Connection</code> that represents it.
		]]
		function(self: Signal, func: Signature): (Connection) return nil :: any end
	),

	read ConnectNow: typeof(
		--[[
			The immediate mode equivalent of <code>Signal:Connect()</code>.
		]]
		function(self: Signal, func: Signature): (Connection) return nil :: any end
	),

	read Once: typeof(
		--[[
			Connects the given function to the <code>Signal</code> for a single invocation and returns a <code>Connection</code> that represents it.
		]]
		function(self: Signal, func: Signature): (Connection) return nil :: any end
	),

	read OnceNow: typeof(
		--[[
			The immediate mode equivalent of <code>Signal:Once()</code>.
		]]
		function(self: Signal, func: Signature): (Connection) return nil :: any end
	),

	read GetConnections: typeof(
		--[[
			Returns an array of active <code>Connection</code>s on this <code>Signal</code> ordered from oldest to newest.
		]]
		function(self: Signal): ({Connection}) return nil :: any end
	),
}

export type Signal<Signature = DefaultSignature> = BaseSignal<Signal<Signature>, Connection<Signature>, Signature> & {
	--- Calls all connected functions and resumes all waiting threads with the given arguments.
	read Fire: SignalFireSignature<Signature>,

	--- The immediate mode equivalent of <code>Signal:Fire()</code>.
	read FireNow: SignalFireSignature<Signature>,

	--- Yields the calling thread until the <code>Signal</code> fires, and returns any arguments provided by it.
	read Wait: SignalWaitSignature<Signature>,

	--- The immediate mode equivalent of <code>Signal:Wait()</code>.
	read WaitNow: SignalWaitSignature<Signature>,
}

-- StyLua mangles the documented typeof(function) members
-- stylua: ignore
export type GenericSignal<Params... = ...any> = BaseSignal<
	GenericSignal<Params...>,
	GenericConnection<Params...>,
	((Params...) -> ())
> & {
	read Fire: typeof(
		--[[
			Calls all connected functions and resumes all waiting threads with the given arguments.
		]]
		function(self: GenericSignal<Params...>, ...: Params...) end
	),
	read FireNow: typeof(
		--[[
			The immediate mode equivalent of <code>Signal:Fire()</code>.
		]]
		function(self: GenericSignal<Params...>, ...: Params...) end
	),
	read Wait: typeof(
		--[[
			Yields the calling thread until the <code>Signal</code> fires, and returns any arguments provided by it.
		]]
		function(self: GenericSignal<Params...>, ...: Params...) end
	),
	read WaitNow: typeof(
		--[[
			The immediate mode equivalent of <code>Signal:Wait()</code>.
		]]
		function(self: GenericSignal<Params...>, ...: Params...) end
	),
}

-- We could definitely optimize mutations down the line if necessary. Simplicity and readability was the main focus at
-- the time of writing this.
export type SignalMutation =
	{
		-- Connect/Disconnect
		f: (InternalConnection, InternalSignal) -> (),
		c: InternalConnection,
	}
	| {
		-- Connection Destroy
		f: (InternalConnection) -> (),
		c: InternalConnection,
	}
	| {
		-- Signal DisconnectAll/Destroy
		f: (InternalSignal) -> (),
		c: nil,
	}
	| {
		-- Re-entrant fire
		f: nil,
		n: number, -- Argument count, preserves trailing nils
		[number]: unknown,
	}

-- We don't need to use internal UDTF here as there is no read-only public API that we write to.
export type InternalSignal = GenericSignal & {
	_head: InternalConnection?,
	_tail: InternalConnection?,
	_firing: boolean,
	_mutations: {
		-- [mutation depth]: {...}
		[number]: { SignalMutation },
	},
	_wrapConnection: RBXScriptConnection?,
}

export type WrapSignal<OtherSignal> = Signal<SignatureFromSignal<OtherSignal>>
export type WrapConnection<OtherSignal> = Connection<SignatureFromSignal<OtherSignal>>

return nil
