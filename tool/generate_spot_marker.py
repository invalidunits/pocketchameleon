"""Writes assets/models/spot_marker.glb: the ring that shows where your guy
will hide until you lock in.

The ring lies in the model's YZ plane (its normal is +X), centred on the
origin, the same way guy.glb faces +X. Run from the project root:

    python3 tool/generate_spot_marker.py
"""
import json
import math
import struct
from pathlib import Path

OUTER = 0.26  # metres; guy.glb is 0.43 m tall, so this rings his outline
INNER = 0.22
SEGMENTS = 64
COLOUR = [1.0, 0.85, 0.1]  # bright yellow


def main() -> None:
    positions, normals, indices = [], [], []
    for i in range(SEGMENTS):
        a = 2 * math.pi * i / SEGMENTS
        y, z = math.cos(a), math.sin(a)
        positions += [(0.0, INNER * y, INNER * z), (0.0, OUTER * y, OUTER * z)]
        normals += [(1.0, 0.0, 0.0)] * 2
        j = 2 * i
        k = 2 * ((i + 1) % SEGMENTS)
        indices += [j, j + 1, k + 1, j, k + 1, k]

    pos_bytes = b"".join(struct.pack("<3f", *p) for p in positions)
    nrm_bytes = b"".join(struct.pack("<3f", *n) for n in normals)
    idx_bytes = b"".join(struct.pack("<H", i) for i in indices)
    while len(idx_bytes) % 4:
        idx_bytes += b"\0"
    binary = pos_bytes + nrm_bytes + idx_bytes

    xs = [p[k] for p in positions for k in range(3)]
    gltf = {
        "asset": {"version": "2.0", "generator": "generate_spot_marker.py"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"mesh": 0, "name": "spot_marker"}],
        "meshes": [{"primitives": [{
            "attributes": {"POSITION": 0, "NORMAL": 1},
            "indices": 2,
            "material": 0,
        }]}],
        "materials": [{
            "name": "Marker",
            "doubleSided": True,
            "pbrMetallicRoughness": {
                "baseColorFactor": COLOUR + [1.0],
                "metallicFactor": 0.0,
                "roughnessFactor": 1.0,
            },
            "emissiveFactor": COLOUR,
        }],
        "buffers": [{"byteLength": len(binary)}],
        "bufferViews": [
            {"buffer": 0, "byteOffset": 0, "byteLength": len(pos_bytes), "target": 34962},
            {"buffer": 0, "byteOffset": len(pos_bytes), "byteLength": len(nrm_bytes), "target": 34962},
            {"buffer": 0, "byteOffset": len(pos_bytes) + len(nrm_bytes),
             "byteLength": len(indices) * 2, "target": 34963},
        ],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": len(positions), "type": "VEC3",
             "min": [min(xs[0::3]), min(xs[1::3]), min(xs[2::3])],
             "max": [max(xs[0::3]), max(xs[1::3]), max(xs[2::3])]},
            {"bufferView": 1, "componentType": 5126, "count": len(normals), "type": "VEC3"},
            {"bufferView": 2, "componentType": 5123, "count": len(indices), "type": "SCALAR"},
        ],
    }

    json_bytes = json.dumps(gltf, separators=(",", ":")).encode()
    while len(json_bytes) % 4:
        json_bytes += b" "
    total = 12 + 8 + len(json_bytes) + 8 + len(binary)
    out = Path(__file__).resolve().parent.parent / "assets" / "models" / "spot_marker.glb"
    out.write_bytes(
        struct.pack("<4sII", b"glTF", 2, total)
        + struct.pack("<I4s", len(json_bytes), b"JSON") + json_bytes
        + struct.pack("<I4s", len(binary), b"BIN\0") + binary
    )
    print(f"wrote {out} ({total} bytes)")


if __name__ == "__main__":
    main()
