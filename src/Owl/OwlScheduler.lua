--!strict
--[[
				Owl - Scheduler
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local RunService = game:GetService("RunService")

--

local OwlShared = require(script.Parent.OwlShared)
local Log = OwlShared.Logger("Scheduler")

--

local IsClient = not RunService:IsServer()

local DefaultBudgetMs = 2
local DefaultJobCostMs = 0.05
local CostEmaAlpha = 0.2
local FrameEmaAlpha = 0.1
local MaxConsecutiveErrors = 5

--

local OwlScheduler = {}

-- > // Types \\ < --

export type TaskFn = (dt: number, ...any) -> boolean?

--

export type TaskOptions = {
	Priority: number?,
	Delay: number?,
	Interval: number?,
	Repeat: number?,
	BudgetCost: number?,
	Args: {any}?,
}

--

export type TaskHandle = {
	Cancel: (self: TaskHandle) -> (),
	Destroy: (self: TaskHandle) -> (),
	IsRunning: (self: TaskHandle) -> boolean,
	Pause: (self: TaskHandle) -> (),
	Resume: (self: TaskHandle) -> (),
	IsPaused: (self: TaskHandle) -> boolean,
	GetRunCount: (self: TaskHandle) -> number,
}

--

export type SchedulerStats = {
	BudgetMs: number,
	LastFrameMs: number,
	AverageFrameMs: number,
	TaskQueueLength: number,
	FrameQueueLength: number,
	RenderQueueLength: number,
	DeferredQueueLength: number,
	RanLastFrame: number,
	DeferredByBudget: number,
	Detached: number,
}

--

type Job = {
	Id: number,
	Fn: TaskFn,
	Args: {n: number, [number]: any}?,
	Priority: number,
	Interval: number?,
	Repeat: number?,
	BudgetCost: number?,
	AvgMs: number?,
	NextRun: number,
	LastRun: number,
	RunCount: number,
	Errors: number,
	Cancelled: boolean,
	Paused: boolean,
	Running: boolean,
	WarnedYield: boolean,
}

-- > // States \\ < --

local _nextId = 0
local _budgetMs = DefaultBudgetMs
local _lastFrameMs = 0
local _avgFrameMs = 0
local _ranThisFrame = 0
local _ranLastFrame = 0
local _deferredByBudget = 0
local _budgetStart = 0
local _budgetedRuns = 0

local _jobs: {Job} = {}
local _frame: {Job} = {}
local _render: {Job} = {}
local _deferred: {Job} = {}

local _heartbeat: RBXScriptConnection? = nil
local _renderStepped: RBXScriptConnection? = nil

-- > // Func : Finish Job \\ < --

local function finishJob(job: Job, stop: boolean)
	if job.Cancelled then
		return
	end

	if job.Interval == nil or stop or (job.Repeat ~= nil and job.RunCount >= job.Repeat) then
		job.Cancelled = true
		return
	end

	job.NextRun = math.max(job.NextRun + job.Interval, os.clock())
end

-- > // Func : Execute Job \\ < --

local function errorHandler(err: any): string
	return debug.traceback(tostring(err), 2)
end

--

local function executeJob(job: Job, dt: number)
	local ok, result

	if job.Args then
		ok, result = xpcall(job.Fn, errorHandler, dt, table.unpack(job.Args, 1, job.Args.n))
	else
		ok, result = xpcall(job.Fn, errorHandler, dt)
	end

	job.Running = false
	job.RunCount += 1

	if ok then
		job.Errors = 0
	else
		job.Errors += 1
		Log:Warn("Scheduled job #%d errored:\n%s", job.Id, OwlShared.Hint(tostring(result)))

		if job.Errors >= MaxConsecutiveErrors then
			job.Cancelled = true
			Log:Warn("Scheduled job #%d failed %d times in a row: it was cancelled.", job.Id, MaxConsecutiveErrors)
			return
		end
	end

	finishJob(job, ok and result == true)
end

-- > // Funcs : Thread reuse \\ < --

local _freeThread: thread? = nil

local function runJob(job: Job, dt: number)
	local acquired = _freeThread
	_freeThread = nil
	executeJob(job, dt)
	_freeThread = acquired
end

--

local function threadLoop(job: Job, dt: number)
	runJob(job, dt)

	while true do
		runJob(coroutine.yield())
	end
end

--

local function launch(job: Job, dt: number): boolean
	if not _freeThread then
		_freeThread = coroutine.create(threadLoop)
	end

	job.Running = true
	task.spawn(_freeThread :: thread, job, dt)

	return not job.Running
end

-- > // Funcs : Queues \\ < --

local function compact(queue: {Job})
	local write = 0

	for read = 1, #queue do
		local job = queue[read]

		if not job.Cancelled then
			write += 1
			queue[write] = job
		end
	end

	for i = #queue, write + 1, -1 do
		queue[i] = nil
	end
end

--

local function compareJobs(a: Job, b: Job): boolean
	if a.Priority ~= b.Priority then
		return a.Priority < b.Priority
	end

	if a.NextRun ~= b.NextRun then
		return a.NextRun < b.NextRun
	end

	return a.Id < b.Id
end

--

local function hasBudget(job: Job): boolean
	if _budgetedRuns == 0 then
		return true
	end

	local predicted = job.BudgetCost or job.AvgMs or DefaultJobCostMs
	return (os.clock() - _budgetStart) * 1000 + predicted <= _budgetMs
end

--

local function drain(queue: {Job}, now: number, budgeted: boolean)
	compact(queue)

	if #queue == 0 then
		return
	end

	local due: {Job} = {}

	for _, job in ipairs(queue) do
		if not job.Paused and not job.Running and job.NextRun <= now then
			table.insert(due, job)
		end
	end

	if #due == 0 then
		return
	end

	if #due > 1 then
		table.sort(due, compareJobs)
	end

	for i, job in ipairs(due) do
		if job.Cancelled or job.Paused then
			continue
		end

		if budgeted and not hasBudget(job) then
			_deferredByBudget += #due - i + 1
			break
		end

		local dt = now - job.LastRun
		job.LastRun = now

		local clockBefore = os.clock()
		local finished = launch(job, dt)
		local cost = (os.clock() - clockBefore) * 1000

		job.AvgMs = if job.AvgMs then job.AvgMs + CostEmaAlpha * (cost - job.AvgMs) else cost
		_ranThisFrame += 1

		if budgeted then
			_budgetedRuns += 1
		end

		if not finished and not job.WarnedYield then
			job.WarnedYield = true
			Log:Info("Job #%d yielded: it runs detached and won't run again before it returns.", job.Id)
		end
	end
end

-- > // Funcs : Frame loop \\ < --

local function onHeartbeat()
	local frameStart = os.clock()

	_ranThisFrame = 0
	_deferredByBudget = 0

	drain(_frame, frameStart, false)

	_budgetStart = os.clock()
	_budgetedRuns = 0

	drain(_jobs, frameStart, true)
	drain(_deferred, frameStart, true)

	_ranLastFrame = _ranThisFrame
	_lastFrameMs = (os.clock() - frameStart) * 1000
	_avgFrameMs += FrameEmaAlpha * (_lastFrameMs - _avgFrameMs)
end

--

local function onRenderStepped()
	drain(_render, os.clock(), false)
end

--

local function ensureRunning()
	if not _heartbeat then
		_heartbeat = RunService.Heartbeat:Connect(onHeartbeat)
	end

	if IsClient and not _renderStepped then
		_renderStepped = RunService.RenderStepped:Connect(onRenderStepped)
	end
end

-- > // Funcs : Options \\ < --

local KnownOptionKeys = {Priority = true, Delay = true, Interval = true, Repeat = true, BudgetCost = true, Args = true}

--

local function looksLikeOptions(value: any): boolean
	if type(value) ~= "table" or getmetatable(value) ~= nil or next(value) == nil then
		return false
	end

	for key in pairs(value) do
		if not KnownOptionKeys[key] then
			return false
		end
	end

	return true
end

--

local function splitOpts(first: any, ...: any): (TaskOptions?, {n: number}?)
	if first == nil and select("#", ...) == 0 then
		return nil, nil
	end

	local opts: TaskOptions? = nil
	local extra: {n: number}

	if looksLikeOptions(first) then
		opts = first
		extra = table.pack(...)
	else
		extra = table.pack(first, ...)
	end

	local explicit = opts and opts.Args

	if explicit and #explicit > 0 then
		local merged = table.pack(table.unpack(explicit))

		for i = 1, extra.n do
			merged.n += 1
			merged[merged.n] = extra[i]
		end

		extra = merged
	end

	return opts, if extra.n > 0 then extra else nil
end

--

local function validate(context: string, fn: any, opts: TaskOptions?)
	assert(type(fn) == "function", ("[Owl - Scheduler] %s expects a function."):format(context))

	if opts then
		assert(opts.Priority == nil or type(opts.Priority) == "number", ("[Owl - Scheduler] %s: Priority must be a number."):format(context))
		assert(opts.Delay == nil or (type(opts.Delay) == "number" and opts.Delay >= 0), ("[Owl - Scheduler] %s: Delay must be >= 0."):format(context))
		assert(opts.Interval == nil or (type(opts.Interval) == "number" and opts.Interval >= 0), ("[Owl - Scheduler] %s: Interval must be >= 0."):format(context))
		assert(opts.Repeat == nil or (type(opts.Repeat) == "number" and opts.Repeat >= 1), ("[Owl - Scheduler] %s: Repeat must be >= 1."):format(context))
		assert(opts.BudgetCost == nil or (type(opts.BudgetCost) == "number" and opts.BudgetCost >= 0), ("[Owl - Scheduler] %s: BudgetCost must be >= 0."):format(context))
	end
end

-- > // Func : Handle \\ < --

local function makeHandle(job: Job): TaskHandle
	local handle = {}

	function handle:Cancel()
		job.Cancelled = true
	end

	handle.Destroy = handle.Cancel

	function handle:IsRunning(): boolean
		return not job.Cancelled
	end

	function handle:Pause()
		job.Paused = true
	end

	function handle:Resume()
		if not job.Paused then
			return
		end

		job.Paused = false

		local now = os.clock()
		job.LastRun = now

		if job.NextRun < now then
			job.NextRun = now
		end
	end

	function handle:IsPaused(): boolean
		return job.Paused
	end

	function handle:GetRunCount(): number
		return job.RunCount
	end

	return table.freeze(handle) :: any
end

-- > // Func : Enqueue \\ < --

local function enqueue(queue: {Job}, fn: TaskFn, opts: TaskOptions?, args: {n: number}?): TaskHandle
	_nextId += 1

	local o: TaskOptions = opts or {}
	local now = os.clock()

	local job: Job = {
		Id = _nextId,
		Fn = fn,
		Args = args,
		Priority = o.Priority or 0,
		Interval = o.Interval,
		Repeat = o.Repeat,
		BudgetCost = o.BudgetCost,
		AvgMs = nil,
		NextRun = now + (o.Delay or 0),
		LastRun = now,
		RunCount = 0,
		Errors = 0,
		Cancelled = false,
		Paused = false,
		Running = false,
		WarnedYield = false,
	}

	table.insert(queue, job)
	ensureRunning()

	return makeHandle(job)
end

-- > // Func : Add  \\ < --

function OwlScheduler:Add(fn: TaskFn, optsOrArg: any?, ...: any): TaskHandle
	local opts, args = splitOpts(optsOrArg, ...)
	validate("Add", fn, opts)
	return enqueue(_jobs, fn, opts, args)
end

-- > // Func : Every \\ < --

function OwlScheduler:Every(interval: number, fn: TaskFn, optsOrArg: any?, ...: any): TaskHandle
	assert(type(interval) == "number" and interval >= 0, "[Owl - Scheduler] Every expects a non negative interval.")

	local opts, args = splitOpts(optsOrArg, ...)
	validate("Every", fn, opts)

	local merged: TaskOptions = if opts then table.clone(opts) else {}
	merged.Interval = interval

	return enqueue(_jobs, fn, merged, args)
end

-- > // Func : Next Frame \\ < --

function OwlScheduler:NextFrame(fn: TaskFn, optsOrArg: any?, ...: any): TaskHandle
	local opts, args = splitOpts(optsOrArg, ...)
	validate("NextFrame", fn, opts)
	return enqueue(_frame, fn, opts, args)
end

-- > // Func : On Render \\ < --

function OwlScheduler:OnRender(fn: TaskFn, optsOrArg: any?, ...: any): TaskHandle
	assert(IsClient, "[Owl - Scheduler] OnRender can only be used on the client.")

	local opts, args = splitOpts(optsOrArg, ...)
	validate("OnRender", fn, opts)

	return enqueue(_render, fn, opts, args)
end

-- > // Func : Defer \\ < --

function OwlScheduler:Defer(fn: TaskFn, optsOrArg: any?, ...: any): TaskHandle
	local opts, args = splitOpts(optsOrArg, ...)
	validate("Defer", fn, opts)
	return enqueue(_deferred, fn, opts, args)
end

-- > // Func : Until \\ < --

function OwlScheduler:Until(fn: (dt: number, ...any) -> boolean, optsOrArg: any?, ...: any): TaskHandle
	local opts, args = splitOpts(optsOrArg, ...)
	validate("Until", fn, opts)

	local merged: TaskOptions = if opts then table.clone(opts) else {}
	merged.Interval = merged.Interval or 0

	return enqueue(_jobs, fn, merged, args)
end

-- > // Funcs : Budget \\ < --

function OwlScheduler:SetBudget(ms: number)
	assert(type(ms) == "number" and ms > 0, "[Owl - Scheduler] Budget must be a positive number of milliseconds.")
	_budgetMs = ms
end

--

function OwlScheduler:GetBudget(): number
	return _budgetMs
end

-- > // Func : Get Stats \\ < --

local function countDetached(): number
	local count = 0

	for _, queue in ipairs({_jobs, _frame, _render, _deferred}) do
		for _, job in ipairs(queue) do
			if job.Running and not job.Cancelled then
				count += 1
			end
		end
	end

	return count
end

--

function OwlScheduler:GetStats(): SchedulerStats
	return {
		BudgetMs = _budgetMs,
		LastFrameMs = _lastFrameMs,
		AverageFrameMs = _avgFrameMs,
		TaskQueueLength = #_jobs,
		FrameQueueLength = #_frame,
		RenderQueueLength = #_render,
		DeferredQueueLength = #_deferred,
		RanLastFrame = _ranLastFrame,
		DeferredByBudget = _deferredByBudget,
		Detached = countDetached(),
	}
end

-- > // Func : Destroy \\ < --

function OwlScheduler._Destroy()
	if _heartbeat then
		_heartbeat:Disconnect()
		_heartbeat = nil
	end

	if _renderStepped then
		_renderStepped:Disconnect()
		_renderStepped = nil
	end

	for _, queue in ipairs({_jobs, _frame, _render, _deferred}) do
		for _, job in ipairs(queue) do
			job.Cancelled = true
		end

		table.clear(queue)
	end

	_lastFrameMs = 0
	_avgFrameMs = 0
	_ranLastFrame = 0
	_deferredByBudget = 0
end

return OwlScheduler