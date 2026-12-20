"""Generates src/maps/Meadow.model.json (Rojo model) for the Meadow greybox.
Edit the layout tables below and run: python3 tools/maps/meadow.py
Ground top is at Y=0.1 (sits just above the default Baseplate)."""
import json, math, os, re

GROUND = 0.1
KEEP = {"pos": (0, 0), "size": (14, 16, 14), "maxHealth": 500}
SPAWN = (0, 35)
# Lane waypoints (x, z) in order from spawn toward the Keep; the Keep is appended at runtime.
LANES = {
    "North": [(-20, -140), (-20, -90), (10, -60), (0, -30)],
    "East": [(140, 15), (90, 15), (60, -10), (30, 0)],
}
# (SpotId, x, z, Categories, rotated 90deg)
SPOTS = [
    ("N_Wall", 3, -38, "Wall", False),
    ("E_Wall", 40, -3, "Wall", True),
    ("N_Tower1", -35, -75, "Tower", False),
    ("N_Tower2", 25, -45, "Tower", False),
    ("E_Tower1", 75, 20, "Tower", False),
    ("E_Tower2", 50, 15, "Tower", False),
    ("K_West", -18, -15, "Tower,Barracks", False),
    ("K_East", 18, 18, "Tower,Barracks", False),
    ("Farm1", -30, 20, "Economy", False),
    ("Farm2", -45, 0, "Economy", False),
    ("Farm3", 30, 38, "Economy", False),
]
SPOT_COLORS = {"Wall": [0.55, 0.55, 0.55], "Tower": [0.75, 0.6, 0.4], "Economy": [0.55, 0.75, 0.35]}

IDENT = [1, 0, 0, 0, 1, 0, 0, 0, 1]
ROT_Y90 = [0, 0, 1, 0, 1, 0, -1, 0, 0]


def cf(x, y, z, rot=IDENT):
    return [x, y, z, *rot]


def look_rot(dx, dz):
    # rotation whose -Z (LookVector) points along (dx, 0, dz)
    l = math.hypot(dx, dz)
    fx, fz = dx / l, dz / l
    # columns: right = (-fz,0,fx), up=(0,1,0), back=(-fx,0,-fz); row-major
    return [-fz, 0, -fx, 0, 1, 0, fx, 0, -fz]


def part(name, size, cframe, color, *, collide=True, transparency=0.0, tags=None, attrs=None, cls="Part", material=None):
    props = {
        "Anchored": True,
        "Size": list(size),
        "CFrame": cframe,
        "Color": color,
        "CanCollide": collide,
        "Transparency": transparency,
        "TopSurface": {"Enum": 0},
        "BottomSurface": {"Enum": 0},
    }
    if material:
        props["Material"] = {"Enum": material}
    if tags:
        props["Tags"] = tags
    if attrs:
        props["Attributes"] = attrs
    return {"Name": name, "ClassName": cls, "Properties": props}


children = [
    part("Ground", (320, 1, 320), cf(0, GROUND - 0.5, 0), [0.35, 0.55, 0.3], material=1280),  # Grass
    part(
        "Keep",
        KEEP["size"],
        cf(KEEP["pos"][0], GROUND + KEEP["size"][1] / 2, KEEP["pos"][1]),
        [0.6, 0.6, 0.65],
        tags=["Keep"],
        attrs={"MaxHealth": {"Float64": KEEP["maxHealth"]}},
    ),
    part("Spawn", (6, 1, 6), cf(SPAWN[0], GROUND + 0.5, SPAWN[1]), [0.3, 0.3, 0.8], cls="SpawnLocation"),
]

lanes = []
for lane, pts in LANES.items():
    full = pts + [KEEP["pos"]]
    for i, (x, z) in enumerate(pts, start=1):
        lanes.append(part(f"{lane}_{i}", (1, 1, 1), cf(x, GROUND + 0.5, z), [1, 0, 0],
                          collide=False, transparency=1, tags=[f"Lane_{lane}"], attrs={"Order": {"Float64": i}}))
    for i in range(len(full) - 1):
        (x1, z1), (x2, z2) = full[i], full[i + 1]
        length = math.hypot(x2 - x1, z2 - z1) + 6
        lanes.append(part(f"{lane}_Path{i + 1}", (6, 0.05, length),
                          cf((x1 + x2) / 2, GROUND + 0.03, (z1 + z2) / 2, look_rot(x2 - x1, z2 - z1)),
                          [0.55, 0.42, 0.28], collide=False, material=1376))  # Ground

spots = []
for sid, x, z, cats, rotated in SPOTS:
    color = SPOT_COLORS.get(cats.split(",")[0], [0.7, 0.7, 0.7])
    spots.append(part(sid, (10, 1, 10), cf(x, GROUND + 0.5, z, ROT_Y90 if rotated else IDENT), color,
                      transparency=0.3, tags=["BuildSpot"],
                      attrs={"SpotId": {"String": sid}, "Categories": {"String": cats}}))

model = {
    "ClassName": "Model",
    "Children": children
    + [{"Name": "Lanes", "ClassName": "Folder", "Children": lanes},
       {"Name": "BuildSpots", "ClassName": "Folder", "Children": spots}],
}

out = os.path.join(os.path.dirname(__file__), "..", "..", "src", "maps", "Meadow.model.json")
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "w") as f:
    text = json.dumps(model, indent="\t")
    # collapse numeric arrays onto one line
    text = re.sub(r"\[\s*([-0-9.,\s]+?)\s*\]", lambda m: "[" + ", ".join(m.group(1).split()).replace(",,", ",") + "]", text)
    f.write(text + "\n")
print("wrote", os.path.normpath(out))
