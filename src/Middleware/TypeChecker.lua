--!strict
--[[
				Owl - TypeChecker
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local Signal = require(script.Parent.Parent.Libs.Signal)
local OwlShared = require(script.Parent.Parent.Owl.OwlShared)
local Log = OwlShared.Logger("TypeChecker")

--

local TypeChecker = {}

-- > // Limits applied to every inbound value \\ < --
TypeChecker.Limits = {
	StringMaxLength = 10000,
	BufferMaxLength = 65536,
	TableMaxKeys = 512,
	TableMaxDepth = 8,
}

TypeChecker.WarnCooldown = 5
TypeChecker.Invalid = Signal.new()

-- > // Types \\ < --

export type CheckFn = (value: any, depth: number) -> (boolean, string?)

--

export type Checker = {
	Check: CheckFn,
	Description: string,
	Validate: (self: Checker, value: any) -> (boolean, string?),
}

--

export type Schema = string | Checker | {[any]: any} | number | boolean

--

export type ArgsOptions = {
	Label: string?,
	AllowExtra: boolean?,
}

export type Middleware = (plr: Player, args: {any}) -> boolean

-- > // Checker objects \\ < --

local CheckerMeta = {}
CheckerMeta.__index = CheckerMeta

CheckerMeta.__tostring = function(self: Checker)
	return ("Checker(%s)"):format(self.Description)
end

--

function CheckerMeta:Validate(value: any): (boolean, string?)
	return self.Check(value, 1)
end

--

local function newChecker(check: CheckFn, description: string): Checker
	return setmetatable({Check = check, Description = description}, CheckerMeta) :: any
end

--

local function isChecker(value: any): boolean
	return type(value) == "table" and getmetatable(value) == CheckerMeta
end

-- > // Helpers \\ < --

local function isFinite(n: number): boolean
	return n == n and n ~= math.huge and n ~= -math.huge
end

--

local function allFinite(...: number): boolean
	for i = 1, select("#", ...) do
		if not isFinite((select(i, ...))) then
			return false
		end
	end

	return true
end

--

local function preview(value: any): string
	if type(value) == "string" then
		local short = if #value > 40 then string.sub(value, 1, 40) .. "..." else value
		return ("%q"):format(short)
	end

	local t = typeof(value)

	if t == "Instance" then
		return value.ClassName
	elseif t == "number" then
		if value ~= value then
			return "NaN"
		elseif value == math.huge or value == -math.huge then
			return "inf"
		end

		return tostring(value)
	end

	return t
end

--

local function fieldPath(key: any): string
	if type(key) == "string" and string.match(key, "^[%a_][%w_]*$") then
		return "." .. key
	end

	return "[" .. preview(key) .. "]"
end

-- > // Func : Scan \\ < --

local function scan(value: any, depth: number): (boolean, string?)
	local t = type(value)

	if t == "number" then
		if value ~= value then
			return false, "NaN is not allowed"
		end

		return true, nil

	elseif t == "string" then
		if #value > TypeChecker.Limits.StringMaxLength then
			return false, ("string longer than %d characters"):format(TypeChecker.Limits.StringMaxLength)
		end

		return true, nil

	elseif t == "buffer" then
		if buffer.len(value) > TypeChecker.Limits.BufferMaxLength then
			return false, ("buffer larger than %d bytes"):format(TypeChecker.Limits.BufferMaxLength)
		end

		return true, nil

	elseif t == "table" then
		if depth > TypeChecker.Limits.TableMaxDepth then
			return false, ("table nested deeper than %d levels"):format(TypeChecker.Limits.TableMaxDepth)
		end

		local count = 0

		for key, item in pairs(value) do
			count += 1

			if count > TypeChecker.Limits.TableMaxKeys then
				return false, ("table with more than %d keys"):format(TypeChecker.Limits.TableMaxKeys)
			end

			local ok, err = scan(key, depth + 1)

			if not ok then
				return false, ("key %s: %s"):format(preview(key), tostring(err))
			end

			ok, err = scan(item, depth + 1)

			if not ok then
				return false, ("%s: %s"):format(fieldPath(key), tostring(err))
			end
		end
	end

	return true, nil
end

-- > // Type names \\ < --

local Primitives = {"any", "number", "integer", "string", "boolean", "table", "function", "thread", "buffer", "userdata"}

local Datatypes = {
	"Instance", "Vector2", "Vector3", "CFrame", "Color3", "BrickColor", "UDim", "UDim2", "Rect", "Region3", "Ray",
	"Enum", "EnumItem", "TweenInfo", "NumberRange", "NumberSequence", "ColorSequence", "DateTime", "Font",
}

local DatatypeSet: {[string]: boolean} = {}
local AllNames: {string} = {"nil"}

for _, name in ipairs(Primitives) do
	table.insert(AllNames, name)
end

for _, name in ipairs(Datatypes) do
	DatatypeSet[name] = true
	table.insert(AllNames, name)
end

-- > // Datatypes that can carry NaN / inf components \\ < --

local FiniteChecks: {[string]: (any) -> boolean} = {
	Vector2 = function(v) return allFinite(v.X, v.Y) end,
	Vector3 = function(v) return allFinite(v.X, v.Y, v.Z) end,
	CFrame = function(v) return allFinite(v:GetComponents()) end,
	Color3 = function(v) return allFinite(v.R, v.G, v.B) end,
	UDim = function(v) return allFinite(v.Scale, v.Offset) end,
	UDim2 = function(v) return allFinite(v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset) end,
}

-- > // Func : Resolve Token \\ < --

local function expected(name: string, value: any): (boolean, string)
	return false, ("expected %s, got %s"):format(name, preview(value))
end

--

local function resolveToken(token: string, spec: string): CheckFn
	if token == "any" then
		return scan

	elseif token == "number" then
		return function(v)
			if type(v) ~= "number" then return expected("number", v) end
			if not isFinite(v) then return false, ("expected a finite number, got %s"):format(preview(v)) end
			return true, nil
		end

	elseif token == "integer" then
		return function(v)
			if type(v) ~= "number" then return expected("integer", v) end
			if not isFinite(v) or v % 1 ~= 0 then return false, ("expected an integer, got %s"):format(preview(v)) end
			return true, nil
		end

	elseif token == "string" then
		return function(v)
			if type(v) ~= "string" then return expected("string", v) end
			return scan(v, 1)
		end

	elseif token == "table" then
		return function(v, depth)
			if type(v) ~= "table" then return expected("table", v) end
			return scan(v, depth)
		end

	elseif token == "buffer" then
		return function(v)
			if typeof(v) ~= "buffer" then return expected("buffer", v) end
			return scan(v, 1)
		end

	elseif token == "boolean" or token == "function" or token == "thread" or token == "userdata" then
		return function(v)
			if type(v) ~= token then return expected(token, v) end
			return true, nil
		end

	elseif DatatypeSet[token] then
		local finiteCheck = FiniteChecks[token]

		return function(v)
			if typeof(v) ~= token then return expected(token, v) end

			if finiteCheck and not finiteCheck(v) then
				return false, ("%s with NaN or infinite components"):format(token)
			end

			return true, nil
		end
	end

	local suggestion = OwlShared.ClosestMatch(token, AllNames, if #token <= 5 then 1 else 2)

	if suggestion and suggestion ~= token then
		local where = if spec ~= token then (" in %q"):format(spec) else ""
		error(("[Owl - TypeChecker] Unknown type %q%s. Did you mean %q ?"):format(token, where, suggestion), 0)
	end

	return function(v)
		if typeof(v) == "Instance" and v:IsA(token) then
			return true, nil
		end

		return expected(token, v)
	end
end

-- > // Func : Compile String Spec \\ < --

local function compileString(spec: string): Checker
	local optional = string.find(spec, "?", 1, true) ~= nil
	local checks: {CheckFn} = {}

	for token in string.gmatch(spec, "[^|%s%?]+") do
		if token == "nil" then
			optional = true
		else
			table.insert(checks, resolveToken(token, spec))
		end
	end

	return newChecker(function(value, depth)
		if value == nil then
			if optional then
				return true, nil
			end

			return false, ("expected %s, got nil"):format(spec)
		end

		if #checks == 0 then
			return false, ("expected nil, got %s"):format(preview(value))
		end

		local firstErr: string? = nil

		for _, check in ipairs(checks) do
			local ok, err = check(value, depth)

			if ok then
				return true, nil
			end

			firstErr = firstErr or err
		end

		if #checks == 1 then
			return false, firstErr
		end

		return false, ("expected %s, got %s"):format(spec, preview(value))
	end, spec)
end

-- > // Func : Compile \\ < --

local compile: (schema: any) -> Checker

compile = function(schema: any): Checker
	if isChecker(schema) then
		return schema
	end

	local t = type(schema)

	if t == "string" then
		return compileString(schema)
	elseif t == "table" then
		if schema.__array ~= nil then
			return TypeChecker.array(schema.__array)
		end

		return TypeChecker.shape(schema)
	elseif t == "number" or t == "boolean" then
		return TypeChecker.literal(schema)
	end

	error(("[Owl - TypeChecker] Invalid schema: %s."):format(tostring(schema)), 0)
end

-- > // Builders \\ < --

function TypeChecker.number(opts: {Min: number?, Max: number?, Integer: boolean?, AllowInfinite: boolean?}?): Checker
	local o: {Min: number?, Max: number?, Integer: boolean?, AllowInfinite: boolean?} = opts or {}
	local description = if o.Integer then "integer" else "number"

	return newChecker(function(v)
		if type(v) ~= "number" then return expected(description, v) end
		if v ~= v then return false, "NaN is not allowed" end

		if not o.AllowInfinite and not isFinite(v) then
			return false, "infinite numbers are not allowed"
		end

		if o.Integer and v % 1 ~= 0 then
			return false, ("expected an integer, got %s"):format(preview(v))
		end

		if o.Min and v < o.Min then
			return false, ("must be >= %s, got %s"):format(tostring(o.Min), preview(v))
		end

		if o.Max and v > o.Max then
			return false, ("must be <= %s, got %s"):format(tostring(o.Max), preview(v))
		end

		return true, nil
	end, description)
end

--

function TypeChecker.integer(opts: {Min: number?, Max: number?}?): Checker
	local o = table.clone(opts or {}) :: any
	o.Integer = true

	return TypeChecker.number(o)
end

--

function TypeChecker.string(opts: {MinLength: number?, MaxLength: number?, Pattern: string?}?): Checker
	local o: {MinLength: number?, MaxLength: number?, Pattern: string?} = opts or {}

	return newChecker(function(v)
		if type(v) ~= "string" then return expected("string", v) end

		local maxLength = o.MaxLength or TypeChecker.Limits.StringMaxLength

		if #v > maxLength then
			return false, ("string longer than %d characters"):format(maxLength)
		end

		if o.MinLength and #v < o.MinLength then
			return false, ("string shorter than %d characters"):format(o.MinLength)
		end

		if o.Pattern and not string.find(v, o.Pattern) then
			return false, ("%s does not match the expected format"):format(preview(v))
		end

		return true, nil
	end, "string")
end

--

function TypeChecker.literal(...: any): Checker
	local values = table.pack(...)
	local set: {[any]: boolean} = {}
	local names: {string} = {}

	for i = 1, values.n do
		local value = values[i]
		assert(value ~= nil and value == value, "[Owl - TypeChecker] literal() cannot take nil or NaN.")
		set[value] = true
		table.insert(names, preview(value))
	end

	local description = table.concat(names, " | ")

	return newChecker(function(v)
		if v ~= nil and v == v and set[v] then
			return true, nil
		end

		return false, ("expected %s, got %s"):format(description, preview(v))
	end, description)
end

--

function TypeChecker.enum(values: {any}): Checker
	return TypeChecker.literal(table.unpack(values))
end

--

function TypeChecker.array(itemSchema: Schema, opts: {MinLength: number?, MaxLength: number?}?): Checker
	local item = compile(itemSchema)
	local o: {MinLength: number?, MaxLength: number?} = opts or {}

	return newChecker(function(v, depth)
		if type(v) ~= "table" then return expected("array", v) end

		if depth > TypeChecker.Limits.TableMaxDepth then
			return false, "array nested too deep"
		end

		local maxLength = o.MaxLength or TypeChecker.Limits.TableMaxKeys
		local count = 0

		for key in pairs(v) do
			count += 1

			if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
				return false, ("expected an array (keys 1..n), found the key %s"):format(preview(key))
			end

			if count > maxLength then
				return false, ("array longer than %d"):format(maxLength)
			end
		end

		for i = 1, count do
			local element = v[i]

			if element == nil then
				return false, "array with holes (nil in the middle)"
			end

			local ok, err = item.Check(element, depth + 1)

			if not ok then
				return false, ("[%d]: %s"):format(i, tostring(err))
			end
		end

		if o.MinLength and count < o.MinLength then
			return false, ("array shorter than %d"):format(o.MinLength)
		end

		return true, nil
	end, ("{%s}"):format(item.Description))
end

--

function TypeChecker.map(keySchema: Schema, valueSchema: Schema, opts: {MaxKeys: number?} | {}?): Checker
	local keyCheck = compile(keySchema)
	local valueCheck = compile(valueSchema)
	local o = opts or {}

	return newChecker(function(v, depth)
		if type(v) ~= "table" then return expected("table", v) end

		if depth > TypeChecker.Limits.TableMaxDepth then
			return false, "table nested too deep"
		end

		local maxKeys = (o :: any).MaxKeys or TypeChecker.Limits.TableMaxKeys
		local count = 0

		for key, item in pairs(v) do
			count += 1

			if count > maxKeys then
				return false, ("table with more than %d keys"):format(maxKeys)
			end

			local ok, err = keyCheck.Check(key, depth + 1)

			if not ok then
				return false, ("key %s: %s"):format(preview(key), tostring(err))
			end

			ok, err = valueCheck.Check(item, depth + 1)

			if not ok then
				return false, ("%s: %s"):format(fieldPath(key), tostring(err))
			end
		end

		return true, nil
	end, ("{[%s]: %s}"):format(keyCheck.Description, valueCheck.Description))
end

--

function TypeChecker.shape(fields: {[any]: Schema}, opts: {Exact: boolean?}?): Checker
	local checks: {[any]: Checker} = {}
	local exact = opts ~= nil and opts.Exact == true

	for key, sub in pairs(fields) do
		checks[key] = compile(sub)
	end

	return newChecker(function(v, depth)
		if type(v) ~= "table" then return expected("table", v) end

		if depth > TypeChecker.Limits.TableMaxDepth then
			return false, "table nested too deep"
		end

		for key, check in pairs(checks) do
			local ok, err = check.Check(v[key], depth + 1)

			if not ok then
				return false, ("%s: %s"):format(fieldPath(key), tostring(err))
			end
		end

		local count = 0

		for key, item in pairs(v) do
			count += 1

			if count > TypeChecker.Limits.TableMaxKeys then
				return false, ("table with more than %d keys"):format(TypeChecker.Limits.TableMaxKeys)
			end

			if checks[key] == nil then
				if exact then
					return false, ("unexpected key %s"):format(preview(key))
				end

				local ok, err = scan(key, depth + 1)

				if ok then
					ok, err = scan(item, depth + 1)
				end

				if not ok then
					return false, ("%s: %s"):format(fieldPath(key), tostring(err))
				end
			end
		end

		return true, nil
	end, if exact then "exact table" else "table")
end

--

function TypeChecker.exact(fields: {[any]: Schema}): Checker
	return TypeChecker.shape(fields, {Exact = true})
end

--

function TypeChecker.optional(schema: Schema): Checker
	local inner = compile(schema)

	return newChecker(function(v, depth)
		if v == nil then
			return true, nil
		end

		return inner.Check(v, depth)
	end, inner.Description .. "?")
end

--

function TypeChecker.union(...: Schema): Checker
	local checks: {Checker} = {}
	local names: {string} = {}

	for _, schema in ipairs({...}) do
		local check = compile(schema)
		table.insert(checks, check)
		table.insert(names, check.Description)
	end

	local description = table.concat(names, " | ")

	return newChecker(function(v, depth)
		for _, check in ipairs(checks) do
			if check.Check(v, depth) then
				return true, nil
			end
		end

		return false, ("expected %s, got %s"):format(description, preview(v))
	end, description)
end

--

function TypeChecker.instance(className: string?, opts: {DescendantOf: Instance?}?): Checker
	local class = className or "Instance"
	local ancestor = opts and opts.DescendantOf

	return newChecker(function(v)
		if typeof(v) ~= "Instance" or not v:IsA(class) then
			return expected(class, v)
		end

		if ancestor and not v:IsDescendantOf(ancestor) then
			return false, ("%s is not inside %s"):format(v:GetFullName(), ancestor:GetFullName())
		end

		return true, nil
	end, class)
end

--

function TypeChecker.enumItem(enumType: Enum): Checker
	local description = tostring(enumType)

	return newChecker(function(v)
		if typeof(v) == "EnumItem" and v.EnumType == enumType then
			return true, nil
		end

		return expected(description, v)
	end, description)
end

--

function TypeChecker.custom(fn: (value: any) -> (boolean, string?), description: string?): Checker
	assert(type(fn) == "function", "[Owl - TypeChecker] custom expects a function.")

	return newChecker(function(v)
		local ok, result, err = pcall(fn, v)

		if not ok then
			return false, ("custom check errored: %s"):format(tostring(result))
		end

		if result then
			return true, nil
		end

		return false, err or ("%s rejected"):format(description or "custom check")
	end, description or "custom")
end

-- > // Funcs : Direct validation \\ < --

function TypeChecker.checker(schema: Schema): Checker
	return compile(schema)
end

--

function TypeChecker.validate(value: any, schema: Schema): (boolean, string?)
	return compile(schema).Check(value, 1)
end

--

function TypeChecker.compile(schema: Schema): (value: any) -> (boolean, string?)
	local check = compile(schema)

	return function(value: any)
		return check.Check(value, 1)
	end
end

-- > // Func : Report \\ < --

local _warns: {[any]: {At: number, Suppressed: number}} = setmetatable({}, {__mode = "k"}) :: any

local function report(plr: Player?, label: string, err: string, direction: "Inbound" | "Outbound")
	TypeChecker.Invalid:Fire(plr, label, err, direction)

	local key: any = plr or label
	local now = os.clock()
	local entry = _warns[key]

	if entry and now - entry.At < TypeChecker.WarnCooldown then
		entry.Suppressed += 1
		return
	end

	local hidden = if entry then entry.Suppressed else 0
	_warns[key] = {At = now, Suppressed = 0}

	local who = if typeof(plr) == "Instance" then ("%s (%d)"):format(plr.Name, plr.UserId) else "?"
	local extra = if hidden > 0 then (" (+%d similar warning(s) hidden)"):format(hidden) else ""

	if direction == "Inbound" then
		Log:Warn("%s sent invalid data to %s: %s%s", who, label, err, extra)
	else
		Log:Warn("%s returned invalid data to %s: %s%s", label, who, err, extra)
	end
end

-- > // Funcs : Middleware \\ < --

local function compileList(schemas: {Schema}, context: string): {Checker}
	assert(type(schemas) == "table", ("[Owl - TypeChecker] %s expects a table of schemas."):format(context))

	local checks: {Checker} = {}

	for i = 1, #schemas do
		local ok, result = pcall(compile, schemas[i])

		if not ok then
			error(("%s\n  > %s, schema #%d"):format(tostring(result), context, i), 0)
		end

		checks[i] = result
	end

	return checks
end

--

function TypeChecker.compileArgs(schemas: {Schema}, opts: ArgsOptions?): Middleware
	local label = (opts and opts.Label) or "a remote"
	local checks = compileList(schemas, ("Args of %s"):format(label))
	local allowExtra = opts ~= nil and opts.AllowExtra == true
	local count = #checks

	return function(plr: Player, args: {any}): boolean
		local n = (args :: any).n or #args

		if not allowExtra and n > count then
			report(plr, label, ("expected at most %d argument(s), got %d"):format(count, n), "Inbound")
			return false
		end

		for i = 1, count do
			local ok, err = checks[i].Check(args[i], 1)

			if not ok then
				report(plr, label, ("argument #%d: %s"):format(i, tostring(err)), "Inbound")
				return false
			end
		end

		for i = count + 1, n do
			local ok, err = scan(args[i], 1)

			if not ok then
				report(plr, label, ("argument #%d: %s"):format(i, tostring(err)), "Inbound")
				return false
			end
		end

		return true
	end
end

--

function TypeChecker.args(...: Schema): Middleware
	return TypeChecker.compileArgs({...})
end

--

function TypeChecker.argsAllowExtra(...: Schema): Middleware
	return TypeChecker.compileArgs({...}, {AllowExtra = true})
end

--

function TypeChecker.compileReturns(schemas: {Schema}, opts: ArgsOptions?): Middleware
	local label = (opts and opts.Label) or "a remote"
	local checks = compileList(schemas, ("Returns of %s"):format(label))
	local allowExtra = opts ~= nil and opts.AllowExtra == true
	local count = #checks

	return function(plr: Player, results: {any}): boolean
		local n = (results :: any).n or #results

		if not allowExtra and n > count then
			report(plr, label, ("expected at most %d return value(s), got %d"):format(count, n), "Outbound")
			return false
		end

		for i = 1, count do
			local ok, err = checks[i].Check(results[i], 1)

			if not ok then
				report(plr, label, ("return #%d: %s"):format(i, tostring(err)), "Outbound")
				return false
			end
		end

		return true
	end
end

--

function TypeChecker.returns(...: Schema): Middleware
	return TypeChecker.compileReturns({...})
end

--

function TypeChecker.payload(opts: {Label: string?}?): Middleware
	local label = (opts and opts.Label) or "a remote"

	return function(plr: Player, args: {any}): boolean
		for i = 1, (args :: any).n or #args do
			local ok, err = scan(args[i], 1)

			if not ok then
				report(plr, label, ("argument #%d: %s (raise TypeChecker.Limits if this is legit)"):format(i, tostring(err)), "Inbound")
				return false
			end
		end

		return true
	end
end

return TypeChecker