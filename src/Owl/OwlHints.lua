--!strict
--[[
				Owl - Hints
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local OwlHints = {}

-- > // Types \\ < --

export type HintContext = "Require" | "OwlInit" | "OwlStart" | "OwlDestroy" | "Hook" | "Remote" | "Component" | "Middleware"

--

export type HintOptions = {
	Contexts: {string}?,
	Plain: boolean?,
}

--

type Rule = {
	Pattern: string,
	Hint: string,
	Plain: boolean,
	Contexts: {[string]: boolean}?,
}

-- > // States \\ < --

local _custom: {Rule} = {}
local _builtin: {Rule} = {}

-- > // Func : Make Rule \\ < --

local function makeRule(pattern: string, hint: string, opts: HintOptions?): Rule
	assert(type(pattern) == "string" and #pattern > 0, "[Owl - Hints] The pattern must be a non empty string.")
	assert(type(hint) == "string" and #hint > 0, "[Owl - Hints] The hint must be a non empty string.")

	local contexts: {[string]: boolean}? = nil

	if opts and opts.Contexts then
		contexts = {}

		for _, context in ipairs(opts.Contexts) do
			(contexts :: any)[context] = true
		end
	end

	return {
		Pattern = pattern,
		Hint = hint,
		Plain = opts ~= nil and opts.Plain == true,
		Contexts = contexts,
	}
end

--

local function builtin(pattern: string, hint: string, opts: HintOptions?)
	table.insert(_builtin, makeRule(pattern, hint, opts))
end

-- > // Built-in rules \\ < --

builtin("did not return exactly one value", "A ModuleScript must end with exactly one `return`, e.g. `return MyService`. Check the last line of the module.", {Plain = true})
builtin("required recursively", "Two modules require each other. Don't require services from each other at the top of a module: use `Owl.GetService(\"Name\")` inside OwlInit / OwlStart, and declare the order with `Dependencies`.", {Plain = true})
builtin("experienced an error while loading", "The real error is printed just above, in red. Fix that one first.", {Plain = true})

--

builtin("attempt to index nil", "Something is still nil during OwlInit. If it comes from another service, add that service to `Dependencies` so its OwlInit runs first.", {Contexts = {"OwlInit"}})
builtin("attempt to index nil", "Values sent by a client can be nil or anything. Validate them: `Owl.Remote(fn, { Args = {\"string\", \"number\"} })`.", {Contexts = {"Remote"}})
builtin("attempt to perform arithmetic", "Values sent by a client can be anything (even NaN). Validate them: `Owl.Remote(fn, { Args = {\"number\"} })`.", {Contexts = {"Remote"}})
builtin("attempt to compare", "Values sent by a client can be anything. Validate them: `Owl.Remote(fn, { Args = {...} })`.", {Contexts = {"Remote"}})
builtin("attempt to index nil", "This hook can run before the player's data exists. For anything that needs a profile, use OwlOnPlayerReady or OwlOnProfileLoaded instead of OwlOnPlayerAdded.", {Contexts = {"Hook"}})
builtin("attempt to index nil", "A child of the tagged Instance may not exist yet (replication, StreamingEnabled). List it in `Requires = {\"ChildName\"}` so OwlConstruct waits for it.", {Contexts = {"Component"}})

--

builtin("attempt to index nil with '([^']+)'", "Something is nil when you read `.%1` on it: a variable, a FindFirstChild result or a table field that doesn't exist. For Instances that load later, use `:WaitForChild(\"...\")`.")
builtin("attempt to index (%a+) with '([^']+)'", "You read `.%2` on a %1, not on a table or an Instance. Check what this variable really contains.")
builtin("attempt to call a nil value %(method '([^']+)'%)", "`:%1()` doesn't exist on this object. Check the spelling, and that the object is the one you think it is.")
builtin("attempt to call a nil value %(field '([^']+)'%)", "`.%1` is nil, not a function. Check the spelling, or that the module really exports it.")
builtin("attempt to call a nil value", "You are calling something that is nil: a misspelled function, or a function that isn't defined yet at this point.")
builtin("attempt to call a (%a+) value", "You are calling a %1 as if it were a function.")
builtin("attempt to perform arithmetic.-nil", "A value used in a calculation is nil. Give it a default (`value or 0`), or add the key to your data schema.")
builtin("attempt to perform arithmetic.-string", "A number is actually a string here. Convert it with `tonumber(value)`.")
builtin("attempt to compare.-nil", "One side of the comparison is nil. Check both values exist before comparing them.")
builtin("attempt to compare", "Only numbers with numbers (or strings with strings) can be compared with < and >.")
builtin("attempt to concatenate", "Only strings and numbers can be joined with `..`. Wrap the value with `tostring(value)`.")
builtin("to 'i?pairs' %(table expected, got nil%)", "You loop over a table that doesn't exist. Check it, or default it with `t or {}`.")
builtin("invalid argument #%d+ to 'format'", "string.format got a value of the wrong type. When unsure, use `%s` with `tostring(value)`.")

--

builtin("([%w_]+) is not a valid member of", "`%1` doesn't exist (yet). Use `:WaitForChild(\"%1\")` for things that load or replicate later, or `:FindFirstChild(\"%1\")` to test for it. With StreamingEnabled, far away parts are not on the client.")
builtin("Expected ':' not '.' calling member function ([%w_]+)", "Call methods with `:`, like `object:%1(...)`, not `object.%1(...)`.")
builtin("Unable to cast", "A Roblox API received a value of the wrong type (a string instead of a number or an Enum, for example).", {Plain = true})
builtin("Cannot store", "DataStores only accept strings, numbers, booleans and tables of them. No Instances, functions, Vector3 / CFrame, nor tables mixing array and dictionary keys.", {Plain = true})
builtin("Script timeout", "A loop runs without ever yielding. Add `task.wait()` inside long `while` / `for` loops.", {Plain = true})
builtin("stack overflow", "Infinite recursion: a function (or an __index) ends up calling itself again and again.", {Plain = true})
builtin("attempt to yield across", "You can't wait here (metamethod, table.sort comparator, some callbacks). Move the yielding code into `task.spawn(...)`.", {Plain = true})
builtin("cannot resume dead coroutine", "This thread has already finished: don't resume or cancel it a second time.", {Plain = true})
builtin("attempt to modify a readonly table", "This table is frozen (table.freeze). Owl.Config is frozen once Owl.Start() resolved: pass your options to Owl.Start({ ... }) instead.", {Plain = true})

--

builtin("Owl.Start() has already been called", "Call Owl.Start() once per side: one server Script and one LocalScript.", {Plain = true})
builtin("before Owl.Start()", "Load every module first (Owl.AddServices / Owl.AddControllers), then call Owl.Start().", {Plain = true})
builtin("Dependency cycle", "Break the cycle: one of these items doesn't really need the other during OwlInit. Remove it from Dependencies and use it in OwlStart instead.", {Plain = true})

-- > // Func : Apply Rule \\ < --

local function apply(rule: Rule, line: string, context: string?): string?
	if rule.Contexts and (context == nil or not rule.Contexts[context]) then
		return nil
	end

	if rule.Plain then
		return if string.find(line, rule.Pattern, 1, true) then rule.Hint else nil
	end

	local captures = table.pack(string.match(line, rule.Pattern))

	if captures[1] == nil then
		return nil
	end

	return (string.gsub(rule.Hint, "%%(%d)", function(index: string)
		local value = captures[tonumber(index) :: number]
		return if value ~= nil then tostring(value) else ""
	end))
end

-- > // Func : Find \\ < --

function OwlHints.Find(message: string, context: string?): string?
	local line = string.match(message, "^[^\n]*") or message

	for _, rule in ipairs(_custom) do
		local hint = apply(rule, line, context)
		if hint then return hint end
	end

	for _, rule in ipairs(_builtin) do
		local hint = apply(rule, line, context)
		if hint then return hint end
	end

	return nil
end

-- > // Func : Format \\ < --

function OwlHints.Format(message: string, context: string?): string
	local hint = OwlHints.Find(message, context)

	if not hint then
		return message
	end

	return ("%s\n    hint: %s"):format(message, hint)
end

-- > // Funcs : Custom rules \\ < --

function OwlHints.Add(pattern: string, hint: string, opts: HintOptions?)
	table.insert(_custom, makeRule(pattern, hint, opts))
end

--

function OwlHints.ClearCustom()
	table.clear(_custom)
end

return OwlHints