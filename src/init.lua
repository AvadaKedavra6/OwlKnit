--!strict
--[[
				OwlKnit - Package entrypoint
				Made with <3 by Dev_Abrahel
--]]

local Owl = require(script.Owl)

-- > // Re-exported types \\ < --


export type MiddlewareFn = Owl.MiddlewareFn
export type Middleware = Owl.Middleware
export type GlobalMiddleware = Owl.GlobalMiddleware
export type DataConfig = Owl.DataConfig
export type StartConfig = Owl.StartConfig
export type LoadOptions = Owl.LoadOptions
export type Dependency = Owl.Dependency
export type ServiceConfig = Owl.ServiceConfig
export type ControllerConfig = Owl.ControllerConfig
export type RegisteredService = Owl.RegisteredService
export type RegisteredController = Owl.RegisteredController
export type ServiceProxy = Owl.ServiceProxy
export type FrameworkState = Owl.FrameworkState
export type ItemState = Owl.ItemState
export type ItemMetrics = Owl.ItemMetrics
export type SessionInfo = Owl.SessionInfo
export type ServiceInfo = Owl.ServiceInfo
export type ControllerInfo = Owl.ControllerInfo
export type MetricsSummary = Owl.MetricsSummary
export type ServiceMetrics = Owl.ServiceMetrics
export type ControllerMetrics = Owl.ControllerMetrics
export type RemoteOptions = Owl.RemoteOptions
export type SignalOptions = Owl.SignalOptions
export type RateLimitOption = Owl.RateLimitOption
export type ClientError = Owl.ClientError
export type HintContext = Owl.HintContext
export type Profile = Owl.Profile
export type ServiceBase = Owl.ServiceBase
export type ControllerBase = Owl.ControllerBase
export type ServerSignal = Owl.ServerSignal
export type ServerProperty<T> = Owl.ServerProperty<T>
export type ClientSignal = Owl.ClientSignal
export type ClientProperty<T> = Owl.ClientProperty<T>
export type TestConfig = Owl.TestConfig

return Owl