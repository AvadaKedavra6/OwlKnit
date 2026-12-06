--!strict
--[[
				Owl - Profiler
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

--

local OwlShared = require(script.Parent.OwlShared)
local Log = OwlShared.Logger("Profiler")

--

local IsServer = RunService:IsServer()
local IsStudio = RunService:IsStudio()
local ContextLabel = if IsServer then "Server" else "Client"

local MaxEstimateNodes = 4096
local ReportCooldown = 2
local ReportMaxRows = 30
local DefaultLimit = 20
local NameWidthLimit = 40

--

local OwlProfiler = {}

-- > // Types \\ < --

type Entry = {
	Service: string,
	Name: string,
	Kind: string,
	OutCalls: number,
	OutBytes: number,
	InCalls: number,
	InBytes: number,
	HandlerCalls: number,
	HandlerMs: number,
	MaxHandlerMs: number,
}

--

type PlayerEntry = {
	UserId: number,
	Name: string,
	Calls: number,
	Bytes: number,
	Remotes: {[string]: number},
}

--

export type SortMode = "Bytes" | "Calls" | "Time" | "Name"

--

export type ReportRow = {
	Remote: string,
	Service: string,
	Name: string,
	Kind: string,
	OutCalls: number,
	OutBytes: number,
	InCalls: number,
	InBytes: number,
	Calls: number,
	Bytes: number,
	CallsPerSec: number,
	BytesPerSec: number,
	AvgBytes: number,
	HandlerCalls: number,
	AvgHandlerMs: number,
	MaxHandlerMs: number,
}

--

export type PlayerRow = {
	UserId: number,
	Name: string,
	Calls: number,
	Bytes: number,
	CallsPerSec: number,
	BytesPerSec: number,
	TopRemote: string,
}

--

export type Totals = {
	Elapsed: number,
	OutBytes: number,
	InBytes: number,
	OutCalls: number,
	InCalls: number,
	Remotes: number,
}

-- > // States \\ < --

local _installed = false
local _recording = false
local _startedAt = os.clock()
local _entries: {[string]: Entry} = {}
local _players: {[number]: PlayerEntry} = {}
local _printThread: thread? = nil
local _reportSender: ((payload: any) -> ())? = nil
local _lastClientReport: {[Player]: number} = setmetatable({}, {__mode = "k"}) :: any

-- > // Func : Estimate Size \\ < --

local function estimateValue(value: any, budget: {n: number}, depth: number): number
	local t = typeof(value)

	if t == "nil" then
		return 1
	elseif t == "boolean" then
		return 2
	elseif t == "number" then
		return 9
	elseif t == "string" then
		return 3 + #value
	elseif t == "Vector3" then
		return 13
	elseif t == "Vector2" then
		return 9
	elseif t == "CFrame" then
		return 49
	elseif t == "Color3" then
		return 13
	elseif t == "Instance" then
		return 5
	elseif t == "EnumItem" then
		return 3
	elseif t == "UDim2" then
		return 17
	elseif t == "UDim" then
		return 9
	elseif t == "buffer" then
		return 5 + buffer.len(value)
	elseif t == "table" then
		local size = 3

		if depth > 8 then
			return size
		end

		local length = #value

		for key, item in pairs(value) do
			budget.n += 1

			if budget.n > MaxEstimateNodes then
				return size
			end

			if type(key) == "number" and key >= 1 and key <= length and key % 1 == 0 then
				size += estimateValue(item, budget, depth + 1)
			else
				size += estimateValue(key, budget, depth + 1) + estimateValue(item, budget, depth + 1)
			end
		end

		return size
	end

	return 9
end

--

function OwlProfiler.EstimateSize(...: any): number
	local budget = {n = 0}
	local total = 0

	for i = 1, select("#", ...) do
		total += estimateValue((select(i, ...)), budget, 0)
	end

	return total
end

-- > // Funcs : Recording \\ < --

local function getEntry(service: string, name: string, kind: string): Entry
	local key = service .. "." .. name
	local entry = _entries[key]

	if not entry then
		entry = {
			Service = service,
			Name = name,
			Kind = kind,
			OutCalls = 0,
			OutBytes = 0,
			InCalls = 0,
			InBytes = 0,
			HandlerCalls = 0,
			HandlerMs = 0,
			MaxHandlerMs = 0,
		}

		_entries[key] = entry
	end

	return entry
end

--

local function recordOut(service: string, name: string, kind: string, bytes: number)
	local entry = getEntry(service, name, kind)
	entry.OutCalls += 1
	entry.OutBytes += bytes
end

--

local function recordIn(service: string, name: string, kind: string, bytes: number, plr: Player?)
	local entry = getEntry(service, name, kind)
	entry.InCalls += 1
	entry.InBytes += bytes

	if plr and typeof(plr) == "Instance" then
		local playerEntry = _players[plr.UserId]

		if not playerEntry then
			playerEntry = {UserId = plr.UserId, Name = plr.Name, Calls = 0, Bytes = 0, Remotes = {}}
			_players[plr.UserId] = playerEntry
		end

		local key = service .. "." .. name
		playerEntry.Calls += 1
		playerEntry.Bytes += bytes
		playerEntry.Remotes[key] = (playerEntry.Remotes[key] or 0) + 1
	end
end

--

local function recordHandler(service: string, name: string, kind: string, ms: number)
	local entry = getEntry(service, name, kind)
	entry.HandlerCalls += 1
	entry.HandlerMs += ms

	if ms > entry.MaxHandlerMs then
		entry.MaxHandlerMs = ms
	end
end

--

local function splitLabel(label: string): (string, string)
	local service, name = string.match(label, "^([^%.]+)%.(.+)$")

	if service then
		return service, name
	end

	return "Custom", label
end

-- > // Func : Record \\ < --

function OwlProfiler.Record(label: string, kind: string, direction: "In" | "Out", bytes: number, plr: Player?)
	if not (_installed and _recording) then
		return
	end

	local service, name = splitLabel(label)

	if direction == "In" then
		recordIn(service, name, kind, bytes, plr)
	else
		recordOut(service, name, kind, bytes)
	end
end

-- > // Funcs : State \\ < --

function OwlProfiler._Configure(enabled: boolean)
	_installed = enabled
	_recording = enabled
	_startedAt = os.clock()

	if enabled then
		Log:Info("Profiler installed (%s). Use Owl.Util.Profiler.Print().", ContextLabel)
	end
end

--

function OwlProfiler.IsInstalled(): boolean
	return _installed
end

--

function OwlProfiler.IsRecording(): boolean
	return _installed and _recording
end

--

function OwlProfiler.Enable()
	if not _installed then
		Log:Warn("The profiler was not enabled with Owl.Start({ Profiler = true }): remotes created at start are not instrumented.")
		return
	end

	_recording = true
end

--

function OwlProfiler.Disable()
	_recording = false
end

--

function OwlProfiler.Reset()
	table.clear(_entries)
	table.clear(_players)
	_startedAt = os.clock()
end

-- > // Funcs : Remote names \\ < --

function OwlProfiler.RemoteName(key: string, hashed: string): string
	if IsStudio and OwlShared.GetConfig().DebugRemoteNames == true then
		return key
	end

	return hashed
end

--

function OwlProfiler.TagInstance(instance: Instance?, service: string, name: string)
	if not instance or not (_installed or IsStudio) then
		return
	end

	pcall(function()
		instance:SetAttribute("OwlName", service .. "." .. name)
	end)
end

--

function OwlProfiler.GetRemoteName(instance: Instance): string?
	local value = instance:GetAttribute("OwlName")
	return if type(value) == "string" then value else nil
end

-- > // Func : Wrap Server Signal \\ < --

function OwlProfiler.WrapServerSignal(service: string, name: string, kind: string, sig: any): any
	if not _installed or type(sig) ~= "table" then
		return sig
	end

	local remote = sig._re

	if remote then
		OwlProfiler.TagInstance(remote, service, name)

		remote.OnServerEvent:Connect(function(plr: Player, ...: any)
			if _recording then
				recordIn(service, name, kind, OwlProfiler.EstimateSize(...), plr)
			end
		end)
	end

	local origFire = sig.Fire
	local origFireAll = sig.FireAll
	local origFireExcept = sig.FireExcept
	local origFireFor = sig.FireFor
	local origFireFilter = sig.FireFilter
	local origConnect = sig.Connect

	sig.Fire = function(self: any, plr: Player, ...: any)
		if _recording then
			recordOut(service, name, kind, OwlProfiler.EstimateSize(...))
		end

		return origFire(self, plr, ...)
	end

	sig.FireAll = function(self: any, ...: any)
		if _recording then
			recordOut(service, name, kind, OwlProfiler.EstimateSize(...) * #Players:GetPlayers())
		end

		return origFireAll(self, ...)
	end

	if origFireExcept then
		sig.FireExcept = function(self: any, ignore: Player, ...: any)
			if _recording then
				recordOut(service, name, kind, OwlProfiler.EstimateSize(...) * math.max(0, #Players:GetPlayers() - 1))
			end

			return origFireExcept(self, ignore, ...)
		end
	end

	if origFireFor then
		sig.FireFor = function(self: any, players: {Player}, ...: any)
			if _recording then
				recordOut(service, name, kind, OwlProfiler.EstimateSize(...) * #players)
			end

			return origFireFor(self, players, ...)
		end
	end

	if origFireFilter then
		sig.FireFilter = function(self: any, predicate: (Player, ...any) -> boolean, ...: any)
			if not _recording then
				return origFireFilter(self, predicate, ...)
			end

			local recipients = 0

			local result = origFireFilter(self, function(plr: Player, ...: any)
				local pass = predicate(plr, ...)

				if pass then
					recipients += 1
				end

				return pass
			end, ...)

			recordOut(service, name, kind, OwlProfiler.EstimateSize(...) * recipients)
			return result
		end
	end

	sig.Connect = function(self: any, fn: (...any) -> ())
		return origConnect(self, function(...: any)
			if not _recording then
				fn(...)
				return
			end

			local clockBefore = os.clock()
			fn(...)
			recordHandler(service, name, kind, (os.clock() - clockBefore) * 1000)
		end)
	end

	return sig
end

-- > // Func : Wrap Server Function \\ < --

function OwlProfiler.WrapServerFunction(service: string, name: string, handler: (Player, ...any) -> ...any): (Player, ...any) -> ...any
	if not _installed then
		return handler
	end

	return function(plr: Player, ...: any)
		if not _recording then
			return handler(plr, ...)
		end

		recordIn(service, name, "Function", OwlProfiler.EstimateSize(...), plr)

		local clockBefore = os.clock()
		local results = table.pack(handler(plr, ...))

		recordHandler(service, name, "Function", (os.clock() - clockBefore) * 1000)
		recordOut(service, name, "Function", OwlProfiler.EstimateSize(table.unpack(results, 1, results.n)))

		return table.unpack(results, 1, results.n)
	end
end

-- > // Func : Wrap Client Signal \\ < --

function OwlProfiler.WrapClientSignal(service: string, name: string, sig: any): any
	if not _installed or type(sig) ~= "table" then
		return sig
	end

	local remote = sig._re

	if remote then
		remote.OnClientEvent:Connect(function(...: any)
			if _recording then
				recordIn(service, name, "Signal", OwlProfiler.EstimateSize(...))
			end
		end)
	end

	local origFire = sig.Fire
	local origConnect = sig.Connect

	sig.Fire = function(self: any, ...: any)
		if _recording then
			recordOut(service, name, "Signal", OwlProfiler.EstimateSize(...))
		end

		return origFire(self, ...)
	end

	sig.Connect = function(self: any, fn: (...any) -> ())
		return origConnect(self, function(...: any)
			if not _recording then
				fn(...)
				return
			end

			local clockBefore = os.clock()
			fn(...)
			recordHandler(service, name, "Signal", (os.clock() - clockBefore) * 1000)
		end)
	end

	return sig
end

-- > // Func : Wrap Client Function \\ < --

function OwlProfiler.WrapClientFunction(service: string, name: string, rawFn: (...any) -> any): (...any) -> any
	if not _installed then
		return rawFn
	end

	return function(...: any)
		if not _recording then
			return rawFn(...)
		end

		recordOut(service, name, "Function", OwlProfiler.EstimateSize(...))
		local clockBefore = os.clock()

		return rawFn(...):tap(function(...: any)
			recordHandler(service, name, "Function", (os.clock() - clockBefore) * 1000)
			recordIn(service, name, "Function", OwlProfiler.EstimateSize(...))
		end):catch(function(err: any)
			recordHandler(service, name, "Function", (os.clock() - clockBefore) * 1000)
			error(err, 0)
		end)
	end
end

-- > // Funcs : Reports \\ < --

function OwlProfiler.GetReport(sortBy: SortMode?): {ReportRow}
	local elapsed = math.max(os.clock() - _startedAt, 0.001)
	local rows: {ReportRow} = {}

	for key, entry in pairs(_entries) do
		local calls = entry.OutCalls + entry.InCalls
		local bytes = entry.OutBytes + entry.InBytes

		table.insert(rows, {
			Remote = key,
			Service = entry.Service,
			Name = entry.Name,
			Kind = entry.Kind,
			OutCalls = entry.OutCalls,
			OutBytes = entry.OutBytes,
			InCalls = entry.InCalls,
			InBytes = entry.InBytes,
			Calls = calls,
			Bytes = bytes,
			CallsPerSec = calls / elapsed,
			BytesPerSec = bytes / elapsed,
			AvgBytes = if calls > 0 then bytes / calls else 0,
			HandlerCalls = entry.HandlerCalls,
			AvgHandlerMs = if entry.HandlerCalls > 0 then entry.HandlerMs / entry.HandlerCalls else 0,
			MaxHandlerMs = entry.MaxHandlerMs,
		})
	end

	local mode = sortBy or "Bytes"

	table.sort(rows, function(a, b)
		if mode == "Calls" then
			if a.Calls ~= b.Calls then return a.Calls > b.Calls end
		elseif mode == "Time" then
			if a.MaxHandlerMs ~= b.MaxHandlerMs then return a.MaxHandlerMs > b.MaxHandlerMs end
		elseif mode ~= "Name" then
			if a.Bytes ~= b.Bytes then return a.Bytes > b.Bytes end
		end

		return a.Remote < b.Remote
	end)

	return rows
end

--

function OwlProfiler.GetTotals(): Totals
	local totals = {Elapsed = os.clock() - _startedAt, OutBytes = 0, InBytes = 0, OutCalls = 0, InCalls = 0, Remotes = 0}

	for _, entry in pairs(_entries) do
		totals.Remotes += 1
		totals.OutBytes += entry.OutBytes
		totals.InBytes += entry.InBytes
		totals.OutCalls += entry.OutCalls
		totals.InCalls += entry.InCalls
	end

	return totals
end

--

function OwlProfiler.GetPlayerReport(sortBy: ("Calls" | "Bytes")?): {PlayerRow}
	local elapsed = math.max(os.clock() - _startedAt, 0.001)
	local rows: {PlayerRow} = {}

	for _, entry in pairs(_players) do
		local topRemote, topCalls = "-", 0

		for remote, calls in pairs(entry.Remotes) do
			if calls > topCalls then
				topRemote, topCalls = remote, calls
			end
		end

		table.insert(rows, {
			UserId = entry.UserId,
			Name = entry.Name,
			Calls = entry.Calls,
			Bytes = entry.Bytes,
			CallsPerSec = entry.Calls / elapsed,
			BytesPerSec = entry.Bytes / elapsed,
			TopRemote = ("%s (%d)"):format(topRemote, topCalls),
		})
	end

	local byBytes = sortBy == "Bytes"

	table.sort(rows, function(a, b)
		if byBytes then
			if a.Bytes ~= b.Bytes then return a.Bytes > b.Bytes end
		elseif a.Calls ~= b.Calls then
			return a.Calls > b.Calls
		end

		return a.UserId < b.UserId
	end)

	return rows
end

-- > // Funcs : Panels \\ < --

local function formatBytes(bytes: number): string
	if bytes >= 1048576 then
		return ("%.2f MB"):format(bytes / 1048576)
	elseif bytes >= 1024 then
		return ("%.1f KB"):format(bytes / 1024)
	end

	return ("%d B"):format(math.floor(bytes + 0.5))
end

--

local function shorten(text: string, width: number): string
	if #text <= width then
		return text
	end

	return string.sub(text, 1, width - 3) .. "..."
end

--

local function pad(text: string, width: number, right: boolean?): string
	local value = shorten(text, width)
	local spaces = string.rep(" ", width - #value)

	return if right then spaces .. value else value .. spaces
end

--

local function drawPanel(title: string, headers: {string}, rows: {{string}}, rightAligned: {[number]: boolean}?): string
	local widths = {}

	for i, header in ipairs(headers) do
		widths[i] = #header
	end

	for _, row in ipairs(rows) do
		for i, cell in ipairs(row) do
			widths[i] = math.max(widths[i] or 0, #cell)
		end
	end

	local function separator(): string
		local parts = table.create(#widths)

		for i, width in ipairs(widths) do
			parts[i] = string.rep("-", width + 2)
		end

		return "+" .. table.concat(parts, "+") .. "+"
	end

	local sep = separator()

	if #title + 4 > #sep then
		widths[#widths] += #title + 4 - #sep
		sep = separator()
	end

	local inner = #sep - 4

	local function line(cells: {string}): string
		local parts = table.create(#widths)

		for i, width in ipairs(widths) do
			parts[i] = " " .. pad(cells[i] or "", width, rightAligned and rightAligned[i]) .. " "
		end

		return "|" .. table.concat(parts, "|") .. "|"
	end

	local lines = {"", sep, "| " .. pad(title, inner) .. " |", sep, line(headers), sep}

	if #rows == 0 then
		table.insert(lines, "| " .. pad("(nothing recorded yet)", inner) .. " |")
	end

	for _, row in ipairs(rows) do
		table.insert(lines, line(row))
	end

	table.insert(lines, sep)
	return table.concat(lines, "\n")
end

--

local function remoteRows(rows: {any}, limit: number): {{string}}
	local cells = {}

	for i, row in ipairs(rows) do
		if i > limit then
			break
		end

		table.insert(cells, { shorten(row.Remote, NameWidthLimit),
			row.Kind,
			tostring(row.Calls),
			("%.2f"):format(row.CallsPerSec),
			formatBytes(row.InBytes),
			formatBytes(row.OutBytes),
			formatBytes(row.BytesPerSec) .. "/s",
			("%.3f"):format(row.AvgHandlerMs),
			("%.3f"):format(row.MaxHandlerMs),
		})
	end

	return cells
end

local RemoteHeaders = {"Remote", "Kind", "Calls", "Calls/s", "In", "Out", "Rate", "Avg ms", "Max ms"}
local RemoteRight = {[3] = true, [4] = true, [5] = true, [6] = true, [7] = true, [8] = true, [9] = true}

-- > // Func : Print \\ < --

function OwlProfiler.Print(sortBy: SortMode?, limit: number?)
	if not _installed then
		Log:Warn("The profiler is disabled. Start Owl with Owl.Start({ Profiler = true }).")
		return
	end

	local max = limit or DefaultLimit
	local totals = OwlProfiler.GetTotals()
	local rows = OwlProfiler.GetReport(sortBy)
	local title = ("OWL PROFILER | %s | %.1fs | %d remote(s) | in %s (%d) | out %s (%d) | sorted by %s | sizes are estimates"):format(ContextLabel, totals.Elapsed, totals.Remotes, formatBytes(totals.InBytes), totals.InCalls, formatBytes(totals.OutBytes), totals.OutCalls, sortBy or "Bytes")
	local panels = {drawPanel(title, RemoteHeaders, remoteRows(rows, max), RemoteRight)}
	local slow = OwlProfiler.GetReport("Time")
	local slowCells = {}

	for _, row in ipairs(slow) do
		if #slowCells >= 5 or row.MaxHandlerMs <= 0 then
			break
		end

		table.insert(slowCells, {shorten(row.Remote, NameWidthLimit), row.Kind, tostring(row.HandlerCalls), ("%.3f"):format(row.AvgHandlerMs), ("%.3f"):format(row.MaxHandlerMs)})
	end

	if #slowCells > 0 then
		table.insert(panels, drawPanel("SLOWEST HANDLERS (time includes yields)", {"Remote", "Kind", "Runs", "Avg ms", "Max ms"}, slowCells, {[3] = true, [4] = true, [5] = true}))
	end

	if IsServer then
		local players = OwlProfiler.GetPlayerReport("Calls")
		local playerCells = {}

		for i, row in ipairs(players) do
			if i > 10 then
				break
			end

			table.insert(playerCells, {row.Name, tostring(row.UserId), tostring(row.Calls), ("%.2f"):format(row.CallsPerSec), formatBytes(row.Bytes), shorten(row.TopRemote, NameWidthLimit)})
		end

		table.insert(panels, drawPanel("TOP SENDERS (inbound, per player)", {"Player", "UserId", "Calls", "Calls/s", "Bytes", "Top remote"}, playerCells, {[2] = true, [3] = true, [4] = true, [5] = true}))
	end

	print(table.concat(panels, "\n"))
end

--

function OwlProfiler.PrintPlayers(limit: number?)
	assert(IsServer, "[Owl - Profiler] PrintPlayers is server only.")

	local cells = {}

	for i, row in ipairs(OwlProfiler.GetPlayerReport("Calls")) do
		if i > (limit or DefaultLimit) then
			break
		end

		table.insert(cells, {row.Name, tostring(row.UserId), tostring(row.Calls), ("%.2f"):format(row.CallsPerSec), formatBytes(row.Bytes), formatBytes(row.BytesPerSec) .. "/s", shorten(row.TopRemote, NameWidthLimit)})
	end

	print(drawPanel("OWL PROFILER | PLAYERS (inbound)", {"Player", "UserId", "Calls", "Calls/s", "Bytes", "Rate", "Top remote"}, cells, {[2] = true, [3] = true, [4] = true, [5] = true, [6] = true}))
end

-- > // Funcs : Auto print \\ < --

function OwlProfiler.StartPrinting(interval: number?, sortBy: SortMode?, limit: number?)
	OwlProfiler.StopPrinting()

	local seconds = interval or 10

	_printThread = task.spawn(function()
		while true do
			task.wait(seconds)
			OwlProfiler.Print(sortBy, limit)
		end
	end)
end

--

function OwlProfiler.StopPrinting()
	if _printThread then
		pcall(task.cancel, _printThread)
		_printThread = nil
	end
end

-- > // Funcs : Client report to server Output \\ < --

function OwlProfiler._SetReportSender(sender: (payload: any) -> ())
	_reportSender = sender
end

--

function OwlProfiler.SendToServer(limit: number?)
	assert(not IsServer, "[Owl - Profiler] SendToServer is client only.")

	if not _installed then
		Log:Warn("The profiler is disabled on this client. Start Owl with Owl.Start({ Profiler = true }).")
		return
	end

	if not _reportSender then
		Log:Warn("SendToServer: Owl is not started yet.")
		return
	end

	local rows = {}

	for i, row in ipairs(OwlProfiler.GetReport("Bytes")) do
		if i > math.min(limit or ReportMaxRows, ReportMaxRows) then
			break
		end

		table.insert(rows, {
			Remote = row.Remote,
			Kind = row.Kind,
			Calls = row.Calls,
			CallsPerSec = row.CallsPerSec,
			InBytes = row.InBytes,
			OutBytes = row.OutBytes,
			BytesPerSec = row.BytesPerSec,
			AvgHandlerMs = row.AvgHandlerMs,
			MaxHandlerMs = row.MaxHandlerMs,
		})
	end

	_reportSender({Totals = OwlProfiler.GetTotals(), Rows = rows})
end

--

local function isNumber(value: any): boolean
	return type(value) == "number" and value == value
end

--

function OwlProfiler._OnClientReport(plr: Player, payload: any)
	if not (_installed and IsStudio) or type(payload) ~= "table" then
		return
	end

	local now = os.clock()

	if now - (_lastClientReport[plr] or -math.huge) < ReportCooldown then
		return
	end

	_lastClientReport[plr] = now

	local totals = payload.Totals
	local rows = payload.Rows

	if type(totals) ~= "table" or type(rows) ~= "table" or #rows > ReportMaxRows then
		return
	end

	local clean = {}

	for _, row in ipairs(rows) do
		if type(row) == "table" and type(row.Remote) == "string" and type(row.Kind) == "string"
			and isNumber(row.Calls) and isNumber(row.CallsPerSec) and isNumber(row.InBytes) and isNumber(row.OutBytes)
			and isNumber(row.BytesPerSec) and isNumber(row.AvgHandlerMs) and isNumber(row.MaxHandlerMs) then
			table.insert(clean, row)
		end
	end

	local title = ("OWL PROFILER | Client of %s | %.1fs | %d remote(s) | in %s | out %s | sizes are estimates"):format(
		plr.Name,
		if isNumber(totals.Elapsed) then totals.Elapsed else 0,
		#clean,
		formatBytes(if isNumber(totals.InBytes) then totals.InBytes else 0),
		formatBytes(if isNumber(totals.OutBytes) then totals.OutBytes else 0)
	)

	print(drawPanel(title, RemoteHeaders, remoteRows(clean, ReportMaxRows), RemoteRight))
end

-- > // Func : Destroy \\ < --

function OwlProfiler._Destroy()
	OwlProfiler.StopPrinting()
	table.clear(_entries)
	table.clear(_players)

	_installed = false
	_recording = false
	_reportSender = nil
end

return OwlProfiler