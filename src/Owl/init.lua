--!strict
--[[
				Owl - Main
				Registration, lifecycle, reflection and metrics.
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local RunService = game:GetService("RunService")
local Players = game:GetService("Players")

--

local IsServer = RunService:IsServer()
local IsClient = not IsServer

--

local Libs = script.Parent.Libs
local MiddlewareFolder = script.Parent.Middleware

local Promise = require(Libs.Promise)
local Signal = require(Libs.Signal)
local Trove = require(Libs.Trove)
local Timer = require(Libs.Timer)

local OwlShared = require(script.OwlShared)
local OwlComponent = require(script.OwlComponent)
local OwlScheduler = require(script.OwlScheduler)
local OwlProfiler = require(script.OwlProfiler)
local OwlTest = require(script.OwlTest)
local OwlHooks = require(script.OwlHooks)
local OwlError = require(script.OwlError)
local OwlProfileTypes = require(script.OwlData.OwlProfile)

local OwlServer = if IsServer then require(script.OwlServer) else nil
local OwlClient = if IsClient then require(script.OwlClient) else nil

local Log = OwlShared.Logger("Owl")

-- > // Types \\ < --

export type MiddlewareFn = (plr: Player, args: {any}) -> (boolean, ...any)
export type Middleware = {MiddlewareFn}

--

export type GlobalMiddleware = {
	Inbound: Middleware?,
	Outbound: Middleware?,
}

--

export type DataConfig = {
	Backend: ("ProfileStore" | "DataStore2")?,
	AutoSave: boolean?,
	SaveInterval: number?,
	KickOnLoadFail: boolean?,
	KickMessage: string?,
}

export type Profile = OwlProfileTypes.Profile

--

export type StartConfig = {
	Verbose: boolean?,
	InitTimeout: number?,
	StartTimeout: number?,
	ReadyTimeout: number?,
	GlobalMiddleware: GlobalMiddleware?,
	SafePayloads: boolean?,
	Data: DataConfig?,
	Profiler: boolean?,
	DevWarnings: boolean?,
	Tests: TestConfig?,
	Flags: boolean?,
	WarnUnknownHooks: boolean?,
	DebugRemoteNames: boolean?,
}

--

export type LoadOptions = OwlShared.LoadOptions
export type Dependency = string | {Name: string}

--

export type ServiceConfig = {
	Name: string,
	Dependencies: {Dependency}?,
	Middleware: GlobalMiddleware?,
	Client: {[string]: any}?,
	Version: string?,
	OwlInit: ((self: any) -> ())?,
	OwlStart: ((self: any) -> ())?,
	OwlDestroy: ((self: any) -> ())?,
	OwlOnPlayerAdded: ((self: any, plr: Player) -> ())?,
	OwlOnPlayerReady: ((self: any, plr: Player) -> ())?,
	OwlOnPlayerRemoving: ((self: any, plr: Player) -> ())?,
	OwlOnPlayerReadyTimeout: ((self: any, plr: Player, seconds: number) -> ())?,
	OwlOnCharacterAdded: ((self: any, plr: Player, char: Model) -> ())?,
	OwlOnCharacterRemoving: ((self: any, plr: Player, char: Model) -> ())?,
	OwlOnSpawnReady: ((self: any, plr: Player, char: Model) -> ())?,
	OwlOnProfileLoaded: ((self: any, plr: Player, profile: any) -> ())?,
	[string]: any,
}

--

export type ControllerConfig = {
	Name: string,
	Dependencies: {Dependency}?,
	Version: string?,
	OwlInit: ((self: any) -> ())?,
	OwlStart: ((self: any) -> ())?,
	OwlDestroy: ((self: any) -> ())?,
	OwlOnCharacterAdded: ((self: any, char: Model) -> ())?,
	OwlOnCharacterRemoving: ((self: any, char: Model) -> ())?,
	OwlOnPlayerCharacterReady: ((self: any, plr: Player, char: Model) -> ())?,
	OwlOnLocalPlayerReady: ((self: any, plr: Player) -> ())?,
	OwlOnPlayerLeft: ((self: any, plr: Player) -> ())?,
	[string]: any,
}

--

export type RegisteredService = {[string]: any}
export type RegisteredController = {[string]: any}
export type ServiceProxy = {[string]: any}

--

export type FrameworkState = "Idle" | "Starting" | "Started" | "Failed"
export type ItemState = "Pending" | "Initializing" | "Initialized" | "Starting" | "Running" | "Started" | "Failed"

--

export type ItemMetrics = {
	State: ItemState,
	Started: boolean,
	InitTime: number?,
	StartTime: number?,
	MemoryKb: number?,
	Error: string?,
}

--

export type ServiceInfo = {
	Name: string,
	Dependencies: {string},
	State: ItemState,
	Started: boolean,
	InitTime: number?,
	StartTime: number?,
	Hooks: {string},
	ClientRemotes: {string},
	Memory: number?,
	Error: string?,
	Version: string,
}

--

export type ControllerInfo = {
	Name: string,
	Dependencies: {string},
	State: ItemState,
	Started: boolean,
	InitTime: number?,
	StartTime: number?,
	Hooks: {string},
	Memory: number?,
	Error: string?,
	Version: string,
}

--

export type MetricsSummary = {
	Services: number,
	ServicesStarted: number,
	Controllers: number,
	ControllersStarted: number,
	Failed: number,
	ComponentClasses: number,
	ComponentInstances: number,
	Signals: number,
	Properties: number,
	Actions: number,
	AverageInitTime: number,
	AverageStartTime: number,
	MemoryMb: number,
	SchedulerBudgetMs: number,
	SchedulerAverageFrameMs: number,
}

--

export type ServiceMetrics = {
	State: ItemState,
	Init: number?,
	Start: number?,
	Memory: number?,
	Signals: number,
	Properties: number,
	Functions: number,
}

--

export type ControllerMetrics = {
	State: ItemState,
	Init: number?,
	Start: number?,
	Memory: number?,
}

--

export type RateLimitOption = number | {[string]: any}

export type RemoteOptions = {
	Args: {any}?,
	Returns: {any}?,
	RateLimit: RateLimitOption?,
	Inbound: Middleware?,
	Outbound: Middleware?,
}

--

export type SignalOptions = {
	Unreliable: boolean?,
	Args: {any}?,
	RateLimit: RateLimitOption?,
	Inbound: Middleware?,
	Outbound: Middleware?,
}

export type ClientError = OwlError.OwlError

--

export type HintContext = "Require" | "OwlInit" | "OwlStart" | "OwlDestroy" | "Hook" | "Remote" | "Component" | "Middleware"

--

export type ServiceBase = {
	Name: string,
	Trove: any,
	Client: {[string]: any},
	GetService: (self: any, name: string) -> any,
	CreateLocalSignal: (self: any) -> any,
	Destroy: (self: any) -> (),
}

export type ControllerBase = {
	Name: string,
	Trove: any,
	GetService: (self: any, name: string) -> any,
	GetController: (self: any, name: string) -> any,
	CreateLocalSignal: (self: any) -> any,
	Destroy: (self: any) -> (),
}

--

export type ServerSignal = {
	Fire: (self: any, plr: Player, ...any) -> (),
	FireAll: (self: any, ...any) -> (),
	FireExcept: (self: any, ignore: Player, ...any) -> (),
	FireFor: (self: any, players: {Player}, ...any) -> (),
	FireFilter: (self: any, predicate: (plr: Player, ...any) -> boolean, ...any) -> (),
	Connect: (self: any, fn: (plr: Player, ...any) -> ()) -> any,
}

export type ServerProperty<T> = {
	Set: (self: any, value: T) -> (),
	SetFor: (self: any, plr: Player, value: T) -> (),
	SetForList: (self: any, players: {Player}, value: T) -> (),
	SetFilter: (self: any, predicate: (plr: Player, value: T) -> boolean, value: T) -> (),
	ClearFor: (self: any, plr: Player) -> (),
	Get: (self: any) -> T,
	GetFor: (self: any, plr: Player) -> T,
}

--

export type ClientSignal = {
	Connect: (self: any, fn: (...any) -> ()) -> any,
	Fire: (self: any, ...any) -> (),
}

export type ClientProperty<T> = {
	Get: (self: any) -> T,
	Observe: (self: any, fn: (value: T) -> ()) -> any,
	Changed: any,
}

export type TestConfig = OwlTest.TestConfig

-- > // Constants \\ < --

local DefaultConfig: StartConfig = {
	Verbose = false,
	InitTimeout = 30,
	StartTimeout = 0,
	ReadyTimeout = 60,
	GlobalMiddleware = {
		Inbound = {},
		Outbound = {},
	},
	SafePayloads = true,
	Data = {
		Backend = "ProfileStore",
		AutoSave = true,
		SaveInterval = 60,
		KickOnLoadFail = true,
	},
	Profiler = false,
	DevWarnings = RunService:IsStudio(),
	Tests = nil,
	Flags = false,
	WarnUnknownHooks = true,
	DebugRemoteNames = false,
}

--

local ConfigKeys = {
	Verbose = true,
	InitTimeout = true,
	StartTimeout = true,
	ReadyTimeout = true,
	GlobalMiddleware = true,
	SafePayloads = true,
	Data = true,
	Profiler = true,
	DevWarnings = true, 
	Tests = true,
	Flags = true,
	WarnUnknownHooks = true,
	DebugRemoteNames = true,
}

--

local ServiceHookNames = {
	"OwlInit", "OwlStart", "OwlDestroy",
	"OwlOnPlayerAdded", "OwlOnPlayerReady", "OwlOnPlayerRemoving",
	"OwlOnCharacterAdded", "OwlOnCharacterRemoving",
	"OwlOnSpawnReady", "OwlOnProfileLoaded", "OwlOnPlayerReadyTimeout",
}

local ControllerHookNames = {
	"OwlInit", "OwlStart", "OwlDestroy",
	"OwlOnCharacterAdded", "OwlOnCharacterRemoving",
	"OwlOnPlayerCharacterReady", "OwlOnLocalPlayerReady", "OwlOnPlayerLeft",
}

-- > // States \\ < --

local _state: FrameworkState = "Idle"
local _services: {[string]: RegisteredService} = {}
local _controllers: {[string]: RegisteredController} = {}
local _metrics: {[string]: ItemMetrics} = {}
local _order: {string} = {}
local _loadRoots: {Instance} = {}
local _onStartSignal = Signal.new()
local _overrides: {Service: {[string]: any}, Controller: {[string]: any}} = {Service = {}, Controller = {}}
local _initializing: string? = nil
local _warnedEarly: {[string]: boolean} = {}
local SlowInitWarnAfter = 2

-- > // Owl \\ < --

local Owl = {}

Owl.Version = "1.2.1"
Owl.Config = OwlShared.DeepClone(DefaultConfig) :: StartConfig

Owl.Util = {
	-- > // Core libs \\ < --
	Signal = Signal,
	Promise = Promise,
	Trove = Trove,
	Timer = Timer,
	Option = require(Libs.Option),
	TableUtil = require(Libs.TableUtil),
	EnumList = require(Libs.EnumList),
	Symbol = require(Libs.Symbol),
	Streamable = require(Libs.Streamable),
	KnitComponent = require(Libs.Component), -- > // Sleitnick's Component, for projects migrating from Knit
	Input = if IsClient then require(Libs.Input) else nil,

	-- > // Owl modules \\ < --
	TypeChecker = require(MiddlewareFolder.TypeChecker),
	RateLimiter = require(MiddlewareFolder.RateLimiter),
	Component = OwlComponent,
	Scheduler = OwlScheduler,
	Profiler = OwlProfiler,
	Flags = require(script.OwlFlag),
	Replica = require(Libs.OwlReplica),
	ListenerGroup = require(Libs.OwlReplica.ListenerGroup),
	Logger = OwlShared.Logger,
	Data = if IsServer then require(script.OwlData) else nil,
	Action = if IsClient then require(script.OwlAction) else nil,
}

Owl.Hooks = OwlHooks
Owl.Hints = require(script.OwlHints)
Owl.Test = OwlTest
OwlTest._Bind(Owl)

-- > // Func : Get Metrics Entry \\ < --

local function getMetrics(name: string): ItemMetrics
	local metrics = _metrics[name]

	if not metrics then
		metrics = {State = "Pending", Started = false}
		_metrics[name] = metrics
	end

	return metrics
end

-- > // Func : Unknown Item Error \\ < --

local function unknownItemError(kind: string, name: string, registry: {[string]: any})
	local names = {}

	for key in pairs(registry) do
		table.insert(names, key)
	end

	table.sort(names)

	local suggestion = OwlShared.ClosestMatch(tostring(name), names)
	local hint = if suggestion then (" Did you mean %q ?"):format(suggestion) else ""

	error(("[Owl] %s %q does not exist.%s"):format(kind, tostring(name), hint), 3)
end

-- > // Func : Normalize Dependencies \\ < --

local function normalizeDependencies(owner: string, deps: any): {string}
	local result: {string} = {}

	if deps == nil then
		return result
	end

	if type(deps) ~= "table" then
		error(("[Owl] %q: Dependencies must be a table."):format(owner), 3)
	end

	for i, dep in ipairs(deps) do
		if type(dep) == "string" then
			table.insert(result, dep)
		elseif type(dep) == "table" and type(dep.Name) == "string" then
			table.insert(result, dep.Name)
		else
			error(("[Owl] %q: Dependencies[%d] must be a name or a service/controller table."):format(owner, i), 3)
		end
	end

	return result
end

-- > // Func : Get Components \\ < --

function Owl.Util.GetComponents(tag: string): {any}
	return OwlComponent.GetAllByTag(tag)
end

-- > // Func : Early Access \\ < --

local function checkEarlyAccess(kind: string, name: string)
	if not (Owl.Config.DevWarnings and _state == "Starting" and _initializing and _initializing ~= name) then
		return
	end

	local metrics = _metrics[name]

	if not metrics or metrics.State ~= "Pending" then
		return
	end

	local key = (_initializing :: string) .. ">" .. name

	if _warnedEarly[key] then
		return
	end

	_warnedEarly[key] = true
	Log:Warn("%q uses the %s %q in its OwlInit but %q is not initialized yet. Add it to Dependencies = { %q } so its OwlInit runs first.", _initializing, kind, name, name, name)
end

-- > // Func : Create Service \\ < --

function Owl.CreateService<T>(config: T): T & ServiceBase
	local service = config :: any

	assert(IsServer, "[Owl] CreateService can only be called on the server.")
	assert(type(service) == "table", "[Owl] CreateService expects a table.")
	assert(type(service.Name) == "string" and #service.Name > 0, "[Owl] Service must have a non empty Name.")
	assert(_state == "Idle", ("[Owl] Cannot create service %q: services must be created before Owl.Start()."):format(service.Name))
	assert(not _services[service.Name], ("[Owl] A service named %q is already registered."):format(service.Name))
	assert(service.Client == nil or type(service.Client) == "table", ("[Owl] Service %q: Client must be a table."):format(service.Name))

	service.Dependencies = normalizeDependencies(service.Name, service.Dependencies)
	service.Middleware = {
		Inbound = (service.Middleware and service.Middleware.Inbound) or {},
		Outbound = (service.Middleware and service.Middleware.Outbound) or {},
	}
	service.Client = service.Client or {}

	_services[service.Name] = service
	Log:Info("Service %q registered.", service.Name)

	return service
end

-- > // Func : Create Controller \\ < --

function Owl.CreateController<T>(config: T): T & ControllerBase
	local controller = config :: any
	assert(IsClient, "[Owl] CreateController can only be called on the client.")
	assert(type(controller) == "table", "[Owl] CreateController expects a table.")
	assert(type(controller.Name) == "string" and #controller.Name > 0, "[Owl] Controller must have a non empty Name.")
	assert(_state == "Idle", ("[Owl] Cannot create controller %q: controllers must be created before Owl.Start()."):format(controller.Name))
	assert(not _controllers[controller.Name], ("[Owl] A controller named %q is already registered."):format(controller.Name))

	controller.Dependencies = normalizeDependencies(controller.Name, controller.Dependencies)

	_controllers[controller.Name] = controller
	Log:Info("Controller %q registered.", controller.Name)

	return controller
end

-- > // Func : Get Service \\ < --

function Owl.GetService(name: string): any
	local override = _overrides.Service[name]

	if override ~= nil then
		return override
	end

	local service = _services[name]

	if service then
		if IsServer then
			checkEarlyAccess("service", name)
		end

		return service
	end

	if IsClient and (_state == "Idle" or _state == "Starting") then
		error(("[Owl] Service %q is not reachable yet: on the client, services exist once Owl.Start() has bootstrapped. Use them from OwlInit / OwlStart or after Owl.OnStart()."):format(tostring(name)), 2)
	end

	unknownItemError("Service", name, _services)
	return nil
end

-- > // Func : Get Controller \\ < --

function Owl.GetController(name: string): any
	assert(IsClient, "[Owl] GetController can only be called on the client.")

	local override = _overrides.Controller[name]

	if override ~= nil then
		return override
	end

	local controller = _controllers[name]

	if controller then
		checkEarlyAccess("controller", name)
		return controller
	end

	unknownItemError("Controller", name, _controllers)
	return nil
end

-- > // Func : Set Override \\ < --

function Owl._SetOverride(kind: "Service" | "Controller", name: string, value: any)
	_overrides[kind][name] = value
end

-- > // Funcs : Remote options \\ < --

local SignalOptionKeys = {
	Unreliable = true, Args = true, RateLimit = true, Inbound = true, Outbound = true,
	unreliable = true, inbound = true, outbound = true,
}

local RemoteOptionKeys = {Args = true, Returns = true, RateLimit = true, Inbound = true, Outbound = true}
local PropertyOptionKeys = {Inbound = true, Outbound = true, inbound = true, outbound = true}

--

local function checkRemoteOptions(context: string, opts: {[string]: any}, allowed: {[string]: boolean})
	OwlShared.WarnUnknownKeys(opts, allowed, context, Log)
	assert(opts.Args == nil or type(opts.Args) == "table", ("[Owl] %s: Args must be a table of schemas."):format(context))
	assert(opts.Returns == nil or type(opts.Returns) == "table", ("[Owl] %s: Returns must be a table of schemas."):format(context))
	assert(opts.RateLimit == nil or (type(opts.RateLimit) == "number" and opts.RateLimit > 0) or type(opts.RateLimit) == "table", ("[Owl] %s: RateLimit must be a positive number (calls per second) or RateLimiter options."):format(context))
end

-- > // Func : Remote \\ < --

function Owl.Remote<A..., R...>(fn: (any, Player, A...) -> R..., opts: RemoteOptions?): (any, Player, A...) -> R...
	assert(type(fn) == "function", "[Owl] Owl.Remote expects a function as first argument.")

	local o = (opts or {}) :: any
	checkRemoteOptions("Owl.Remote", o, RemoteOptionKeys)

	return ({
		_owlType = "Function",
		_fn = fn,
		_args = o.Args,
		_returns = o.Returns,
		_rateLimit = o.RateLimit,
		_inbound = o.Inbound or {},
		_outbound = o.Outbound or {},
	} :: any)
end

-- > // Func : Create Signal \\ < --

function Owl.CreateSignal(opts: SignalOptions?): ServerSignal
	local o = (opts or {}) :: any
	checkRemoteOptions("Owl.CreateSignal", o, SignalOptionKeys)

	return ({
		_owlType = "Signal",
		_unreliable = (o.Unreliable or o.unreliable) == true,
		_args = o.Args,
		_rateLimit = o.RateLimit,
		_inbound = o.Inbound or o.inbound or {},
		_outbound = o.Outbound or o.outbound or {},
	} :: any)
end

-- > // Func : Create Property \\ < --

function Owl.CreateProperty<T>(initialValue: T, opts: {Inbound: Middleware?, Outbound: Middleware?}?): ServerProperty<T>
	local o = (opts or {}) :: any
	OwlShared.WarnUnknownKeys(o, PropertyOptionKeys, "Owl.CreateProperty", Log)

	return ({
		_owlType = "Property",
		_initial = initialValue,
		_inbound = o.Inbound or o.inbound or {},
		_outbound = o.Outbound or o.outbound or {},
	} :: any)
end

-- > // Funcs : Client errors \\ < --

Owl.Errors = OwlError.Codes

--

function Owl.ClientError(code: string, message: string?, data: any?): ClientError
	return OwlError.new(code, message, data)
end

--

function Owl.IsClientError(value: any): boolean
	return OwlError.Is(value)
end

-- > // Func : Load Folder \\ < --

local function loadFolder(folder: Instance, options: LoadOptions?): {any}
	if not table.find(_loadRoots, folder) then
		table.insert(_loadRoots, folder)
	end

	local loaded = OwlShared.LoadModules(folder, options, Log)
	local results = table.create(#loaded)

	for i, entry in ipairs(loaded) do
		results[i] = entry.Result
	end

	return results
end

-- > // Func : Add Services \\ < --

function Owl.AddServices(folder: Instance, options: LoadOptions?): {any}
	assert(IsServer, "[Owl] AddServices can only be called on the server.")
	assert(_state == "Idle", "[Owl] AddServices must be called before Owl.Start().")

	return loadFolder(folder, options)
end

-- > // Func : Add Controllers \\ < --

function Owl.AddControllers(folder: Instance, options: LoadOptions?): {any}
	assert(IsClient, "[Owl] AddControllers can only be called on the client.")
	assert(_state == "Idle", "[Owl] AddControllers must be called before Owl.Start().")

	return loadFolder(folder, options)
end

-- > // Func : Add Components \\ < --

function Owl.AddComponents(folder: Instance, options: LoadOptions?): {any}
	local results = loadFolder(folder, options)

	if OwlComponent._IsAutoWatch() then
		OwlComponent.WatchAll(Log)
	end

	return results
end

-- > // Func : Spawn Plr \\ < --

function Owl.SpawnPlr(plr: Player, char: Model?, opts: {ResetGui: boolean?, ResetBackpack: boolean?}?)
	assert(IsServer, "[Owl] SpawnPlr can only be called on the server.")
	assert(_state == "Started", "[Owl] SpawnPlr can only be called once Owl.Start() has resolved.")
	;(OwlServer :: any).SpawnPlr(plr, char, opts)
end

-- > // Funcs : Player sessions \\ < --

export type SessionInfo = {
	Token: string,
	JoinedAt: number,
	JobId: string,
}

--

local function resolvePlayer(plr: Player?, context: string): Player
	if plr == nil and not IsServer then
		plr = Players.LocalPlayer
	end

	assert(
		typeof(plr) == "Instance" and (plr :: Instance):IsA("Player"),
		("[Owl] %s expects a Player%s. Got: %s"):format(context, if IsServer then "" else " (or nothing for the local player)", typeof(plr))
	)

	return plr :: Player
end

--

function Owl.GetSessionInfo(plr: Player?): SessionInfo?
	local target = resolvePlayer(plr, "GetSessionInfo")

	if IsServer then
		return (OwlServer :: any).GetSessionInfo(target)
	end

	return (OwlClient :: any).GetSessionInfo(target)
end

--

function Owl.GetPlrToken(plr: Player?): string?
	local info = Owl.GetSessionInfo(plr)
	return if info then info.Token else nil
end

--

function Owl.GetPlrByToken(token: string): Player?
	if IsServer then
		return (OwlServer :: any).GetPlrByToken(token)
	end

	return (OwlClient :: any).GetPlrByToken(token)
end

-- > // Funcs : Player readiness \\ < --

function Owl.IsPlayerReady(plr: Player?): boolean
	local target = resolvePlayer(plr, "IsPlayerReady")

	if IsServer then
		return (OwlServer :: any).IsPlayerReady(target)
	end

	return target:GetAttribute("OwlReady") == true
end

--

function Owl.WaitForPlayerReady(plr: Player?)
	local target = resolvePlayer(plr, "WaitForPlayerReady")

	if IsServer then
		return (OwlServer :: any).WaitForPlayerReady(target)
	end

	return (OwlClient :: any).WaitForPlayerReady(target)
end

--

function Owl.AddPlayerWork(plr: Player, work: any)
	assert(IsServer, "[Owl] AddPlayerWork can only be called on the server.")
	assert(Promise.is(work), "[Owl] AddPlayerWork expects a Promise.")
	;(OwlServer :: any).AddPlayerWork(plr, work)
end

-- > // Func : Wait For Profile \\ < --

function Owl.WaitForProfile(token: string?)
	assert(IsClient, "[Owl] WaitForProfile is client only. On the server use Owl.Util.Data.Get(plr) / Await(plr).")

	return Promise.new(function(resolve)
		Owl.Util.Replica.ReplicaOfClassCreated(token or "OwlProfile", function(replica)
			resolve(replica)
		end)
	end)
end

-- > // Func : Apply Config \\ < --

local function applyConfig(startConfig: StartConfig?)
	local config = OwlShared.DeepClone(Owl.Config) :: any

	if startConfig ~= nil then
		assert(type(startConfig) == "table", "[Owl] Owl.Start expects a table (or nothing).")
		OwlShared.WarnUnknownKeys(startConfig, ConfigKeys, "Owl.Start", Log)

		for key, value in pairs(startConfig :: any) do
			if key == "Data" or key == "GlobalMiddleware" then
				assert(type(value) == "table", ("[Owl] Owl.Start: %s must be a table."):format(key))

				for subKey, subValue in pairs(value) do
					config[key][subKey] = subValue
				end
			elseif ConfigKeys[key] then
				config[key] = value
			end
		end
	end

	Owl.Config = config
end

-- > // Funcs : Require Missing Dependencies \\ < --

local function findNestedModule(name: string): ModuleScript?
	for _, root in ipairs(_loadRoots) do
		for _, descendant in ipairs(root:GetDescendants()) do
			if descendant:IsA("ModuleScript") and descendant.Name == name then
				return descendant
			end
		end
	end

	return nil
end

--

local function requireMissingDependencies(registry: {[string]: any})
	local tried: {[string]: boolean} = {}

	while true do
		local missing: {string} = {}

		for _, item in pairs(registry) do
			for _, dependency in ipairs(item.Dependencies or {}) do
				if registry[dependency] == nil and not tried[dependency] and not table.find(missing, dependency) then
					table.insert(missing, dependency)
				end
			end
		end

		if #missing == 0 then
			return
		end

		for _, name in ipairs(missing) do
			tried[name] = true

			local module = findNestedModule(name)

			if module then
				local ok, err = pcall(require, module)

				if ok then
					Log:Info("Loaded %q from %q because another module depends on it.", name, module:GetFullName())
				else
					Log:Warn("%q is a dependency but its module failed to load: %s", name, OwlShared.Hint(tostring(err), "Require"))
				end
			end
		end
	end
end

-- > // Func : Start \\ < --

function Owl.Start(startConfig: StartConfig?)
	assert(_state ~= "Starting" and _state ~= "Started", "[Owl] Owl.Start() has already been called.")
	assert(_state ~= "Failed", "[Owl] A previous Owl.Start() failed. Call Owl.Destroy() before starting again.")

	requireMissingDependencies(if IsServer then _services else _controllers)
	_state = "Starting"
	applyConfig(startConfig)

	OwlShared.InjectConfig(Owl.Config)
	OwlProfiler._Configure(Owl.Config.Profiler == true)
	OwlHooks._Init(Owl)

	local startedAt = os.clock()
	local registry: {[string]: any} = if IsServer then _services else _controllers

	return Promise.new(function(resolve)
		local sorted, sortErr = OwlShared.TopologicalSort(registry)

		if sortErr then
			error(sortErr, 0)
		end

		_order = sorted

		local items = {}

		for _, name in ipairs(sorted) do
			table.insert(items, registry[name])
			getMetrics(name)
		end

		if IsServer then
			(OwlServer :: any).Bootstrap(Owl)
		else
			(OwlClient :: any).Bootstrap(Owl):expect()
		end

		Log:Info("OwlInit phase (%d item(s))...", #items)

		OwlShared.RunSequential(items, function(item)
			local metrics = getMetrics(item.Name)
			metrics.State = "Initializing"
			_initializing = item.Name

			local slowWarning: thread? = nil

			if Owl.Config.DevWarnings then
				slowWarning = task.delay(SlowInitWarnAfter, function()
					Log:Warn("OwlInit of %q is still running after %ds: avoid yielding in OwlInit (DataStores, WaitForChild, HTTP...), do it in OwlStart.", item.Name, SlowInitWarnAfter)
				end)
			end

			local memBefore = collectgarbage("count")
			local clockBefore = os.clock()
			local ok, err = true, nil

			if type(item.OwlInit) == "function" then
				ok, err = xpcall(item.OwlInit, debug.traceback, item)
			end

			if slowWarning then
				pcall(task.cancel, slowWarning)
			end

			_initializing = nil

			if not ok then
				error(err, 0)
			end

			metrics.InitTime = (os.clock() - clockBefore) * 1000
			metrics.MemoryKb = math.max(0, collectgarbage("count") - memBefore)
			metrics.State = "Initialized"
		end, "OwlInit", Owl.Config.InitTimeout or 30):expect()

		Log:Info("OwlStart phase (%d item(s))...", #items)

		OwlShared.RunSpawned(items, function(item)
			local metrics = getMetrics(item.Name)
			metrics.State = "Starting"
			metrics.Started = true

			local clockBefore = os.clock()

			if type(item.OwlStart) == "function" then
				item:OwlStart()
			end

			metrics.StartTime = (os.clock() - clockBefore) * 1000
			metrics.State = "Started"
		end, "OwlStart", Owl.Config.StartTimeout or 0, function(item, err)
			local metrics = getMetrics(item.Name)
			metrics.State = "Failed"
			metrics.Error = err
		end, Log)

		for _, item in ipairs(items) do
			local metrics = getMetrics(item.Name)

			if metrics.State == "Starting" then
				metrics.State = "Running"
			end
		end

		_state = "Started"

		if IsServer then
			(OwlServer :: any).StartLifecycle(Owl)
		else
			(OwlClient :: any).StartLifecycle(Owl)
		end

		OwlComponent._SetAutoWatch(true)
		OwlComponent.WatchAll(Log)

		if Owl.Config.WarnUnknownHooks ~= false then
			pcall(OwlHooks._ValidateNames)
		end

		table.freeze(Owl.Config)

		print(("[Owl] v%s started on the %s: %d %s in %.1fms."):format(
			Owl.Version,
			if IsServer then "server" else "client",
			#items,
			if IsServer then "service(s)" else "controller(s)",
			(os.clock() - startedAt) * 1000
		))

		_onStartSignal:Fire()

		if Owl.Config.Tests then
			task.spawn(OwlTest._RunConfigured, Owl.Config.Tests)
		end

		resolve()
	end):catch(function(err)
		_state = "Failed"
		return Promise.reject(err)
	end)
end

-- > // Func : On Start \\ < --

function Owl.OnStart()
	if _state == "Started" then
		return Promise.resolve()
	end

	return Promise.fromEvent(_onStartSignal)
end

-- > // Funcs : State \\ < --

function Owl.IsStarted(): boolean
	return _state == "Started"
end

--

function Owl.GetState(): FrameworkState
	return _state
end

-- > // Func : Destroy \\ < --

function Owl.Destroy()
	if _state == "Idle" then
		return
	end

	local registry: {[string]: any} = if IsServer then _services else _controllers

	for i = #_order, 1, -1 do
		local item = registry[_order[i]]

		if item then
			if type(item.OwlDestroy) == "function" then
				local ok, err = xpcall(item.OwlDestroy, debug.traceback, item)

				if not ok then
					Log:Warn("Error in OwlDestroy of %q:\n%s", item.Name, OwlShared.Hint(tostring(err), "OwlDestroy"))
				end
			end

			if item._trove then
				item._trove:Destroy()
			end
		end
	end

	OwlComponent._SetAutoWatch(false)
	OwlComponent._StopAll()
	OwlScheduler._Destroy()
	OwlProfiler._Destroy()
	OwlHooks._Destroy()

	if IsServer then
		(OwlServer :: any).Destroy()
		Owl.Util.Data._Destroy()
	else
		(OwlClient :: any).Destroy()
		Owl.Util.Action._DestroyAll()
	end

	Owl.Util.Flags._Destroy()
	OwlShared.Destroy()

	table.clear(_services)
	table.clear(_controllers)
	table.clear(_metrics)
	table.clear(_order)
	table.clear(_overrides.Service)
	table.clear(_overrides.Controller)
	table.clear(_warnedEarly)
	table.clear(_loadRoots)

	_onStartSignal:Destroy()
	_onStartSignal = Signal.new()

	Owl.Config = OwlShared.DeepClone(DefaultConfig)
	_state = "Idle"
end

-- > // Func : Inject Client Proxy \\ < --

function Owl._InjectClientServiceProxy(name: string, proxy: ServiceProxy)
	assert(IsClient, "[Owl] _InjectClientServiceProxy can only be called on the client.")
	assert(not _services[name], ("[Owl] Service proxy %q already injected."):format(name))
	_services[name] = proxy
end

-- > // Funcs : Registries \\ < --

function Owl._GetServiceRegistry(): {[string]: RegisteredService}
	return _services
end

--

function Owl._GetControllerRegistry(): {[string]: RegisteredController}
	assert(IsClient, "[Owl] _GetControllerRegistry can only be called on the client.")
	return _controllers
end

--

function Owl._GetInitOrder(): {string}
	return _order
end

-- > // [Reflection] \\ < --

Owl.Reflection = {}

--

local function sortedKeys(tbl: {[string]: any}): {string}
	local keys = {}

	for key in pairs(tbl) do
		table.insert(keys, key)
	end

	table.sort(keys)
	return keys
end

--

local function presentHooks(item: any, hookNames: {string}): {string}
	local hooks = {}

	for _, hookName in ipairs(hookNames) do
		if type(item[hookName]) == "function" then
			table.insert(hooks, hookName)
		end
	end

	return hooks
end

-- > // [Reflection] Func : Get Services \\ < --

function Owl.Reflection.GetServices(): {string}
	assert(IsServer, "[Owl] Reflection.GetServices can only be called on the server.")
	return sortedKeys(_services)
end

-- > // [Reflection] Func : Get Service Info \\ < --

function Owl.Reflection.GetServiceInfo(name: string): ServiceInfo?
	assert(IsServer, "[Owl] Reflection.GetServiceInfo can only be called on the server.")

	local service = _services[name]
	if not service then return nil end

	local metrics = getMetrics(name)

	return {
		Name = service.Name,
		Dependencies = service.Dependencies,
		State = metrics.State,
		Started = metrics.Started,
		InitTime = metrics.InitTime,
		StartTime = metrics.StartTime,
		Hooks = presentHooks(service, ServiceHookNames),
		ClientRemotes = if type(service.Client) == "table" then sortedKeys(service.Client) else {},
		Memory = metrics.MemoryKb,
		Error = metrics.Error,
		Version = service.Version or "1.0.0",
	}
end

-- > // [Reflection] Func : Get Controllers \\ < --

function Owl.Reflection.GetControllers(): {string}
	assert(IsClient, "[Owl] Reflection.GetControllers can only be called on the client.")
	return sortedKeys(_controllers)
end

-- > // [Reflection] Func : Get Controller Info \\ < --

function Owl.Reflection.GetControllerInfo(name: string): ControllerInfo?
	assert(IsClient, "[Owl] Reflection.GetControllerInfo can only be called on the client.")

	local controller = _controllers[name]
	if not controller then return nil end

	local metrics = getMetrics(name)

	return {
		Name = controller.Name,
		Dependencies = controller.Dependencies,
		State = metrics.State,
		Started = metrics.Started,
		InitTime = metrics.InitTime,
		StartTime = metrics.StartTime,
		Hooks = presentHooks(controller, ControllerHookNames),
		Memory = metrics.MemoryKb,
		Error = metrics.Error,
		Version = controller.Version or "1.0.0",
	}
end

-- > // [Reflection] Func : Get Components \\ < --

function Owl.Reflection.GetComponents(): {string}
	local seen: {[string]: boolean} = {}

	for componentClass in pairs(OwlComponent._GetRegistry()) do
		local class = componentClass :: any

		if class._allowed and type(class._tag) == "string" then
			seen[class._tag] = true
		end
	end

	return sortedKeys(seen)
end

-- > // [Reflection] Func : Get Actions \\ < --

function Owl.Reflection.GetActions(): {string}
	local Action = Owl.Util.Action
	if not Action then return {} end

	return sortedKeys(Action._GetRegistry())
end

-- > // [Reflection] Func : Collect Remotes \\ < --

local function collectRemotesByKind(kind: "Signal" | "Property"): {string}
	assert(IsServer, "[Owl] Reflection.GetSignals / GetProperties are only available on the server.")

	local result = {}

	for serviceName, service in pairs(_services) do
		local kinds = service._remoteKinds

		if kinds then
			for key, remoteKind in pairs(kinds) do
				if remoteKind == kind then
					table.insert(result, serviceName .. "." .. key)
				end
			end
		end
	end

	table.sort(result)
	return result
end

-- > // [Reflection] Funcs : Signals / Properties \\ < --

function Owl.Reflection.GetSignals(): {string}
	return collectRemotesByKind("Signal")
end

--

function Owl.Reflection.GetProperties(): {string}
	return collectRemotesByKind("Property")
end

-- > // [Metrics] \\ < --

Owl.Metrics = {}

-- > // [Metrics] Func : Get Summary \\ < --

function Owl.Metrics.GetSummary(): MetricsSummary
	local serviceCount, servicesStarted = 0, 0
	local controllerCount, controllersStarted = 0, 0
	local failed = 0
	local initSum, initCount = 0, 0
	local startSum, startCount = 0, 0
	local signals, properties = 0, 0

	local function accumulate(name: string): boolean
		local m = _metrics[name]
		if not m then return false end

		if m.State == "Failed" then failed += 1 end
		if m.InitTime then initSum += m.InitTime; initCount += 1 end
		if m.StartTime then startSum += m.StartTime; startCount += 1 end

		return m.Started and m.State ~= "Failed"
	end

	if IsServer then
		for name, service in pairs(_services) do
			serviceCount += 1

			local kinds = service._remoteKinds
			if kinds then
				for _, kind in pairs(kinds) do
					if kind == "Signal" then
						signals += 1
					elseif kind == "Property" then
						properties += 1
					end
				end
			end

			if accumulate(name) then servicesStarted += 1 end
		end
	else
		for name in pairs(_controllers) do
			controllerCount += 1
			if accumulate(name) then controllersStarted += 1 end
		end
	end

	local componentClasses, componentInstances = 0, 0

	for componentClass, instances in pairs(OwlComponent._GetRegistry()) do
		if (componentClass :: any)._allowed then
			componentClasses += 1

			for _ in pairs(instances) do
				componentInstances += 1
			end
		end
	end

	local actionsCount = 0

	if Owl.Util.Action then
		for _ in pairs(Owl.Util.Action._GetRegistry()) do
			actionsCount += 1
		end
	end

	local schedulerStats = OwlScheduler:GetStats()

	return {
		Services = serviceCount,
		ServicesStarted = servicesStarted,
		Controllers = controllerCount,
		ControllersStarted = controllersStarted,
		Failed = failed,
		ComponentClasses = componentClasses,
		ComponentInstances = componentInstances,
		Signals = signals,
		Properties = properties,
		Actions = actionsCount,
		AverageInitTime = if initCount > 0 then initSum / initCount else 0,
		AverageStartTime = if startCount > 0 then startSum / startCount else 0,
		MemoryMb = collectgarbage("count") / 1024,
		SchedulerBudgetMs = schedulerStats.BudgetMs,
		SchedulerAverageFrameMs = schedulerStats.AverageFrameMs,
	}
end

-- > // [Metrics] Func : Get Service Metrics \\ < --

function Owl.Metrics.GetServiceMetrics(name: string): ServiceMetrics?
	assert(IsServer, "[Owl] Metrics.GetServiceMetrics can only be called on the server.")

	local service = _services[name]
	if not service then return nil end

	local signals, properties, functions = 0, 0, 0

	if service._remoteKinds then
		for _, kind in pairs(service._remoteKinds) do
			if kind == "Signal" then
				signals += 1
			elseif kind == "Property" then
				properties += 1
			elseif kind == "Function" then
				functions += 1
			end
		end
	end

	local m = getMetrics(name)

	return {
		State = m.State,
		Init = m.InitTime,
		Start = m.StartTime,
		Memory = m.MemoryKb,
		Signals = signals,
		Properties = properties,
		Functions = functions,
	}
end

-- > // [Metrics] Func : Get Controller Metrics \\ < --

function Owl.Metrics.GetControllerMetrics(name: string): ControllerMetrics?
	assert(IsClient, "[Owl] Metrics.GetControllerMetrics can only be called on the client.")

	if not _controllers[name] then return nil end

	local m = getMetrics(name)

	return {
		State = m.State,
		Init = m.InitTime,
		Start = m.StartTime,
		Memory = m.MemoryKb,
	}
end

return Owl