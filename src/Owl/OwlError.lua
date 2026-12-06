--!strict
--[[
				Owl - Error
				Made with <3 by Dev_Abrahel
--]]

-- > // Variables \\ < --

local OwlError = {}
OwlError.__index = OwlError

-- > // Types \\ < --

export type OwlError = {
	Code: string,
	Message: string?,
	Data: any?,
	Remote: string?,
}

-- > // Built-in codes \\ < --

OwlError.Codes = table.freeze({
	Internal = "Internal",
	Rejected = "Rejected",
})

-- > // Func : New \\ < --

function OwlError.new(code: string, message: string?, data: any?): OwlError
	assert(type(code) == "string" and #code > 0, "[Owl] ClientError needs a non empty code.")
	assert(message == nil or type(message) == "string", "[Owl] ClientError message must be a string.")

	return setmetatable({
		Code = code,
		Message = message,
		Data = data,
		Remote = nil,
	}, OwlError) :: any
end

-- > // Func : Is \\ < --

function OwlError.Is(value: any): boolean
	return type(value) == "table" and getmetatable(value) == OwlError
end

-- > // Func : Serialize \\ < --

function OwlError.Serialize(err: OwlError): {[string]: any}
	return {
		__owlError = true,
		Code = err.Code,
		Message = err.Message,
		Data = err.Data,
	}
end

-- > // Func : From Payload \\ < --

function OwlError.FromPayload(payload: any, remote: string?): OwlError
	local err: any

	if type(payload) == "table" and payload.__owlError == true and type(payload.Code) == "string" then
		err = OwlError.new(payload.Code, if type(payload.Message) == "string" then payload.Message else nil, payload.Data)
	else
		err = OwlError.new(OwlError.Codes.Rejected, "The server refused the call.")
	end

	err.Remote = remote
	return err
end

-- > // Func : To String \\ < --

function OwlError.__tostring(self: OwlError): string
	local where = if self.Remote then (" (%s)"):format(self.Remote) else ""
	local message = if self.Message then (": %s"):format(self.Message) else ""
	return ("[Owl] %s%s%s"):format(self.Code, where, message)
end

return OwlError