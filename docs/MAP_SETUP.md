# Level map setup (Studio)

Set `workspace` attribute `LevelId` (string, key of `Config/Levels`; defaults to `Meadow`).

| Tag | On | Attributes |
|---|---|---|
| `Keep` | one BasePart or Model (with PrimaryPart) | `MaxHealth` number (default 500) |
| `BuildSpot` | anchored BasePart (or Model w/ PrimaryPart); structure is placed on its top face | `SpotId` string, unique · `Categories` string, comma list of `Tower`, `Barracks`, `Wall`, `Economy` |
| `Lane_<Name>` | small anchored parts (CanCollide off, Transparency 1) resting on the ground; one tag per lane | `Order` number (1 = spawn point, ascending toward Keep) |

`<Name>` must match `Lane` in `Config/Waves` (Meadow: `North`, `East`). The Keep is appended as each lane's final point.
Walls only block enemies that come within 4 studs, so place `Wall` spots across lane paths.
