# CLAUDE.md

Roblox game (Luau, Rojo). Files on disk are the source of truth; Rojo syncs into Studio.
Thronefall-style day/night tower defense + hero combat + troop commands + gacha. Solo and co-op (1–4).
**Read docs/PLAN.md for the current milestone and its acceptance criteria.**

## Structure
- `src/server/` → ServerScriptService.Server
  - `init.server.luau` bootstrap: requires `Services/*`, calls `Init(registry)` then `Start()`.
  - `Services/` one ModuleScript per service (Match, Wave, Build, Combat, Hero, Troop, Economy, Gacha, Inventory, Data, Monetization).
  - `Effects/` reusable ability effects, each `{ apply(ctx, params) }`.
  - `Passives.luau` passive-id registry (hooks: OnHit, EveryNthHit, OnKill, OnNight, OnDawn, OnDamaged).
  - `Vendor/ProfileStore.luau` third-party, do not edit or lint.
- `src/shared/` → ReplicatedStorage.Shared
  - `Net.luau` remote registry (server creates, both sides `Net.get(name)`).
  - `Config/` content tables: Hero, Rarities, Abilities, Weapons, Equipment, Towers, Troops, Enemies, Waves, Levels, Scaling, Banners, Products.
- `src/client/` → StarterPlayerScripts.Client; `Controllers/` mirror the service pattern.

## Conventions
- `--!strict` on every file. Luau type annotations for public functions.
- Server-authoritative: damage, currency, rolls, cooldowns, build validation all on server. Clients send intents only; validate type, range, phase, cooldown, rate limit on every remote.
- All damage goes through CombatService. All profile writes go through DataService.
- Content is data: add items/enemies/waves by editing `Config/*`. Abilities = `{ Effect, Params }`; add an Effects module only for a genuinely new mechanic.
- Cross-service access via the registry passed to `Init`, never `require` a sibling service at top level.
- Names: PascalCase modules/services/config keys, camelCase locals/functions on plain modules, `_private` methods.
- Studio-authored map data uses CollectionService tags + Attributes (`BuildSpot`/`SpotId`, `Lane_*`, `Keep`).
- Format with StyLua, lint with Selene before committing.
- Gacha compliance: odds visible before rolling; PolicyService `ArePaidRandomItemsRestricted` blocks paid Crystals.

## Token budget rules (follow strictly)
- Be concise. No recaps beyond 2–3 lines.
- Targeted edits; never rewrite or re-print whole files unless creating them.
- Don't explore the repo broadly. Read only files relevant to the task; ask if unsure where something lives.
- Don't run the Studio MCP unless asked or a bug can't be diagnosed from code.
  Exception: run `python3 tools/playtest/smoke.py` once per gameplay PR (`--ref <branch>` tests another branch; add a
  scenario name to run just that one). It prints failures only; extend `SmokeProbe.luau` when a PR adds a mechanic.
- Prefer data-driven configs (ModuleScript tables) over new code for content.
- User is a CS senior focused on game design: skip beginner explanations.
