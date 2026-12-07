--!strict
--[[
				Owl - Server
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local StarterPack = game:GetService("StarterPack")
assert(RunService:IsServer(), "[Owl] OwlServer can only be used on the server.")

--

local Libs = script.Parent.Parent.Libs
local MiddlewareFolder = script.Parent.Parent.Middleware

local Comm = require(Libs.Comm)
local Promise = require(Libs.Promise)
local Signal = require(Libs.Signal)
local Trove = require(Libs.Trove)

local OwlShared = require(script.Parent.OwlShared)
local OwlError = require(script.Parent.OwlError)
local OwlProfiler = require(script.Parent.OwlProfiler)
local TypeChecker = require(MiddlewareFolder.TypeChecker)
local RateLimiter = require(MiddlewareFolder.RateLimiter)

local Log = OwlShared.Logger("Server")
local ServerComm = Comm.ServerComm

--

local CommParent = script.Parent.Parent
local CommFolderName = "Comm"
local InternalNamespace = "__OwlInternal"
local StartWaitTimeout = 30

--

local RejectedPayload = OwlError.Serialize(OwlError.new(OwlError.Codes.Rejected, "The call was refused."))
local InternalPayload = OwlError.Serialize(OwlError.new(OwlError.Codes.Internal, "The server failed to handle the call."))

local PlayerHooks = {
	"OwlOnPlayerAdded", "OwlOnPlayerReady", "OwlOnPlayerRemoving",
	"OwlOnCharacterAdded", "OwlOnCharacterRemoving", "OwlOnSpawnReady", "OwlOnPlayerReadyTimeout",
}

--

local OwlServer = {}

-- > // Types \\ < --

type Middleware = {(plr: Player, args: {any}) -> (boolean, ...any)}

--

export type SessionInfo = {
	Token: string,
	JoinedAt: number,
	JobId: string,
}

--

export type SpawnOptions = {
	ResetGui: boolean?,
	ResetBackpack: boolean?,
}

--

type ReadyState = "Waiting" | "Ready" | "Failed"

type PlayerEntry = {
	Trove: any?,
	ClientReady: any,
	ResolveClient: (() -> ())?,
	Work: {any},
	ReadyState: ReadyState,
	ReadySignal: any,
	Spawning: boolean,
}

-- > // States \\ < --

local _owl: any = nil
local _started = false
local _manualSpawn = false
local _safePayloads = true
local _commFolder: Folder? = nil
local _globalTrove: any = nil
local _lifecycleTrove: any = nil
local _ordered: {any} = {}
local _usedHooks: {[string]: boolean} = {}

local _sessions: {[Player]: SessionInfo} = {}
local _tokens: {[string]: Player} = {}
local _entries: {[Player]: PlayerEntry} = {}
local _unvalidated: {string} = {}
local _warnedSignals: {[string]: boolean} = {}

-- > // Func : Dispatch Hook \\ < --

local function runHook(item: any, hookName: string, fn: (...any) -> (), ...: any)
	local ok, err = xpcall(fn, debug.traceback, item, ...)

	if not ok then
		Log:Error("Error in %s of %q:\n%s", hookName, tostring(item.Name), OwlShared.Hint(tostring(err), "Hook"))
	end
end

--

local function dispatch(hookName: string, ...: any)
	for _, item in ipairs(_ordered) do
		local fn = item[hookName]

		if type(fn) == "function" then
			task.spawn(runHook, item, hookName, fn, ...)
		end
	end
end

OwlServer._Dispatch = dispatch

-- > // Func : Player Entry \\ < --

local function getEntry(plr: Player): PlayerEntry
	local existing = _entries[plr]

	if existing then
		return existing
	end

	local resolveClient: (() -> ())? = nil

	local clientReady = Promise.new(function(resolve)
		resolveClient = resolve
	end)

	local entry: PlayerEntry = {
		Trove = nil,
		ClientReady = clientReady,
		ResolveClient = resolveClient,
		Work = {},
		ReadyState = "Waiting",
		ReadySignal = Signal.new(),
		Spawning = false,
	}

	_entries[plr] = entry
	return entry
end

-- > // Funcs : Sessions \\ < --

local function createSession(plr: Player): SessionInfo
	local existing = _sessions[plr]

	if existing then
		return existing
	end

	local info: SessionInfo = table.freeze({
		Token = HttpService:GenerateGUID(false),
		JoinedAt = DateTime.now().UnixTimestamp,
		JobId = if game.JobId ~= "" then game.JobId else "Studio",
	})

	_sessions[plr] = info
	_tokens[info.Token] = plr

	plr:SetAttribute("OwlSession", info.Token)
	plr:SetAttribute("OwlJoinedAt", info.JoinedAt)

	getEntry(plr)
	return info
end

--

local function releasePlayer(plr: Player)
	task.defer(function()
		local info = _sessions[plr]

		if info then
			_tokens[info.Token] = nil
			_sessions[plr] = nil
		end

		local entry = _entries[plr]

		if entry then
			_entries[plr] = nil

			if entry.ReadyState == "Waiting" then
				entry.ReadyState = "Failed"
				entry.ReadySignal:Fire()
			end

			entry.ClientReady:cancel()
			entry.ReadySignal:Destroy()

			if entry.Trove then
				entry.Trove:Destroy()
			end
		end
	end)
end

-- > // Func : Readiness \\ < --

local function evaluateReady(plr: Player, entry: PlayerEntry, alreadyCounted: number?)
	if _entries[plr] ~= entry or entry.ReadyState ~= "Waiting" then
		return
	end

	local counted = #entry.Work
	local work = table.clone(entry.Work)
	table.insert(work, entry.ClientReady)

	if alreadyCounted == nil then
		local timeout = _owl.Config.ReadyTimeout or 60

		task.delay(timeout, function()
			if _entries[plr] == entry and entry.ReadyState == "Waiting" and plr.Parent then
				Log:Warn("%s is still not ready after %ds (client not started yet or a player task still running).", plr.Name, timeout)
				dispatch("OwlOnPlayerReadyTimeout", plr, timeout)
			end
		end)
	end

	Promise.all(work):andThen(function()
		if _entries[plr] ~= entry or plr.Parent == nil then
			return
		end

		if #entry.Work > counted then
			evaluateReady(plr, entry, counted)
			return
		end

		entry.ReadyState = "Ready"
		plr:SetAttribute("OwlReady", true)

		dispatch("OwlOnPlayerReady", plr)
		entry.ReadySignal:Fire()
	end):catch(function(err)
		if _entries[plr] ~= entry then
			return
		end

		entry.ReadyState = "Failed"
		Log:Warn("%s will not become ready: %s", plr.Name, tostring(err))
		entry.ReadySignal:Fire()
	end)
end

-- > // Funcs : Middleware \\ < --

local function mergeMiddleware(...: Middleware?): Middleware
	local merged: Middleware = {}

	for i = 1, select("#", ...) do
		local list = select(i, ...)

		if list then
			for _, fn in ipairs(list) do
				table.insert(merged, fn)
			end
		end
	end

	return merged
end

--

local function nonEmpty(list: Middleware): Middleware?
	return if #list > 0 then list else nil
end

--

local function buildRemoteMiddleware(label: string, marker: any?): (Middleware, Middleware, Middleware)
	local guards: Middleware = {}
	local inbound: Middleware = {}
	local outbound: Middleware = {}

	if marker then
		local rateLimit = marker._rateLimit

		if type(rateLimit) == "number" then
			table.insert(guards, RateLimiter.perPlayer(rateLimit, 1, label))
		elseif type(rateLimit) == "table" then
			local opts = table.clone(rateLimit)

			if opts.label == nil and opts.Label == nil then
				opts.label = label
			end

			table.insert(guards, RateLimiter.new(opts))
		end
	end

	if _safePayloads then
		table.insert(guards, TypeChecker.payload({Label = label}))
	end

	if marker == nil then
		return guards, inbound, outbound
	end

	if marker._args then
		table.insert(inbound, TypeChecker.compileArgs(marker._args, {Label = label}))
	end

	for _, fn in ipairs(marker._inbound or {}) do
		table.insert(inbound, fn)
	end

	if marker._returns then
		table.insert(outbound, TypeChecker.compileReturns(marker._returns, {Label = label}))
	end

	for _, fn in ipairs(marker._outbound or {}) do
		table.insert(outbound, fn)
	end

	return guards, inbound, outbound
end

--

local function runMiddleware(list: Middleware, plr: Player, args: {any}, label: string): boolean
	for _, fn in ipairs(list) do
		local ok, pass = pcall(fn, plr, args)

		if not ok then
			Log:Warn("Middleware error on %s: %s", label, OwlShared.Hint(tostring(pass), "Middleware"))
			return false
		end

		if not pass then
			return false
		end
	end

	return true
end

-- > // Func : Function Handler \\ < --

local function errorHandler(err: any): any
	if OwlError.Is(err) then
		return err
	end

	return debug.traceback(tostring(err), 2)
end

--

local function buildFunctionHandler(service: any, key: string, fn: (...any) -> ...any, inbound: Middleware, outbound: Middleware)
	local label = service.Name .. "." .. key

	return function(plr: Player, ...: any)
		if typeof(plr) ~= "Instance" or not plr:IsA("Player") then
			return false, RejectedPayload
		end

		if not _started then
			local ok = _owl.OnStart():timeout(StartWaitTimeout):await()

			if not ok then
				return false, InternalPayload
			end
		end

		local args = table.pack(...)

		if not runMiddleware(inbound, plr, args, label) then
			return false, RejectedPayload
		end

		local results = table.pack(xpcall(fn, errorHandler, service, plr, table.unpack(args, 1, args.n)))

		if not results[1] then
			local err = results[2]

			if OwlError.Is(err) then
				return false, OwlError.Serialize(err)
			end

			Log:Error("Error in remote %s (called by %s):\n%s", label, plr.Name, OwlShared.Hint(tostring(err), "Remote"))
			return false, InternalPayload
		end

		local out = table.pack(table.unpack(results, 2, results.n))

		if not runMiddleware(outbound, plr, out, label) then
			return false, RejectedPayload
		end

		return true, table.unpack(out, 1, out.n)
	end
end

-- > // Func : Bootstrap Service \\ < --

local function bootstrapService(service: any, globalMw: {Inbound: Middleware, Outbound: Middleware})
	local serviceName = service.Name :: string
	assert(string.sub(serviceName, 1, 2) ~= "__", ("[Owl] Service names starting with \"__\" are reserved (%q)."):format(serviceName))

	local trove = Trove.new()
	local comm = ServerComm.new(_commFolder :: Folder, serviceName)
	trove:Add(comm)

	service._comm = comm
	service._trove = trove
	service.Trove = trove
	service._remoteKinds = {}

	local remoteKinds = service._remoteKinds
	local svcInbound: Middleware = service.Middleware.Inbound
	local svcOutbound: Middleware = service.Middleware.Outbound
	local clientTable = service.Client
	local seenHashes: {[string]: string} = {}

	for key, value in pairs(clientTable) do
		assert(type(key) == "string", ("[Owl] Service %q: Client keys must be strings."):format(serviceName))

		local hashedKey = OwlShared.HashName(key)
		assert(not seenHashes[hashedKey], ("[Owl] Remote name collision in service %q: %q and %q share the hash %s. Rename one of them."):format(serviceName, key, tostring(seenHashes[hashedKey]), hashedKey))
		seenHashes[hashedKey] = key

		local label = serviceName .. "." .. key
		local remoteName = OwlProfiler.RemoteName(key, hashedKey)
		local kind = if type(value) == "function" then "Function" elseif type(value) == "table" then value._owlType else nil

		if kind == "Function" then
			local marker = if type(value) == "table" then value else nil
			local fn = if marker then marker._fn else value
			local guards, remoteIn, remoteOut = buildRemoteMiddleware(label, marker)
			local handler = buildFunctionHandler(service, key, fn, mergeMiddleware(guards, globalMw.Inbound, svcInbound, remoteIn),	mergeMiddleware(globalMw.Outbound, svcOutbound, remoteOut))

			local remoteFunction = comm:BindFunction(remoteName, OwlProfiler.WrapServerFunction(serviceName, key, handler))
			OwlProfiler.TagInstance(remoteFunction, serviceName, key)

			clientTable[key] = fn
			remoteKinds[key] = "Function"

			if not (marker and marker._args) then
				table.insert(_unvalidated, label)
			end

			Log:Info("Service %q bound client function %q.", serviceName, key)

		elseif kind == "Signal" then
			local guards, remoteIn, remoteOut = buildRemoteMiddleware(label, value)
			local inbound = mergeMiddleware(guards, globalMw.Inbound, svcInbound, remoteIn)
			local outbound = mergeMiddleware(globalMw.Outbound, svcOutbound, remoteOut)

			local remoteSignal = comm:CreateSignal(remoteName, value._unreliable, nonEmpty(inbound), nonEmpty(outbound))
			trove:Add(remoteSignal)

			if not value._args and _owl.Config.DevWarnings then
				local originalConnect = remoteSignal.Connect

				remoteSignal.Connect = function(self: any, fn: (...any) -> ())
					if not _warnedSignals[label] then
						_warnedSignals[label] = true
						Log:Warn("%s is listened on the server without Args: clients can send anything. Use Owl.CreateSignal({ Args = {...} }). (dev warning)", label)
					end

					return originalConnect(self, fn)
				end
			end

			OwlProfiler.TagInstance(remoteSignal._re, serviceName, key)
			clientTable[key] = remoteSignal
			remoteKinds[key] = "Signal"
			Log:Info("Service %q created client signal %q.", serviceName, key)

		elseif kind == "Property" then
			local inbound = mergeMiddleware(globalMw.Inbound, svcInbound, value._inbound)
			local outbound = mergeMiddleware(globalMw.Outbound, svcOutbound, value._outbound)

			local remoteProperty = comm:CreateProperty(remoteName, value._initial, nonEmpty(inbound), nonEmpty(outbound))
			trove:Add(remoteProperty)

			OwlProfiler.TagInstance(remoteProperty._rs._re, serviceName, key)
			clientTable[key] = remoteProperty
			remoteKinds[key] = "Property"
			Log:Info("Service %q created client property %q.", serviceName, key)

		else
			Log:Warn("Service %q: Client.%s is not a function, Owl.Remote, Owl.CreateSignal or Owl.CreateProperty. Ignored.", serviceName, key)
		end
	end

	-- > // Helpers \\ < --

	local function installHelper(name: string, fn: (...any) -> ...any)
		if service[name] ~= nil then
			Log:Warn("Service %q defines its own %q: the framework helper with that name is not installed.", serviceName, name)
			return
		end

		service[name] = fn
	end

	installHelper("GetService", function(_self: any, name: string)
		return _owl.GetService(name)
	end)

	installHelper("CreateLocalSignal", function(_self: any)
		return trove:Add(Signal.new())
	end)

	service._OwlCleanup = function(self: any)
		if type(self.OwlDestroy) == "function" then
			pcall(self.OwlDestroy, self)
		end

		self._trove:Destroy()
	end

	if service.Destroy == nil then
		service.Destroy = service._OwlCleanup
	end

	Log:Info("Service %q bootstrapped.", serviceName)
end

-- > // Func : Refresh Starter Content \\ < --

local function refreshStarterContent(plr: Player, opts: SpawnOptions?)
	local resetGui = not (opts and opts.ResetGui == false)
	local resetBackpack = opts ~= nil and opts.ResetBackpack == true

	local playerGui = plr:FindFirstChildOfClass("PlayerGui")

	if playerGui then
		if resetGui then
			for _, gui in ipairs(playerGui:GetChildren()) do
				if gui:IsA("ScreenGui") and gui.ResetOnSpawn then
					gui:Destroy()
				end
			end
		end

		for _, item in ipairs(StarterGui:GetChildren()) do
			if not playerGui:FindFirstChild(item.Name) then
				item:Clone().Parent = playerGui
			end
		end
	end

	local backpack = plr:FindFirstChildOfClass("Backpack")

	if backpack then
		if resetBackpack then
			backpack:ClearAllChildren()
		end

		for _, item in ipairs(StarterPack:GetChildren()) do
			if not backpack:FindFirstChild(item.Name) then
				item:Clone().Parent = backpack
			end
		end
	end
end

-- > // Func : Spawn Player \\ < --

function OwlServer.SpawnPlr(plr: Player, char: Model?, opts: SpawnOptions?)
	assert(typeof(plr) == "Instance" and plr:IsA("Player"), "[Owl] SpawnPlr expects a Player.")
	assert(char == nil or (typeof(char) == "Instance" and char:IsA("Model")), "[Owl] SpawnPlr: char must be a Model.")

	local entry = getEntry(plr)

	if entry.Spawning then
		Log:Warn("SpawnPlr ignored for %s: a spawn is already in progress.", plr.Name)
		return
	end

	entry.Spawning = true

	local ok, err = pcall(function()
		if char then
			local old = plr.Character

			if old and old ~= char then
				old:Destroy()
			end

			if not char:FindFirstChildOfClass("Humanoid") then
				Log:Warn("SpawnPlr: custom character %q has no Humanoid.", char.Name)
			end

			char.Name = plr.Name

			if not char.Parent then
				char.Parent = workspace
			end

			plr.Character = char
			refreshStarterContent(plr, opts)
		else
			plr:LoadCharacterAsync()
		end
	end)

	entry.Spawning = false

	if not ok then
		Log:Warn("SpawnPlr failed for %s: %s", plr.Name, tostring(err))
		return
	end

	if plr.Parent and plr.Character then
		dispatch("OwlOnSpawnReady", plr, plr.Character)
	end
end

-- > // Funcs : Lifecycle \\ < --

local function onPlayerAdded(plr: Player)
	createSession(plr)

	local entry = getEntry(plr)

	if entry.Trove then
		return
	end

	local trove = Trove.new()
	entry.Trove = trove

	dispatch("OwlOnPlayerAdded", plr)

	if _usedHooks.OwlOnCharacterAdded or _usedHooks.OwlOnSpawnReady then
		local function onCharacterAdded(char: Model)
			dispatch("OwlOnCharacterAdded", plr, char)

			if not entry.Spawning then
				task.defer(dispatch, "OwlOnSpawnReady", plr, char)
			end
		end

		if plr.Character then
			onCharacterAdded(plr.Character)
		end

		trove:Connect(plr.CharacterAdded, onCharacterAdded)
	end

	if _usedHooks.OwlOnCharacterRemoving then
		trove:Connect(plr.CharacterRemoving, function(char: Model)
			dispatch("OwlOnCharacterRemoving", plr, char)
		end)
	end

	task.defer(evaluateReady, plr, entry)
end

--

local function onPlayerRemoving(plr: Player)
	dispatch("OwlOnPlayerRemoving", plr)
end

-- > // Func : Bootstrap \\ < --

function OwlServer.Bootstrap(owl: any)
	_owl = owl
	_started = false
	_manualSpawn = not Players.CharacterAutoLoads
	_globalTrove = Trove.new()
	_safePayloads = owl.Config.SafePayloads ~= false

	local commFolder = CommParent:FindFirstChild(CommFolderName)
	if not commFolder then
		commFolder = Instance.new("Folder")
		commFolder.Name = CommFolderName
		commFolder.Parent = CommParent
	end

	_commFolder = commFolder
	commFolder:SetAttribute("OwlStarted", false)

	local internalComm = ServerComm.new(CommParent, InternalNamespace)
	_globalTrove:Add(internalComm)

	local clientReady = internalComm:CreateSignal("ClientReady")

	_globalTrove:Add(clientReady:Connect(function(plr: Player)
		local entry = _entries[plr]

		if entry and entry.ResolveClient then
			local resolve = entry.ResolveClient
			entry.ResolveClient = nil
			resolve()
		end
	end))

	local profilerReport = internalComm:CreateSignal("ProfilerReport")
	_globalTrove:Add(profilerReport:Connect(OwlProfiler._OnClientReport))

	for _, plr in ipairs(Players:GetPlayers()) do
		createSession(plr)
	end

	_globalTrove:Connect(Players.PlayerAdded, createSession)
	_globalTrove:Connect(Players.PlayerRemoving, releasePlayer)

	local configMw = owl.Config.GlobalMiddleware or {}
	local globalMw = {
		Inbound = configMw.Inbound or {},
		Outbound = configMw.Outbound or {},
	}

	local registry = owl._GetServiceRegistry()
	local order = owl._GetInitOrder()

	for _, name in ipairs(order) do
		bootstrapService(registry[name], globalMw)
	end

	if owl.Util.Data then
		owl.Util.Data._Bootstrap(owl)
	end

	if owl.Config.Flags == true then
		owl.Util.Flags.Bootstrap()
	end

	if _manualSpawn then
		Log:Info("CharacterAutoLoads is off: spawn players with Owl.SpawnPlr().")
	end

	if owl.Config.DevWarnings and #_unvalidated > 0 then
		table.sort(_unvalidated)
		Log:Warn("%d client function(s) accept any arguments: %s. Validate them with Owl.Remote(fn, { Args = {...} }), use Args = {} for none. (dev warning)", #_unvalidated, table.concat(_unvalidated, ", "))
	end

	Log:Info("Bootstrapped %d service(s).", #order)
end

-- > // Func : Start Lifecycle \\ < --

function OwlServer.StartLifecycle(owl: any)
	_started = true
	_lifecycleTrove = Trove.new()

	local registry = owl._GetServiceRegistry()
	_ordered = {}
	_usedHooks = {}

	for _, name in ipairs(owl._GetInitOrder()) do
		local service = registry[name]
		table.insert(_ordered, service)

		for _, hookName in ipairs(PlayerHooks) do
			if type(service[hookName]) == "function" then
				_usedHooks[hookName] = true
			end
		end
	end

	_lifecycleTrove:Connect(Players.PlayerAdded, onPlayerAdded)
	_lifecycleTrove:Connect(Players.PlayerRemoving, onPlayerRemoving)

	for _, plr in ipairs(Players:GetPlayers()) do
		task.spawn(onPlayerAdded, plr)
	end

	(_commFolder :: Folder):SetAttribute("OwlStarted", true)
end

-- > // Funcs : Readiness API \\ < --

function OwlServer.AddPlayerWork(plr: Player, work: any)
	local entry = _entries[plr]

	if not entry or entry.ReadyState ~= "Waiting" then
		return
	end

	table.insert(entry.Work, work)
end

--

function OwlServer.IsPlayerReady(plr: Player): boolean
	local entry = _entries[plr]
	return entry ~= nil and entry.ReadyState == "Ready"
end

--

function OwlServer.WaitForPlayerReady(plr: Player)
	local entry = _entries[plr]

	if not entry then
		return Promise.reject(("[Owl] %s is not tracked (left or Owl is not started)."):format(plr.Name))
	end

	if entry.ReadyState == "Ready" then
		return Promise.resolve()
	elseif entry.ReadyState == "Failed" then
		return Promise.reject(("[Owl] %s will not become ready."):format(plr.Name))
	end

	return Promise.fromEvent(entry.ReadySignal):andThen(function()
		if entry.ReadyState ~= "Ready" then
			return Promise.reject(("[Owl] %s will not become ready."):format(plr.Name))
		end

		return nil
	end)
end

-- > // Funcs : Sessions API \\ < --

function OwlServer.GetSessionInfo(plr: Player): SessionInfo?
	return _sessions[plr]
end

--

function OwlServer.GetPlrByToken(token: string): Player?
	return _tokens[token]
end

-- > // Func : Destroy \\ < --

function OwlServer.Destroy()
	if _lifecycleTrove then
		_lifecycleTrove:Destroy()
		_lifecycleTrove = nil
	end

	if _globalTrove then
		_globalTrove:Destroy()
		_globalTrove = nil
	end

	for plr, entry in pairs(_entries) do
		entry.ClientReady:cancel()
		entry.ReadySignal:Destroy()

		if entry.Trove then
			entry.Trove:Destroy()
		end

		if plr.Parent then
			plr:SetAttribute("OwlReady", nil)
		end
	end

	for plr in pairs(_sessions) do
		if plr.Parent then
			plr:SetAttribute("OwlSession", nil)
			plr:SetAttribute("OwlJoinedAt", nil)
		end
	end

	if _commFolder then
		_commFolder:SetAttribute("OwlStarted", false)
	end

	table.clear(_entries)
	table.clear(_sessions)
	table.clear(_tokens)
	table.clear(_ordered)
	table.clear(_usedHooks)
	table.clear(_unvalidated)
	table.clear(_warnedSignals)

	_owl = nil
	_started = false
	_manualSpawn = false
	_commFolder = nil
end

return OwlServer