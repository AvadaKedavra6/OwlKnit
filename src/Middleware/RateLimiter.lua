--!strict
--[[
				Owl - RateLimiter
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

--

local Signal = require(script.Parent.Parent.Libs.Signal)
local OwlShared = require(script.Parent.Parent.Owl.OwlShared)
local Log = OwlShared.Logger("RateLimiter")

--

local IsServer = RunService:IsServer()

local DefaultWindow = 1
local DefaultWarnCooldown = 5
local DefaultDecay = 0.1
local DefaultBanDuration = 300
local StaleAfter = 600
local CleanupInterval = 60

--

local RateLimiter = {}
RateLimiter.Limited = Signal.new()
RateLimiter.Penalized = Signal.new()

-- > // Types \\ < --

export type PenaltyConfig = {
	enabled: boolean,
	warnThreshold: number?,
	kickThreshold: number?,
	banThreshold: number?,
	banDuration: number?,
	decay: number?,
	kickMessage: string?,
	banMessage: string?,
	useBanApi: boolean?,
}

--

export type RateLimiterOptions = {
	maxCalls: number,
	window: number?,
	global: boolean?,
	warnCooldown: number?,
	label: string?,
	penalty: PenaltyConfig?,
}

--

export type Middleware = (plr: Player, args: {any}) -> boolean

--

type Record = {
	Tokens: number,
	LastRefill: number,
	Violations: number,
	LastDecay: number,
	LastViolation: number,
	WarnedAt: number,
	LastSeen: number,
}

--

type BanEntry = {
	Until: number,
	Message: string,
	Label: string,
}

-- > // States \\ < --

local _bans: {[number]: BanEntry} = {}

-- > // Option keys \\ < --

local OptionKeys = {
	maxCalls = true, window = true, global = true, warnCooldown = true, label = true, penalty = true,
	MaxCalls = true, Window = true, Global = true, WarnCooldown = true, Label = true, Penalty = true,
}

local PenaltyKeys = {
	enabled = true, warnThreshold = true, kickThreshold = true, banThreshold = true, banDuration = true,
	decay = true, kickMessage = true, banMessage = true, useBanApi = true,
	Enabled = true, WarnThreshold = true, KickThreshold = true, BanThreshold = true, BanDuration = true,
	Decay = true, KickMessage = true, BanMessage = true, UseBanApi = true,
}

--

local function read(tbl: {[string]: any}, camel: string): any
	local value = tbl[camel]

	if value == nil then
		value = tbl[string.upper(string.sub(camel, 1, 1)) .. string.sub(camel, 2)]
	end

	return value
end

--

local function who(plr: Player?): string
	return if typeof(plr) == "Instance" then ("%s (%d)"):format(plr.Name, plr.UserId) else "?"
end

-- > // Funcs : Bans \\ < --

function RateLimiter.Ban(plr: Player, duration: number, message: string?, opts: {Label: string?, UseBanApi: boolean?}?)
	assert(IsServer, "[Owl - RateLimiter] Ban can only be used on the server.")
	assert(typeof(plr) == "Instance" and plr:IsA("Player"), "[Owl - RateLimiter] Ban expects a Player.")
	assert(type(duration) == "number" and duration > 0, "[Owl - RateLimiter] Ban duration must be a positive number of seconds.")

	local label = (opts and opts.Label) or "manual"
	local text = message or "[Owl] You are temporarily banned for spamming requests."
	local userId = plr.UserId

	_bans[userId] = {Until = os.clock() + duration, Message = text, Label = label}

	Log:Warn("%s banned for %gs (%s).", who(plr), duration, label)
	RateLimiter.Penalized:Fire(plr, label, "Ban")

	if opts and opts.UseBanApi then
		task.spawn(function()
			local ok, err = pcall(function()
				Players:BanAsync({
					UserIds = {userId},
					ApplyToUniverse = true,
					Duration = math.max(1, math.ceil(duration)),
					DisplayReason = text,
					PrivateReason = ("[Owl] Rate limit on %s"):format(label),
					ExcludeAltAccounts = false,
				})
			end)

			if not ok then
				Log:Warn("BanAsync failed for %d (Studio or the Ban API is not enabled): %s", userId, tostring(err))
			end
		end)
	end

	task.defer(function()
		if plr.Parent then
			plr:Kick(text)
		end
	end)
end

--

function RateLimiter.Unban(userId: number)
	_bans[userId] = nil
end

--

function RateLimiter.IsBanned(userId: number): boolean
	local ban = _bans[userId]

	if ban and ban.Until <= os.clock() then
		_bans[userId] = nil
		return false
	end

	return ban ~= nil
end

-- > // Banned players that come back to this server are kicked again \\ < --
if IsServer then
	Players.PlayerAdded:Connect(function(plr: Player)
		if RateLimiter.IsBanned(plr.UserId) then
			plr:Kick(_bans[plr.UserId].Message)
		end
	end)
end

-- > // Func : New \\ < --

function RateLimiter.new(opts: RateLimiterOptions): Middleware
	assert(type(opts) == "table", "[Owl - RateLimiter] opts must be a table.")
	OwlShared.WarnUnknownKeys(opts, OptionKeys, "RateLimiter.new", Log)

	local maxCalls = read(opts, "maxCalls")
	local window = read(opts, "window") or DefaultWindow

	assert(type(maxCalls) == "number" and maxCalls > 0, "[Owl - RateLimiter] maxCalls must be a positive number.")
	assert(type(window) == "number" and window > 0, "[Owl - RateLimiter] window must be a positive number of seconds.")

	local isGlobal = read(opts, "global") == true
	local warnCooldown = read(opts, "warnCooldown") or DefaultWarnCooldown
	local label = read(opts, "label") or "remote"

	local penalty = read(opts, "penalty") or {}
	OwlShared.WarnUnknownKeys(penalty, PenaltyKeys, "RateLimiter penalty", Log)

	local penaltyOn = read(penalty, "enabled") == true

	if penaltyOn and isGlobal then
		Log:Warn("RateLimiter %q: penalties are ignored with global = true (they would punish whoever made the last call).", label)
		penaltyOn = false
	end

	local warnThreshold = read(penalty, "warnThreshold") or 3
	local kickThreshold = read(penalty, "kickThreshold") or 10
	local banThreshold = read(penalty, "banThreshold") or 20
	local banDuration = read(penalty, "banDuration") or DefaultBanDuration
	local decay = read(penalty, "decay") or DefaultDecay
	local kickMessage = read(penalty, "kickMessage") or "[Owl] Too many requests."
	local banMessage = read(penalty, "banMessage") or "[Owl] You are temporarily banned for spamming requests."
	local useBanApi = read(penalty, "useBanApi") == true

	local capacity = maxCalls
	local refillRate = maxCalls / window
	local records: {[number]: Record} = {}
	local lastCleanup = os.clock()

	local function cleanup(now: number)
		for key, record in pairs(records) do
			if now - record.LastSeen > StaleAfter then
				records[key] = nil
			end
		end
	end

	local function applyPenalty(plr: Player, violations: number): boolean
		if banThreshold and violations >= banThreshold then
			RateLimiter.Ban(plr, banDuration, banMessage, {Label = label, UseBanApi = useBanApi})
			return true

		elseif kickThreshold and violations >= kickThreshold then
			Log:Warn("%s kicked for spamming %q (%.1f violations).", who(plr), label, violations)
			RateLimiter.Penalized:Fire(plr, label, "Kick")

			task.defer(function()
				if plr.Parent then
					plr:Kick(kickMessage)
				end
			end)

			return true

		elseif warnThreshold and violations >= warnThreshold then
			RateLimiter.Penalized:Fire(plr, label, "Warn")
		end

		return false
	end

	return function(plr: Player, _args: {any}): boolean
		local now = os.clock()

		if now - lastCleanup > CleanupInterval then
			lastCleanup = now
			cleanup(now)
		end

		local userId = if typeof(plr) == "Instance" then plr.UserId else 0

		if penaltyOn and RateLimiter.IsBanned(userId) then
			return false
		end

		local key = if isGlobal then 0 else userId
		local record = records[key]

		if not record then
			record = {
				Tokens = capacity,
				LastRefill = now,
				Violations = 0,
				LastDecay = now,
				LastViolation = -math.huge,
				WarnedAt = -math.huge,
				LastSeen = now,
			}

			records[key] = record
		end

		record.LastSeen = now
		record.Tokens = math.min(capacity, record.Tokens + (now - record.LastRefill) * refillRate)
		record.LastRefill = now

		if record.Tokens >= 1 then
			record.Tokens -= 1
			return true
		end

		record.Violations = math.max(0, record.Violations - (now - record.LastDecay) * decay)
		record.LastDecay = now

		local newViolation = now - record.LastViolation >= window

		if newViolation then
			record.LastViolation = now
			record.Violations += 1
		end

		RateLimiter.Limited:Fire(plr, label, record.Violations)

		if penaltyOn and newViolation and typeof(plr) == "Instance" and applyPenalty(plr, record.Violations) then
			return false
		end

		if now - record.WarnedAt >= warnCooldown then
			record.WarnedAt = now

			if isGlobal then
				Log:Warn("Global rate limit hit on %q (%g call(s) per %gs).", label, maxCalls, window)
			else
				Log:Warn("%s hit the rate limit on %q (%g call(s) per %gs, %.1f violation(s)).", who(plr), label, maxCalls, window, record.Violations)
			end
		end

		return false
	end
end

-- > // Funcs : Shortcuts \\ < --

function RateLimiter.perPlayer(maxCalls: number, window: number?, label: string?, penalty: PenaltyConfig?): Middleware
	return RateLimiter.new({
		maxCalls = maxCalls,
		window = window,
		global = false,
		label = label or "remote",
		penalty = penalty,
	})
end

--

function RateLimiter.global(maxCalls: number, window: number?, label: string?): Middleware
	return RateLimiter.new({
		maxCalls = maxCalls,
		window = window,
		global = true,
		label = label or "remote",
	})
end

--

function RateLimiter.strict(maxCalls: number, window: number?, label: string?): Middleware
	return RateLimiter.new({
		maxCalls = maxCalls,
		window = window,
		global = false,
		label = label or "remote",
		penalty = {
			enabled = true,
			warnThreshold = 2,
			kickThreshold = 5,
			banThreshold = 10,
			banDuration = 60,
			decay = 0.05,
			kickMessage = "[Owl] Kicked for spamming requests.",
			banMessage = "[Owl] Banned for 60s for spamming requests.",
		},
	})
end

return RateLimiter