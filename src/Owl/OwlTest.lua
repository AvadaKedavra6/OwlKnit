--!strict
--[[
				Owl - Test
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local RunService = game:GetService("RunService")

--

local Promise = require(script.Parent.Parent.Libs.Promise)
local OwlShared = require(script.Parent.OwlShared)
local Log = OwlShared.Logger("Test")

--

local IsServer = RunService:IsServer()
local IsStudio = RunService:IsStudio()
local ContextLabel = if IsServer then "Server" else "Client"

local DefaultTimeout = 5
local ShowPassedLimit = 60
local WaitForInterval = 0.05

--

local OwlTest = {}

-- > // Types \\ < --

export type TestStatus = "Pass" | "Fail" | "Skip"

--

export type TestResult = {
	Path: string,
	Status: TestStatus,
	Ms: number?,
	Error: string?,
}

--

export type TestReport = {
	Context: string,
	Passed: number,
	Failed: number,
	Skipped: number,
	Duration: number,
	Results: {TestResult},
	Failures: {TestResult},
}

--

export type RunOptions = {
	Filter: string?,
	Timeout: number?,
	ShowPassed: boolean?,
	Silent: boolean?,
	AllowLive: boolean?,
}

--

export type TestConfig = {
	Folder: (Instance | {Instance})?,
	RunOnStart: boolean?,
	Filter: string?,
	Timeout: number?,
}

--

type Node = {
	Kind: "Describe" | "It",
	Name: string,
	Fn: (() -> ())?,
	Parent: Node?,
	Children: {Node},
	BeforeAll: {() -> ()},
	AfterAll: {() -> ()},
	BeforeEach: {() -> ()},
	AfterEach: {() -> ()},
	Skip: boolean,
	Only: boolean,
	Timeout: number?,
}

-- > // States \\ < --

local _owl: any = nil

local function newNode(kind: "Describe" | "It", name: string, parent: Node?): Node
	return {
		Kind = kind,
		Name = name,
		Fn = nil,
		Parent = parent,
		Children = {},
		BeforeAll = {},
		AfterAll = {},
		BeforeEach = {},
		AfterEach = {},
		Skip = false,
		Only = false,
		Timeout = nil,
	}
end

local _root: Node = newNode("Describe", "Root", nil)
local _current: Node = _root
local _cleanups: {() -> ()} = {}
local _running = false

-- > // Func : Bind \\ < --

function OwlTest._Bind(owl: any)
	_owl = owl
end

-- > // Funcs : Formatting \\ < --

local function show(value: any, depth: number?): string
	local level = depth or 0
	local t = typeof(value)

	if t == "string" then
		local text = if #value > 60 then string.sub(value, 1, 57) .. "..." else value
		return ("%q"):format(text)
	elseif t == "Instance" then
		return value:GetFullName()
	elseif t == "number" and value ~= value then
		return "NaN"
	elseif t == "table" then
		if level >= 2 then
			return "{...}"
		end

		local parts, count = {}, 0

		for key, item in pairs(value) do
			count += 1

			if count > 6 then
				table.insert(parts, "...")
				break
			end

			table.insert(parts, ("%s = %s"):format(tostring(key), show(item, level + 1)))
		end

		return "{" .. table.concat(parts, ", ") .. "}"
	end

	return tostring(value)
end

-- > // Funcs : Registration \\ < --

local function register(kind: "Describe" | "It", name: string, fn: any, flags: {Skip: boolean?, Only: boolean?, Timeout: number?}?): Node
	assert(type(name) == "string" and #name > 0, ("[Owl - Test] %s needs a name."):format(if kind == "It" then "it" else "describe"))
	assert(type(fn) == "function", ("[Owl - Test] %q needs a function."):format(name))
	assert(not _running or kind == "It" and false or not _running, "[Owl - Test] Tests cannot be declared while tests are running.")

	local node = newNode(kind, name, _current)
	node.Fn = fn
	node.Skip = flags ~= nil and flags.Skip == true
	node.Only = flags ~= nil and flags.Only == true
	node.Timeout = flags and flags.Timeout

	table.insert(_current.Children, node)

	if kind == "Describe" then
		local previous = _current
		_current = node

		local ok, err = xpcall(fn, debug.traceback)
		_current = previous

		if not ok then
			local failing = newNode("It", "(error while declaring the tests)", node)

			failing.Fn = function()
				error(err, 0)
			end

			table.insert(node.Children, failing)
		end
	end

	return node
end

--

local function callable(kind: "Describe" | "It")
	local api = {}

	setmetatable(api, {
		__call = function(_, name: string, fn: () -> (), timeout: number?)
			register(kind, name, fn, {Timeout = timeout})
		end,
	})

	api.skip = function(name: string, fn: () -> ())
		register(kind, name, fn, {Skip = true})
	end

	api.only = function(name: string, fn: () -> (), timeout: number?)
		register(kind, name, fn, {Only = true, Timeout = timeout})
	end

	return api
end

OwlTest.describe = callable("Describe")
OwlTest.it = callable("It")
OwlTest.test = OwlTest.it

--

function OwlTest.beforeAll(fn: () -> ())
	table.insert(_current.BeforeAll, fn)
end

function OwlTest.afterAll(fn: () -> ())
	table.insert(_current.AfterAll, fn)
end

function OwlTest.beforeEach(fn: () -> ())
	table.insert(_current.BeforeEach, fn)
end

function OwlTest.afterEach(fn: () -> ())
	table.insert(_current.AfterEach, fn)
end

--

function OwlTest.onCleanup(fn: () -> ())
	table.insert(_cleanups, fn)
end

-- > // Funcs : Expect \\ < --

local function fail(message: string)
	local source, line = debug.info(3, "sl")
	error({__owlExpect = true, Message = ("%s\n    at %s:%s"):format(message, tostring(source), tostring(line))}, 0)
end

--

local function deepEqual(a: any, b: any, path: string): (boolean, string?)
	if a == b then
		return true, nil
	end

	if type(a) == "number" and type(b) == "number" and a ~= a and b ~= b then
		return true, nil
	end

	if type(a) ~= "table" or type(b) ~= "table" then
		return false, path
	end

	for key, value in pairs(a) do
		local ok, diff = deepEqual(value, b[key], path .. "." .. tostring(key))

		if not ok then
			return false, diff
		end
	end

	for key in pairs(b) do
		if a[key] == nil then
			return false, path .. "." .. tostring(key)
		end
	end

	return true, nil
end

--

local SpyMeta = {}

local function isSpy(value: any): boolean
	return type(value) == "table" and getmetatable(value) == SpyMeta
end

--

function OwlTest.expect(value: any)
	local function build(negated: boolean)
		local api = {}

		local function check(pass: boolean, message: string, negatedMessage: string)
			if pass == negated then
				fail(if negated then negatedMessage else message)
			end
		end

		local function describeValue(): string
			return show(value)
		end

		function api.toBe(expected: any)
			check(value == expected, ("expected %s to be %s"):format(describeValue(), show(expected)), ("expected %s not to be %s"):format(describeValue(), show(expected)))
			return api
		end

		function api.toEqual(expected: any)
			local ok, diff = deepEqual(value, expected, "value")
			check(ok, ("expected %s to deeply equal %s (first difference at %s)"):format(describeValue(), show(expected), tostring(diff)), ("expected %s not to deeply equal %s"):format(describeValue(), show(expected)))
			return api
		end

		function api.toBeNil()
			check(value == nil, ("expected %s to be nil"):format(describeValue()), "expected a value, got nil")
			return api
		end

		function api.toBeTruthy()
			check(not not value, ("expected %s to be truthy"):format(describeValue()), ("expected %s to be falsy"):format(describeValue()))
			return api
		end

		function api.toBeFalsy()
			check(not value, ("expected %s to be falsy"):format(describeValue()), ("expected %s to be truthy"):format(describeValue()))
			return api
		end

		function api.toBeA(typeName: string)
			local pass = typeof(value) == typeName or (typeof(value) == "Instance" and value:IsA(typeName))
			check(pass, ("expected %s to be a %s (got %s)"):format(describeValue(), typeName, typeof(value)), ("expected %s not to be a %s"):format(describeValue(), typeName))
			return api
		end

		function api.toBeCloseTo(expected: number, epsilon: number?)
			local eps = epsilon or 1e-6
			local pass = type(value) == "number" and math.abs(value - expected) <= eps
			check(pass, ("expected %s to be close to %s (±%s)"):format(describeValue(), tostring(expected), tostring(eps)), ("expected %s not to be close to %s"):format(describeValue(), tostring(expected)))
			return api
		end

		function api.toBeGreaterThan(n: number)
			check(type(value) == "number" and value > n, ("expected %s > %s"):format(describeValue(), tostring(n)), ("expected %s <= %s"):format(describeValue(), tostring(n)))
			return api
		end

		function api.toBeGreaterThanOrEqual(n: number)
			check(type(value) == "number" and value >= n, ("expected %s >= %s"):format(describeValue(), tostring(n)), ("expected %s < %s"):format(describeValue(), tostring(n)))
			return api
		end

		function api.toBeLessThan(n: number)
			check(type(value) == "number" and value < n, ("expected %s < %s"):format(describeValue(), tostring(n)), ("expected %s >= %s"):format(describeValue(), tostring(n)))
			return api
		end

		function api.toBeLessThanOrEqual(n: number)
			check(type(value) == "number" and value <= n, ("expected %s <= %s"):format(describeValue(), tostring(n)), ("expected %s > %s"):format(describeValue(), tostring(n)))
			return api
		end

		function api.toContain(item: any)
			local pass = false

			if type(value) == "string" then
				pass = string.find(value, tostring(item), 1, true) ~= nil
			elseif type(value) == "table" then
				for _, element in pairs(value) do
					if element == item then
						pass = true
						break
					end
				end
			end

			check(pass, ("expected %s to contain %s"):format(describeValue(), show(item)), ("expected %s not to contain %s"):format(describeValue(), show(item)))
			return api
		end

		function api.toHaveLength(length: number)
			local actual = if type(value) == "string" or type(value) == "table" then #value else nil
			check(actual == length, ("expected length %d, got %s"):format(length, tostring(actual)), ("expected length not to be %d"):format(length))
			return api
		end

		function api.toMatch(pattern: string)
			local pass = type(value) == "string" and string.find(value, pattern) ~= nil
			check(pass, ("expected %s to match %q"):format(describeValue(), pattern), ("expected %s not to match %q"):format(describeValue(), pattern))
			return api
		end

		function api.toThrow(expected: string?)
			assert(type(value) == "function", "[Owl - Test] toThrow expects expect(function).")

			local ok, err = pcall(value)
			local message = if ok then nil else (if type(err) == "table" and err.Message then err.Message else tostring(err))
			local pass = not ok and (expected == nil or string.find(message :: string, expected, 1, true) ~= nil)

			local positive = if ok then ("expected the function to throw%s, it did not"):format(if expected then (" %q"):format(expected) else "")
				else ("expected the error to contain %q, got %q"):format(tostring(expected), tostring(message))

			check(pass, positive, ("expected the function not to throw, it threw %q"):format(tostring(message)))
			return api
		end

		function api.toResolve(timeout: number?)
			assert(Promise.is(value), "[Owl - Test] toResolve expects expect(promise).")

			local ok, result = value:timeout(timeout or DefaultTimeout):await()
			check(ok, ("expected the promise to resolve, it rejected: %s"):format(tostring(result)), "expected the promise to reject, it resolved")
			return api
		end

		function api.toReject(timeout: number?)
			assert(Promise.is(value), "[Owl - Test] toReject expects expect(promise).")

			local ok, result = value:timeout(timeout or DefaultTimeout):await()
			check(not ok, "expected the promise to reject, it resolved", ("expected the promise to resolve, it rejected: %s"):format(tostring(result)))
			return api
		end

		function api.toHaveBeenCalled()
			assert(isSpy(value), "[Owl - Test] toHaveBeenCalled expects a spy (Test.fn / Test.spyOn).")
			check(#value.Calls > 0, "expected the spy to be called, it was not", ("expected the spy not to be called, it was called %d time(s)"):format(#value.Calls))
			return api
		end

		function api.toHaveBeenCalledTimes(count: number)
			assert(isSpy(value), "[Owl - Test] toHaveBeenCalledTimes expects a spy.")
			check(#value.Calls == count, ("expected %d call(s), got %d"):format(count, #value.Calls), ("expected not %d call(s)"):format(count))
			return api
		end

		function api.toHaveBeenCalledWith(...: any)
			assert(isSpy(value), "[Owl - Test] toHaveBeenCalledWith expects a spy.")

			local expectedArgs = table.pack(...)
			local pass = false

			for _, call in ipairs(value.Calls) do
				local same = call.n == expectedArgs.n

				for i = 1, expectedArgs.n do
					if same and not deepEqual(call[i], expectedArgs[i], "arg") then
						same = false
					end
				end

				if same then
					pass = true
					break
				end
			end

			check(pass, ("expected a call with %s"):format(show(expectedArgs)), ("expected no call with %s"):format(show(expectedArgs)))
			return api
		end

		return api
	end

	local api = build(false)
	api.never = build(true)

	return api
end

-- > // Funcs : Spies and mocks \\ < --

function OwlTest.fn(impl: ((...any) -> ...any)?)
	local spy = setmetatable({Calls = {}}, SpyMeta)

	SpyMeta.__call = function(self: any, ...: any)
		table.insert(self.Calls, table.pack(...))

		local implementation = rawget(self, "_impl")

		if implementation then
			return implementation(...)
		end

		return nil
	end

	rawset(spy, "_impl", impl)

	function spy.Reset()
		table.clear(spy.Calls)
	end

	return spy
end

--

function OwlTest.spyOn(target: {[any]: any}, key: any, impl: ((...any) -> ...any)?)
	assert(type(target) == "table", "[Owl - Test] spyOn expects a table.")

	local original = target[key]
	local spy = OwlTest.fn(impl or original)

	target[key] = spy

	OwlTest.onCleanup(function()
		target[key] = original
	end)

	return spy
end

--

function OwlTest.mockService(name: string, fake: any)
	assert(_owl, "[Owl - Test] Owl is not bound.")
	_owl._SetOverride("Service", name, fake)

	OwlTest.onCleanup(function()
		_owl._SetOverride("Service", name, nil)
	end)
end

--

function OwlTest.mockController(name: string, fake: any)
	assert(_owl, "[Owl - Test] Owl is not bound.")
	_owl._SetOverride("Controller", name, fake)

	OwlTest.onCleanup(function()
		_owl._SetOverride("Controller", name, nil)
	end)
end

--

function OwlTest.service(name: string): any
	return _owl.GetService(name)
end

--

function OwlTest.fakePlayer(props: {[string]: any}?)
	local attributes = {}
	local p = props or {}

	local fake = {
		Name = p.Name or "Tester",
		DisplayName = p.DisplayName or p.Name or "Tester",
		UserId = p.UserId or -1,
		Parent = game:GetService("Players"),
		Kick = OwlTest.fn(),
	}

	function fake:GetAttribute(key: string)
		return attributes[key]
	end

	function fake:SetAttribute(key: string, value: any)
		attributes[key] = value
	end

	function fake:IsA(className: string): boolean
		return className == "Player" or className == "Instance"
	end

	for key, value in pairs(p) do
		if fake[key] == nil then
			fake[key] = value
		end
	end

	return fake
end

--

function OwlTest.waitFor(predicate: () -> boolean, timeout: number?, message: string?)
	local deadline = os.clock() + (timeout or DefaultTimeout)

	while not predicate() do
		if os.clock() > deadline then
			fail(message or ("waitFor timed out after %gs"):format(timeout or DefaultTimeout))
		end

		task.wait(WaitForInterval)
	end
end

-- > // Funcs : Running \\ < --

local function errorHandler(err: any): string
	if type(err) == "table" and err.__owlExpect then
		return err.Message
	end

	return debug.traceback(tostring(err), 2)
end

--

local function runWithTimeout(fn: () -> (), timeout: number): (boolean, string?)
	local caller = coroutine.running()
	local state = {Done = false, Ok = true, Err = nil :: string?, Waiting = false}

	local worker = task.spawn(function()
		local ok, err = xpcall(fn, errorHandler)

		if state.Done then
			return
		end

		state.Done = true
		state.Ok = ok
		state.Err = if ok then nil else tostring(err)

		if state.Waiting then
			task.spawn(caller)
		end
	end)

	if state.Done then
		return state.Ok, state.Err
	end

	state.Waiting = true

	local timer = task.delay(timeout, function()
		if state.Done then
			return
		end

		state.Done = true
		state.Ok = false
		state.Err = ("timed out after %gs (a yield that never ends ?)"):format(timeout)

		pcall(task.cancel, worker)
		task.spawn(caller)
	end)

	coroutine.yield()
	pcall(task.cancel, timer)

	return state.Ok, state.Err
end

--

local function runCleanups()
	for i = #_cleanups, 1, -1 do
		pcall(_cleanups[i])
	end

	table.clear(_cleanups)
end

--

local function pathOf(node: Node): string
	local names = {}
	local cursor: Node? = node

	while cursor and cursor ~= _root and cursor.Parent ~= nil do
		table.insert(names, 1, cursor.Name)
		cursor = cursor.Parent
	end

	return table.concat(names, " > ")
end

--

local function hasOnly(node: Node): boolean
	if node.Only then
		return true
	end

	for _, child in ipairs(node.Children) do
		if hasOnly(child) then
			return true
		end
	end

	return false
end

--

local function isSkipped(node: Node, onlyMode: boolean, filter: string?): boolean
	local inOnly = false
	local cursor: Node? = node

	while cursor do
		if cursor.Skip then
			return true
		end

		if cursor.Only then
			inOnly = true
		end

		cursor = cursor.Parent
	end

	if onlyMode and not inOnly then
		return true
	end

	if filter and not string.find(string.lower(pathOf(node)), filter, 1, true) then
		return true
	end

	return false
end

--

local function anyRunnable(node: Node, onlyMode: boolean, filter: string?): boolean
	for _, child in ipairs(node.Children) do
		if child.Kind == "It" then
			if not isSkipped(child, onlyMode, filter) then
				return true
			end
		elseif anyRunnable(child, onlyMode, filter) then
			return true
		end
	end

	return false
end

--

local function eachHooks(node: Node, field: "BeforeEach" | "AfterEach"): {() -> ()}
	local chain = {}
	local cursor = node.Parent

	while cursor do
		table.insert(chain, 1, cursor)
		cursor = cursor.Parent
	end

	local hooks = {}

	for _, describe in ipairs(chain) do
		for _, hook in ipairs((describe :: any)[field]) do
			table.insert(hooks, hook)
		end
	end

	if field == "AfterEach" then
		local reversed = {}

		for i = #hooks, 1, -1 do
			table.insert(reversed, hooks[i])
		end

		return reversed
	end

	return hooks
end

--

local function failAll(node: Node, results: {TestResult}, message: string)
	for _, child in ipairs(node.Children) do
		if child.Kind == "It" then
			table.insert(results, {Path = pathOf(child), Status = "Fail", Ms = 0, Error = message})
		else
			failAll(child, results, message)
		end
	end
end

--

local function runNode(node: Node, results: {TestResult}, ctx: {OnlyMode: boolean, Filter: string?, Timeout: number})
	if node.Kind == "It" then
		local path = pathOf(node)

		if isSkipped(node, ctx.OnlyMode, ctx.Filter) then
			table.insert(results, {Path = path, Status = "Skip"})
			return
		end

		local timeout = node.Timeout or ctx.Timeout
		local clockBefore = os.clock()
		local err: string? = nil

		for _, hook in ipairs(eachHooks(node, "BeforeEach")) do
			local ok, hookErr = runWithTimeout(hook, timeout)

			if not ok then
				err = "beforeEach: " .. tostring(hookErr)
				break
			end
		end

		if not err then
			local ok, testErr = runWithTimeout(node.Fn :: () -> (), timeout)

			if not ok then
				err = testErr
			end
		end

		for _, hook in ipairs(eachHooks(node, "AfterEach")) do
			local ok, hookErr = runWithTimeout(hook, timeout)

			if not ok and not err then
				err = "afterEach: " .. tostring(hookErr)
			end
		end

		runCleanups()

		table.insert(results, {
			Path = path,
			Status = if err then "Fail" else "Pass",
			Ms = (os.clock() - clockBefore) * 1000,
			Error = err,
		})

		return
	end

	local willRun = anyRunnable(node, ctx.OnlyMode, ctx.Filter)

	if willRun then
		for _, hook in ipairs(node.BeforeAll) do
			local ok, hookErr = runWithTimeout(hook, ctx.Timeout)

			if not ok then
				failAll(node, results, "beforeAll: " .. tostring(hookErr))
				runCleanups()
				return
			end
		end
	end

	for _, child in ipairs(node.Children) do
		runNode(child, results, ctx)
	end

	if willRun then
		for _, hook in ipairs(node.AfterAll) do
			local ok, hookErr = runWithTimeout(hook, ctx.Timeout)

			if not ok then
				table.insert(results, {Path = pathOf(node) .. " > (afterAll)", Status = "Fail", Ms = 0, Error = tostring(hookErr)})
			end
		end

		runCleanups()
	end
end

-- > // Func : Report \\ < --

local function printReport(report: TestReport, showPassed: boolean?)
	local rows = {}
	local listPassed = if showPassed ~= nil then showPassed else #report.Results <= ShowPassedLimit

	for _, result in ipairs(report.Results) do
		if result.Status ~= "Pass" or listPassed then
			table.insert(rows, {
				if result.Status == "Pass" then "PASS" elseif result.Status == "Fail" then "FAIL" else "SKIP",
				result.Path,
				if result.Ms then ("%.2f"):format(result.Ms) else "-",
			})
		end
	end

	local title = ("OWL TEST | %s | %d passed | %d failed | %d skipped | %.2fs"):format(report.Context, report.Passed, report.Failed, report.Skipped, report.Duration)
	print(OwlShared.DrawPanel(title, {"Result", "Test", "Time ms"}, rows, {[3] = true}))

	if #report.Failures > 0 then
		local lines = {("[Owl - Test] %d failure(s):"):format(#report.Failures)}

		for i, failure in ipairs(report.Failures) do
			table.insert(lines, ("\n[%d] %s\n    %s"):format(i, failure.Path, string.gsub(tostring(failure.Error), "\n", "\n    ")))
		end

		warn(table.concat(lines, "\n"))
	end
end

-- > // Func : Run Tree \\ < --

local function runTree(root: Node, options: RunOptions?): TestReport
	local opts: RunOptions = options or {}

	if not IsStudio and not opts.AllowLive then
		Log:Warn("Tests only run in Studio (pass AllowLive = true to force it).")
		return {Context = ContextLabel, Passed = 0, Failed = 0, Skipped = 0, Duration = 0, Results = {}, Failures = {}}
	end

	assert(not _running, "[Owl - Test] Tests are already running.")
	_running = true

	local results: {TestResult} = {}
	local clockBefore = os.clock()

	local ok, err = (pcall :: any)(runNode, root, results, {
		OnlyMode = hasOnly(root),
		Filter = if opts.Filter then string.lower(opts.Filter) else nil,
		Timeout = opts.Timeout or DefaultTimeout,
	})

	_running = false

	if not ok then
		table.insert(results, {Path = "(runner)", Status = "Fail", Ms = 0, Error = tostring(err)})
	end

	local report: TestReport = {
		Context = ContextLabel,
		Passed = 0,
		Failed = 0,
		Skipped = 0,
		Duration = os.clock() - clockBefore,
		Results = results,
		Failures = {},
	}

	for _, result in ipairs(results) do
		if result.Status == "Pass" then
			report.Passed += 1
		elseif result.Status == "Fail" then
			report.Failed += 1
			table.insert(report.Failures, result)
		else
			report.Skipped += 1
		end
	end

	if not opts.Silent then
		printReport(report, opts.ShowPassed)
	end

	return report
end

-- > // Func : Run \\ < --

function OwlTest.Run(options: RunOptions?): TestReport
	return runTree(_root, options)
end

-- > // Func : Run Folder \\ < --

function OwlTest.RunFolder(folders: Instance | {Instance}, options: RunOptions?): TestReport
	local list: {Instance} = if typeof(folders) == "Instance" then {folders :: Instance} else folders :: {Instance}
	local root = newNode("Describe", "Root", nil)
	local previous = _current

	for _, folder in ipairs(list) do
		local specs = {}

		for _, descendant in ipairs(folder:GetDescendants()) do
			if descendant:IsA("ModuleScript") and string.match(descendant.Name, "%.spec$") then
				table.insert(specs, descendant)
			end
		end

		table.sort(specs, function(a, b)
			return a:GetFullName() < b:GetFullName()
		end)

		for _, spec in ipairs(specs) do
			local node = newNode("Describe", (string.gsub(spec.Name, "%.spec$", "")), root)
			table.insert(root.Children, node)
			_current = node

			local ok, result = pcall(require, spec)

			if ok and type(result) == "function" then
				local declared, err = xpcall(result, debug.traceback, OwlTest)

				if not declared then
					ok, result = false, err
				end
			elseif ok and #node.Children == 0 then
				Log:Warn("%s declared no test. Wrap your tests in `return function(Test) ... end` so they can run more than once.", spec:GetFullName())
			end

			if not ok then
				local failing = newNode("It", "(failed to load)", node)
				local message = OwlShared.Hint(tostring(result), "Require")

				failing.Fn = function()
					error(message, 0)
				end

				table.insert(node.Children, failing)
			end
		end
	end

	_current = previous
	return runTree(root, options)
end

--

function OwlTest.RunAsync(folders: (Instance | {Instance})?, options: RunOptions?)
	return Promise.new(function(resolve)
		if folders then
			resolve(OwlTest.RunFolder(folders, options))
		else
			resolve(OwlTest.Run(options))
		end
	end)
end

-- > // Func : Run Configured \\ < --

function OwlTest._RunConfigured(config: TestConfig)
	if type(config) ~= "table" or config.RunOnStart == false or not IsStudio then
		return
	end

	local options = {Filter = config.Filter, Timeout = config.Timeout}

	if config.Folder then
		OwlTest.RunFolder(config.Folder, options)
	elseif #_root.Children > 0 then
		OwlTest.Run(options)
	end
end

-- > // Func : Clear \\ < --

function OwlTest.Clear()
	assert(not _running, "[Owl - Test] Cannot clear while tests are running.")

	_root = newNode("Describe", "Root", nil)
	_current = _root
end

return OwlTest