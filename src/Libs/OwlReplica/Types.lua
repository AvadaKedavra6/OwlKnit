--!strict
--[[
				OwlReplica - Types
				Made with <3 by Dev_Abrahel
--]]

-- > // Paths \\ < --

export type PathArray = {string | number}
export type Path = PathArray | string

-- > // Listeners \\ < --

export type SetListener<V> = (new_value: V, old_value: V?, changed_path: PathArray) -> ()
export type ArrayInsertListener<V> = (new_index: number, new_value: V) -> ()
export type ArraySetListener<V> = (index: number, new_value: V) -> ()
export type ArrayRemoveListener<V> = (old_index: number, old_value: V) -> ()
export type WriteListener = (...any) -> ()
export type DestroyListener = () -> ()

--

export type ChangeRecord = {
	Path: PathArray,
	OldValue: any,
	NewValue: any,
}

export type FullChangeListener<T> = (data: T, changes: {ChangeRecord}) -> ()
export type ValueComparator = (old_value: any, new_value: any) -> boolean

-- > // Replicas \\ < --

export type ReplicationScope = "None" | "Everyone" | "Selective"
export type ActionsImplTable = {[string]: (replica: any, ...any) -> ()}

--

export type OwlReplicaParams<T, A = {}, TagT = {[string]: any}> = {
	Token: string,
	Data: T,
	Tags: TagT?,
	Parent: OwlReplica<any, any, any>?,
	Actions: ActionsImplTable?,
}

--

export type OwlReplica<T, A = {}, TagT = {[string]: any}> = {
	Id: number,
	Token: string,
	Tags: TagT,
	Data: T,
	Parent: OwlReplica<any, any, any>?,
	Children: {OwlReplica<any, any, any>},
	Actions: A,

	-- > // Server only
	SetValue: (self: any, path: Path, value: any) -> (),
	SetValues: (self: any, path: Path, values: {[string]: any}) -> (),
	ArrayInsert: (self: any, path: Path, value: any, index: number?) -> number,
	ArraySet: (self: any, path: Path, index: number, value: any) -> (),
	ArrayRemove: (self: any, path: Path, index: number) -> any,
	Write: (self: any, action_name: string, ...any) -> (),
	Replicate: (self: any) -> (),
	ReplicateFor: (self: any, player: Player) -> (),
	ReplicateForList: (self: any, players: {Player}) -> (),
	DestroyFor: (self: any, player: Player) -> (),
	IsReplicatedFor: (self: any, player: Player) -> boolean,
	Destroy: (self: any) -> (),

	-- > // Both sides
	GetData: (self: any, path: Path?) -> any,
	IsDestroyed: (self: any) -> boolean,
	ListenToChange: (self: any, path: Path, listener: SetListener<any>) -> () -> (),
	ListenToFullChange: (self: any, listener: FullChangeListener<T>, comparator: ValueComparator?) -> () -> (),
	ListenToArrayInsert: (self: any, path: Path, listener: ArrayInsertListener<any>) -> () -> (),
	ListenToArraySet: (self: any, path: Path, listener: ArraySetListener<any>) -> () -> (),
	ListenToArrayRemove: (self: any, path: Path, listener: ArrayRemoveListener<any>) -> () -> (),
	ListenToWrite: (self: any, action_name: string, listener: WriteListener) -> () -> (),
	OnDestroy: (self: any, listener: DestroyListener) -> () -> (),
	AddCleanupTask: (self: any, task: (() -> ()) | {Destroy: (any) -> ()}) -> (),
}

-- > // Network \\ < --

export type MutationKind = "Set" | "SetValues" | "ArrayInsert" | "ArraySet" | "ArrayRemove"

export type MutationEntry = {
	Kind: MutationKind,
	Path: PathArray,
	Value: any?,
	Index: number?,
}

--

export type CreationPayload = {
	Id: number,
	Token: string,
	Tags: {[string]: any},
	Data: any,
	ParentId: number?,
}

--

export type Message = {[string]: any}
return nil