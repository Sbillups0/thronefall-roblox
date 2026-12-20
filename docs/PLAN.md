# PLAN

Thronefall-inspired tower defense + hero action + gacha. Solo and co-op (1–4 players, scaled via `Config/Scaling`).
Server-authoritative everywhere. Content = config tables; abilities = `Effects/*` + params.

**Current milestone: M1** (update this line when a milestone's criteria all pass)

## Decisions
- Persistence: ProfileStore (vendored, `src/server/Vendor`). Session lock, auto-save, `Reconcile()` on load.
- Currencies: `Gold` (meta, earned), `Crystals` (gacha). Crystals tracked as `CrystalsPaid` (Robux) and `CrystalsFree` (earned in small amounts). Spend free first.
- Paid random items: odds shown before every roll; if `PolicyService:GetPolicyInfoForPlayerAsync().ArePaidRandomItemsRestricted`, that player cannot buy Crystals and can roll only with `CrystalsFree`.
- Co-op: one match per server, shared gold pool, per-player meta rewards (no co-op penalty).

## M1 – Core loop (day/night, build, waves)
Scope: MatchService, BuildService, WaveService, EconomyService (in-match gold), a greybox level, placeholder hero (default Roblox character), HUD basics.
- [ ] Level greybox `Meadow` in Studio with tagged `BuildSpot` parts (Attribute `SpotId`, allowed categories), `Lane_*` paths, and a `Keep` (lose if destroyed).
- [ ] MatchService runs Day → Night → Day…; day ends when any player sends `ReadyForNight` (co-op: all ready or 60s timer).
- [ ] BuildService: `RequestBuild/RequestUpgrade` validated (spot exists, category allowed, level cap, gold, proximity ≤ 15 studs, day phase only). Costs from `Config/Towers`.
- [ ] Archer tower auto-targets nearest enemy in range and deals damage via CombatService (only damage path).
- [ ] Walls block/absorb; Farm pays `GoldPerDay` at dawn.
- [ ] WaveService spawns `Config/Waves` groups along lanes, applies `Scaling` by player count; night ends when all enemies dead.
- [ ] Enemies pathfind/follow lane to Keep, attack structures per `Targets`; bounties add gold.
- [ ] Win after `Levels[id].Nights`; lose if Keep dies. Result shown on HUD.
- [ ] Remote rate limiting + type checks on every intent (shared helper).
- **Accept:** solo and 2-player test in Studio both complete Meadow (3 nights) with no server errors; spoofed remote args are rejected and logged.

## M2 – Hero combat
Scope: HeroService, CombatService expansion, Effects implemented, InputController.
- [ ] Hero stats from equipped weapon + equipment (defaults: IronSword, LeatherVest) × rarity StatMult.
- [ ] Melee: server hit validation (range, arc, cooldown from AttackRate). Ranged: server-side raycast/projectile from validated aim.
- [ ] Abilities from `Config/Abilities`, cooldowns enforced on server; `AoEDamage`, `Slow`, `Chain`, `Summon`, `DamageOverTime` implemented.
- [ ] Passive hook system (`OnHit`, `OnKill`, `OnNight`, `EveryNthHit`) with passive ids resolved from a registry.
- [ ] Hero death → respawn at Keep after timer during night.
- [ ] Damage numbers + hit VFX hooks client-side, driven by server events.
- **Accept:** Frostbow and Stormcaller playable via a debug equip command; their abilities/passives behave as configured; no client-side damage.

## M3 – Troops & commands
Scope: TroopService, Barracks integration, command UI.
- [ ] Barracks spawn squads per level (`SquadSize`, `RespawnTime`).
- [ ] Commands: Rally (point), Follow (owner hero), Hold (current position); per-player squad ownership in co-op.
- [ ] Troop AI: acquire nearest enemy within leash radius, return to command anchor.
- [ ] `Summon` effect reuses troop units with lifetime.
- [ ] Performance: 4 players × 3 barracks × 5 troops + 60 enemies at ≥ 55 server FPS (simple state machine, batched updates, no per-unit Heartbeat connections).
- **Accept:** each command visibly works; perf target met in a stress test place.
- Implemented (PR M3, untested in Studio): Barracks builder owns its squad; keys R rally (cursor) / F follow / G hold / T cycle squad; DPad on gamepad; panel bottom-left. Stress test: `/troopstress` in Studio chat logs server FPS.

## M4 – Gacha + inventory
Scope: GachaService, InventoryService, GachaController, MonetizationService (products in test mode).
- [ ] Rolls on server only: rarity by weights (banner override) + pity (`Rarities.Pity`), then item from pool; featured 50/50 with guarantee.
- [ ] Pity counters per `PityGroup`, persisted; 10-pull grants ≥ Epic guarantee.
- [ ] Duplicates → shards (`DupeShards`) → ascension stars; stars 1/3/5 upgrade passives.
- [ ] `GetBannerOdds` returns per-rarity and per-item %; odds UI visible on banner screen before roll button.
- [ ] PolicyService gating as in Decisions; Crystals purchase via `ProcessReceipt`, idempotent on receipt id.
- [ ] Inventory UI: filter by type/rarity, equip, ascend. Tower/troop variants selectable at build time.
- [ ] Pull animation: rarity color + VFX hook per tier, highest rarity revealed last in 10-pulls.
- **Accept:** 100k simulated rolls match displayed rates ±0.2pp; pity triggers at configured counts; restricted-policy test account cannot spend paid Crystals.
- Implemented (PR M4, untested in Studio): Armory window B, Inventory window I. Roll math is pure (`src/server/Util/GachaMath.luau`); `lune run tests/gacha_sim.luau` checks rates (1M rolls), pity counts, 10-pull guarantee, featured 50/50. Studio chat: `/crystals n`, `/paid n`, `/policy restricted|open`. Products with `ProductId = 0` are mock-granted in Studio. Save-confirmed receipts are M5.

## M5 – Persistence hardening
- [ ] All profile mutations through DataService API (no direct `Data` writes elsewhere).
- [ ] Data versioning + migration function per `Version`.
- [ ] Rewards granted atomically on level win; receipt processing only returns `PurchaseGranted` after profile is updated.
- [ ] Studio test with API access: rejoin/server-hop keeps data; second-server load waits for session release.
- [ ] Mock store mode when `game.PlaceId == 0` / no API access.
- **Accept:** kill-server test loses ≤ one auto-save interval of progress, never currency from purchases.

## M6 – Content & polish
- [ ] 3+ levels, 10+ enemy types (flying, ranged, boss), 6+ towers with 1–2 variants each.
- [ ] 20+ weapons/equipment across all rarities; every Rare+ has a unique ability or passive.
- [ ] 2 banners (standard + rotating rate-up) with `EndsAt`.
- [ ] Level select + lobby with party/matchmaking (TeleportService reserved servers).
- [ ] Juice: build animations, dawn/dusk lighting transitions, music by phase, rarity sounds.
- [ ] Onboarding: first level teaches build → defend → command → first free pull.
- [ ] Analytics events (level fail night, pulls, purchases).
- **Accept:** new player reaches first pull in < 10 minutes; all content loads from config without code changes.
