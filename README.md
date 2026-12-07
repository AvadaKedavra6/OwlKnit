<div align="center">

# 🦉 OwlKnit

**The modern framework for your Roblox games.**

A fork of Knit, rebuilt for clean Server/Client boundaries, built-in security
and a Component system that doesn't get in your way.

[![Version](https://img.shields.io/badge/version-1.2.0-8b5cf6?style=for-the-badge)](../../releases/latest)
[![Wally](https://img.shields.io/badge/wally-avadakedavra6%2Fowlknit-blue?style=for-the-badge)](https://wally.run/package/avadakedavra6/owlknit)
[![Docs](https://img.shields.io/badge/docs-owlknit--docs.vercel.app-black?style=for-the-badge&logo=vercel)](https://owlknit-docs.vercel.app/)
[![License](https://img.shields.io/badge/license-MIT-green?style=for-the-badge)](LICENSE)

### [📖 Documentation](https://owlknit-docs.vercel.app/docs/introduction) · [🧩 API](https://owlknit-docs.vercel.app/api) · [💡 Examples](https://owlknit-docs.vercel.app/examples) · [📝 Changelog](https://owlknit-docs.vercel.app/changelog)

</div>

---

## (NEW) VSCode Extension

For install it, you can go [there](https://github.com/AvadaKedavra6/owlknit-snippets)

---

## Why OwlKnit?

Without a framework, a Roblox game ends up as dozens of scripts, `RemoteEvent` instances created by hand and `WaitForChild` everywhere. OwlKnit gives your code a clear shape:

| Kind | Runs on | Job |
|:---|:---:|:---|
| **Service** | Server | The truth of your game: currency, inventories, combat rules, data |
| **Controller** | Client | The experience: UI, input, camera, sounds, effects |

Services expose only what clients may use through a `Client` table. Every call that comes in is checked before it reaches your code, and every module starts in a known order. No more "why is this nil ?".

## A quick taste

```lua
-- > // ServerScriptService/Services/CoinService.lua
local Owl = require(game:GetService("ReplicatedStorage").OwlKnit)

local CoinService = Owl.CreateService({
    Name = "CoinService",
    Client = {
        Coins = Owl.CreateProperty(0),   -- > // replicated state
        CoinsEarned = Owl.CreateSignal(), -- > // one-off event

        -- > // A validated, rate limited client function
        GetCoins = Owl.Remote(function(self, plr: Player): number
            return self.Client.Coins:GetFor(plr)
        end, { Args = {}, RateLimit = 5 }),
    },
})

function CoinService:OwlOnPlayerReady(plr: Player)
    self.Client.Coins:SetFor(plr, 100)
    self.Client.CoinsEarned:Fire(plr, 100)
end

return CoinService
```

```lua
-- > // StarterPlayerScripts/Controllers/CoinController.lua
local Owl = require(game:GetService("ReplicatedStorage").OwlKnit)

local CoinController = Owl.CreateController({ Name = "CoinController" })

function CoinController:OwlStart()
    local CoinService = Owl.GetService("CoinService")

    CoinService.Coins:Observe(function(total: number)
        print("Coins:", total)
    end)

    CoinService:GetCoins():andThen(print):catch(warn)
end

return CoinController
```

No `RemoteEvent` to create, no `PlayerAdded` to connect, no `WaitForChild`.

## Features

| | |
|:---|:---|
| **Predictable lifecycle** | `OwlInit` in dependency order, `OwlStart` in its own thread, then hooks and Components. Nothing runs too early |
| **Player readiness** | `OwlOnPlayerReady` fires once the client listens and the player's data is loaded |
| **Safe remotes by default** | NaN and oversized payloads refused everywhere. `Args`, `Returns` and `RateLimit` declared right on the remote |
| **Typed client errors** | `Owl.ClientError("NotEnoughCoins", ...)` reaches the client as a real error with a code |
| **Components** | Logic attached to tagged instances. One broken instance never takes the others down |
| **OwlData** | ProfileStore or DataStore2, session locks, atomic migrations and replication to the owner |
| **OwlReplica** | Server tables replicated to clients on one ordered channel |
| **OwlAction** | Input maps on top of ContextActionService with gamepad and touch support |
| **OwlScheduler** | Frame-budgeted jobs, intervals and deferred work |
| **OwlFlag** | Feature flags with rollouts synced across every server |
| **Custom hooks** | Define your own `OwlOnSomething` hooks and fire them everywhere |
| **Owl.Test** | A test runner built in, right inside Studio |
| **Profiler** | Network traffic per remote and per player, printed as clean tables |
| **Error hints** | Python-like `hint:` lines under errors and Studio dev warnings |

## Installation

### Wally (recommended)

```toml
[dependencies]
owlknit = "avadakedavra6/owlknit@1.2.0"
```

```bash
wally install
```

### Rojo

```bash
git clone https://github.com/AvadaKedavra6/OwlKnit.git
```

Sync the folder into `ReplicatedStorage.OwlKnit` with Rojo.

### `.rbxm` file

Download `OwlKnit.rbxm` from the **[latest release](../../releases/latest)** and drop it into `ReplicatedStorage`.

## Getting started

One Script on the server and one LocalScript on the client:

```lua
-- > // ServerScriptService/Main.server.lua
local Owl = require(game:GetService("ReplicatedStorage").OwlKnit)

Owl.AddServices(script.Parent.Services)
Owl.Start():catch(warn)
```

```lua
-- > // StarterPlayerScripts/Main.client.lua
local Owl = require(game:GetService("ReplicatedStorage").OwlKnit)

Owl.AddControllers(script.Parent.Controllers)
Owl.Start():catch(warn)
```

Then follow the **[First Project](https://owlknit-docs.vercel.app/docs/first-project)** guide. Upgrading from 1.1.x ? Read **[Migrating to 1.2](https://owlknit-docs.vercel.app/docs/migrating)**.

## Links

| | |
|:---|:---|
| 📖 Documentation | [owlknit-docs.vercel.app](https://owlknit-docs.vercel.app/docs/introduction) |
| 🧩 API reference | [owlknit-docs.vercel.app/api](https://owlknit-docs.vercel.app/api) |
| 💡 Examples | [owlknit-docs.vercel.app/examples](https://owlknit-docs.vercel.app/examples) |
| 📝 Changelog | [owlknit-docs.vercel.app/changelog](https://owlknit-docs.vercel.app/changelog) |
| 📦 Wally package | [wally.run/package/avadakedavra6/owlknit](https://wally.run/package/avadakedavra6/owlknit) |
| Releases (.rbxm) | [Releases](../../releases) |

## Contributing

Bug reports and ideas are welcome in the **[Issues](../../issues)**. Read [Contributing.md](Contributing.md) before opening a pull request.

## Credits

OwlKnit stands on the shoulders of [Knit](https://github.com/Sleitnick/Knit) and [RbxUtil](https://github.com/Sleitnick/RbxUtil) by Sleitnick, [Promise](https://github.com/evaera/roblox-lua-promise) by evaera, [ProfileStore](https://github.com/MadStudioRoblox/ProfileStore) by loleris and [DataStore2](https://github.com/Kampfkarren/Roblox) by Kampfkarren. The full list is on the [credits page](https://owlknit-docs.vercel.app/credits).

---

<div align="center">

*Thanks for using OwlKnit, I put a lot of work into it.*
*And thanks to Sleitnick for the big inspiration.*

Made with ❤️ by **Dev_Abrahel** / **Morax**

</div>
