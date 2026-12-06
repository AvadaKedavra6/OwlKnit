--!strict
--[[
				Owl - Data
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

assert(RunService:IsServer(), "[Owl - Data] Can only be used on the server.")

--

local Libs = script.Parent.Parent.Libs

local Promise = require(Libs.Promise)
local Signal = require(Libs.Signal)
local Trove = require(Libs.Trove)
local OwlReplica = require(Libs.OwlReplica)

local OwlShared = require(script.Parent.OwlShared)
local OwlServer = require(script.Parent.OwlServer)
local OwlProfile = require(script.OwlProfile)
local Log = OwlShared.Logger("Data")

--

local ProfileToken = "OwlProfile"
local CloseTimeout = 25

local DefaultConfig = {
	Backend = "ProfileStore",
	AutoSave = true,
	SaveInterval = 60,
	KickOnLoadFail = true,
	KickMessage = "[Owl] Your data could not be loaded. Please rejoin.",
}

local Backends = {
	ProfileStore = script.ProfileStoreAdapter,
	DataStore2 = script.DataStoreAdapter,
}

local LoadOptionKeys = {
	StoreName = true, Template = true, Migrations = true, Replicate = true, Key = true,
	storeName = true, schema = true, migrations = true,
}

--

local OwlData = {}

OwlData.ProfileLoaded = Signal.new()
OwlData.ProfileReleased = Signal.new()
OwlData.LoadFailed = Signal.new()
OwlData.SaveFailed = Signal.new()

-- > // Types \\ < --

export type Profile = OwlProfile.Profile

--

export type ReplicateOptions = {
	Keys: {string}?,
	Token: string?,
}

--

export type LoadOptions = {
	StoreName: string,
	Template: {[string]: any},
	Migrations: {[number]: (data: {[string]: any}) -> ()}?,
	Replicate: (boolean | ReplicateOptions)?,
	Key: (string | (plr: Player) -> string)?,
}

-- > // States \\ < --

local _config: {[string]: any} = DefaultConfig
local _started = false
local _closeBound = false
local _bootstrapped = Signal.new()
local _trove: any = nil

local _adapters: {[string]: any} = {}
local _profiles: {[Player]: Profile} = {}
local _pending: {[Player]: any} = {}
local _releasing: {[Player]: any} = {}

-- > // Func : Adapter \\ < --

local function getAdapterClass(backend: string)
	local module = Backends[backend]

	if not module then
		error(("[Owl - Data] Unknown backend %q (use \"ProfileStore\" or \"DataStore2\")."):format(tostring(backend)), 0)
	end

	local ok, result = pcall(require, module)

	if not ok then
		error(("[Owl - Data] The %s backend failed to load: %s"):format(backend, tostring(result)), 0)
	end

	return result
end

--

local function getAdapter(backend: string, storeName: string, template: {[string]: any}, migrations: any)
	local cacheKey = backend .. "/" .. storeName
	local cached = _adapters[cacheKey]

	if cached then
		if cached.Template ~= template then
			Log:Warn("Store %q is loaded with two different Template tables: the first one is used.", storeName)
		end

		return cached.Adapter
	end

	local adapter = getAdapterClass(backend).new(storeName, template, migrations)
	_adapters[cacheKey] = {Adapter = adapter, Template = template}

	return adapter
end

-- > // Func : Normalize Options \\ < --

local function normalizeOptions(options: any): {[string]: any}
	assert(type(options) == "table", "[Owl - Data] Load expects an options table: { StoreName = ..., Template = ... }.")
	OwlShared.WarnUnknownKeys(options, LoadOptionKeys, "OwlData.Load", Log)

	local opts = {
		StoreName = options.StoreName or options.storeName,
		Template = options.Template or options.schema,
		Migrations = options.Migrations or options.migrations,
		Replicate = options.Replicate,
		Key = options.Key,
	}

	assert(type(opts.StoreName) == "string" and #opts.StoreName > 0, "[Owl - Data] Load: StoreName must be a non empty string.")
	assert(type(opts.Template) == "table", "[Owl - Data] Load: Template must be a table (the default data of a new player).")
	assert(opts.Migrations == nil or type(opts.Migrations) == "table", "[Owl - Data] Load: Migrations must be a table {[version]: function(data)}.")
	assert(opts.Key == nil or type(opts.Key) == "string" or type(opts.Key) == "function", "[Owl - Data] Load: Key must be a string or a function(plr) -> string.")

	return opts
end

--

local function resolveKey(key: any, plr: Player): string
	if type(key) == "function" then
		return tostring(key(plr))
	elseif type(key) == "string" then
		return key
	end

	return tostring(plr.UserId)
end

-- > // Func : Replica (owner only) \\ < --

local function createReplica(plr: Player, data: {[string]: any}, replicate: any): (any?, {[string]: boolean}?)
	if not replicate then
		return nil, nil
	end

	local token = ProfileToken
	local keys: {[string]: boolean}? = nil

	if type(replicate) == "table" then
		token = replicate.Token or token

		if replicate.Keys then
			keys = {}

			for _, key in ipairs(replicate.Keys) do
				(keys :: any)[key] = true
			end
		end
	end

	local replicaData = data

	if keys then
		replicaData = {}

		for key in pairs(keys) do
			replicaData[key] = data[key]
		end
	end

	local replica = OwlReplica.New({
		Token = token,
		Data = replicaData,
		Tags = {UserId = plr.UserId},
	})

	replica:ReplicateFor(plr)
	return replica, keys
end

-- > // Func : Session Lost \\ < --

local function onSessionLost(plr: Player, profile: Profile)
	if _profiles[plr] ~= profile then
		return
	end

	_profiles[plr] = nil;
	(profile :: any):_markLost()

	Log:Warn("The data session of %s was opened somewhere else the player is kicked without saving.", plr.Name)
	OwlData.ProfileReleased:Fire(plr, profile)

	if plr.Parent then
		plr:Kick("[Owl] Your data was opened in another server. Please rejoin.")
	end
end

-- > // Func : Load \\ < --

function OwlData.Load(plr: Player, options: LoadOptions)
	assert(typeof(plr) == "Instance" and plr:IsA("Player"), "[Owl - Data] Load expects a Player.")

	local opts = normalizeOptions(options)

	if not _started then
		return Promise.fromEvent(_bootstrapped)
			:timeout(30, "[Owl - Data] OwlData was not bootstrapped after 30s. Is Owl.Start() called ?")
			:andThen(function()
				return OwlData.Load(plr, options)
			end)
	end

	local existing = _profiles[plr]

	if existing then
		if existing.StoreName ~= opts.StoreName then
			return Promise.reject(("[Owl - Data] %s already has a profile in %q: OwlData manages one profile per player."):format(plr.Name, existing.StoreName))
		end

		return Promise.resolve(existing)
	end

	if _pending[plr] then
		return _pending[plr]
	end

	if plr.Parent == nil then
		return Promise.reject("[Owl - Data] The player already left.")
	end

	local backend = _config.Backend
	local key = resolveKey(opts.Key, plr)

	if backend == "DataStore2" and opts.Key ~= nil then
		Log:Warn("Load: Key is ignored with the DataStore2 backend (it always uses the UserId).")
	end

	local adapter = getAdapter(backend, opts.StoreName, opts.Template, opts.Migrations)

	local promise = adapter:Load(plr, key):andThen(function(session)
		if plr.Parent == nil then
			session.Release()
			return Promise.reject("[Owl - Data] The player left before the profile was ready.")
		end

		local replica, replicatedKeys = createReplica(plr, session.Data, opts.Replicate)

		local profile = OwlProfile.new(plr, session, {
			StoreName = opts.StoreName,
			Key = key,
			Template = opts.Template,
			Replica = replica,
			ReplicatedKeys = replicatedKeys,
			Release = OwlData.Release,
		})

		session.Lost:Connect(function()
			onSessionLost(plr, profile)
		end)

		profile.SaveFailed:Connect(function(err)
			OwlData.SaveFailed:Fire(plr, err)
		end)

		_pending[plr] = nil
		_profiles[plr] = profile

		Log:Info("Profile of %s loaded (%s%s).", plr.Name, opts.StoreName, if profile.IsNew then ", new player" else "")

		OwlData.ProfileLoaded:Fire(plr, profile)
		OwlServer._Dispatch("OwlOnProfileLoaded", plr, profile)

		return profile
	end):catch(function(err)
		_pending[plr] = nil

		if plr.Parent == nil then
			Log:Info("Load cancelled for %s (left).", plr.Name)
			return Promise.reject(err)
		end

		Log:Warn("Failed to load the profile of %s: %s", plr.Name, tostring(err))
		OwlData.LoadFailed:Fire(plr, err)

		if _config.KickOnLoadFail ~= false then
			plr:Kick(_config.KickMessage)
		end

		return Promise.reject(err)
	end)

	if promise:getStatus() == Promise.Status.Started then
		_pending[plr] = promise
	end

	OwlServer.AddPlayerWork(plr, promise)
	return promise
end

-- > // Funcs : Access \\ < --

function OwlData.Get(plr: Player): Profile?
	return _profiles[plr]
end

--

function OwlData.Await(plr: Player, timeout: number?)
	local existing = _profiles[plr]

	if existing then
		return Promise.resolve(existing)
	end

	local promise = _pending[plr] or Promise.fromEvent(OwlData.ProfileLoaded, function(loadedPlr: Player)
		return loadedPlr == plr
	end):andThen(function()
		return _profiles[plr]
	end)

	if timeout then
		promise = promise:timeout(timeout, ("[Owl - Data] Await timed out after %gs for %s."):format(timeout, plr.Name))
	end

	return promise
end

-- > // Func : Release \\ < --

function OwlData.Release(plr: Player)
	local releasing = _releasing[plr]

	if releasing then
		return releasing
	end

	local profile = _profiles[plr]

	if not profile then
		return Promise.resolve()
	end

	_profiles[plr] = nil

	local promise = (profile :: any):_release():finally(function()
		_releasing[plr] = nil
	end)

	_releasing[plr] = promise

	Log:Info("Profile of %s released.", plr.Name)
	OwlData.ProfileReleased:Fire(plr, profile)

	return promise
end

-- > // Func : Save All \\ < --

function OwlData.SaveAll()
	local saves = {}

	for _, profile in pairs(_profiles) do
		table.insert(saves, profile:Save())
	end

	return Promise.allSettled(saves)
end

-- > // Func : Bootstrap \\ < --

function OwlData._Bootstrap(owl: any)
	if _started then
		return
	end

	local config = table.clone(DefaultConfig)

	for key, value in pairs(owl.Config.Data or {}) do
		config[key] = value
	end

	_config = config

	getAdapterClass(config.Backend)

	_trove = Trove.new()

	if config.AutoSave ~= false then
		local interval = config.SaveInterval or DefaultConfig.SaveInterval
		local accumulated = 0

		_trove:Connect(RunService.Heartbeat, function(dt: number)
			accumulated += dt

			if accumulated < 1 then
				return
			end

			accumulated = 0
			local now = os.clock()

			for plr, profile in pairs(_profiles) do
				if (profile :: any):_shouldAutoSave(now, interval) then
					profile:Save():catch(function(err)
						Log:Warn("Auto save failed for %s: %s", plr.Name, tostring(err))
					end)
				end
			end
		end)
	end

	_trove:Connect(Players.PlayerRemoving, function(plr: Player)
		task.defer(OwlData.Release, plr)
	end)

	if not _closeBound then
		_closeBound = true

		game:BindToClose(function()
			local releases = {}

			for plr in pairs(_profiles) do
				table.insert(releases, OwlData.Release(plr))
			end

			Promise.allSettled(releases):timeout(CloseTimeout):await()
		end)
	end

	_started = true
	_bootstrapped:Fire()

	Log:Info("OwlData ready (%s, auto save %s).", config.Backend, if config.AutoSave ~= false then ("every %ds"):format(config.SaveInterval) else "off")
end

-- > // Func : Destroy \\ < --

function OwlData._Destroy()
	for plr in pairs(_profiles) do
		OwlData.Release(plr)
	end

	if _trove then
		_trove:Destroy()
		_trove = nil
	end

	table.clear(_pending)
	_started = false
	_config = DefaultConfig
end

return OwlData