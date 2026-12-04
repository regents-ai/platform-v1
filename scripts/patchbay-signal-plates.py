# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["mitsuba==3.9.1", "numpy>=2.0", "pillow>=11"]
# ///
"""Render the Patchbay optical assembly. Run with uv run scripts/patchbay-signal-plates.py."""

import argparse
import math
import tempfile
from collections import defaultdict
from itertools import pairwise
from pathlib import Path

import mitsuba as mi
import numpy as np
from PIL import Image, ImageFilter

mi.set_variant("scalar_rgb")
TAU = math.tau
OUTPUT = (
    Path(__file__).resolve().parents[1]
    / "platform/priv/static/images/marketing/patchbay"
)
MODES = ("hero", "x402", "cves", "webmcp")

# Linear reflectance, metalness and roughness of each optical or machined finish.
FINISH = {
    "titanium": ((0.56, 0.64, 0.72), 0.88, 0.23),
    "steel": ((0.25, 0.32, 0.37), 0.90, 0.25),
    "graphite": ((0.043, 0.067, 0.077), 0.74, 0.30),
    "rubber": ((0.013, 0.020, 0.024), 0.05, 0.49),
    "porcelain": ((0.70, 0.74, 0.71), 0.12, 0.28),
    "bronze": ((0.65, 0.33, 0.12), 0.84, 0.24),
    "copper": ((0.80, 0.24, 0.067), 0.76, 0.22),
    "amber": ((0.95, 0.30, 0.009), 0.34, 0.27),
    "signal": ((0.92, 0.38, 0.025), 0.5, 0.21),
    "gold": ((0.98, 0.70, 0.26), 0.48, 0.2),
    "red": ((0.86, 0.038, 0.009), 0.45, 0.27),
    "flare": ((0.91, 0.032, 0.003), 0.3, 0.23),
    "deepblue": ((0.018, 0.093, 0.35), 0.65, 0.23),
    "cyan": ((0.012, 0.45, 0.53), 0.50, 0.23),
    "ice": ((0.12, 0.78, 0.82), 0.45, 0.19),
}


class Geometry:
    """Swept profiles for machined parts and round tubes for the fibre paths."""

    def __init__(self):
        self.groups = defaultdict(list)

    def strip(self, finish, vertices, normals):
        rows, columns = vertices.shape[:2]
        ids = np.arange(rows * columns).reshape(rows, columns)
        a, b, c, d = ids[:-1, :-1], ids[:-1, 1:], ids[1:, 1:], ids[1:, :-1]
        faces = np.concatenate(
            (np.stack((a, b, c), -1), np.stack((a, c, d), -1))
        ).reshape(-1, 3)
        self.groups[finish].append(
            (vertices.reshape(-1, 3), normals.reshape(-1, 3), faces)
        )

    def lathe(self, finish, profile, *, center=(0, 0), arc=(0, TAU), sides=96):
        angles = np.linspace(*arc, sides + 1)
        sn, cs = np.sin(angles), np.cos(angles)
        for (x, r), (xx, rr) in pairwise(profile):
            length = math.hypot(xx - x, rr - r)
            if length < 1e-7:
                continue
            vertices = np.array(
                [
                    np.stack(
                        (
                            np.full_like(cs, pos),
                            center[0] + rad * cs,
                            center[1] + rad * sn,
                        ),
                        -1,
                    )
                    for pos, rad in ((x, r), (xx, rr))
                ]
            )
            normal = np.stack(
                (
                    np.full_like(cs, (r - rr) / length),
                    (xx - x) * cs / length,
                    (xx - x) * sn / length,
                ),
                -1,
            )
            self.strip(finish, vertices, np.stack((normal, normal)))

    def ring(
        self, finish, x, length, outer, inner, *, center=(0, 0), arc=(0, TAU), sides=96
    ):
        bevel = min(0.038, length * 0.22, (outer - inner) * 0.28)
        profile = [
            (x, inner + bevel),
            (x, outer - bevel),
            (x + bevel, outer),
            (x + length - bevel, outer),
            (x + length, outer - bevel),
            (x + length, inner + bevel),
            (x + length - bevel, inner),
            (x + bevel, inner),
            (x, inner + bevel),
        ]
        self.lathe(finish, profile, center=center, arc=arc, sides=sides)

    def tube(self, finish, points, radius, sides=8):
        points = np.array(points)
        tangent = np.gradient(points, axis=0)
        tangent /= np.linalg.norm(tangent, axis=1)[:, None]
        side = np.cross(tangent, [0, 1, 0])
        side /= np.linalg.norm(side, axis=1)[:, None]
        up = np.cross(side, tangent)
        angles = np.linspace(0, TAU, sides + 1)
        normals = (
            np.cos(angles)[None, :, None] * side[:, None, :]
            + np.sin(angles)[None, :, None] * up[:, None, :]
        )
        self.strip(finish, points[:, None, :] + radius * normals, normals)

    def export(self, directory):
        shapes = {}
        for name, pieces in self.groups.items():
            vertices, triangles, start = [], [], 0
            for points, normals, faces in pieces:
                vertices.append(np.column_stack((points, normals)))
                triangles.append(faces + start)
                start += len(points)
            vertex = np.concatenate(vertices).astype("<f4")
            tri = np.concatenate(triangles)
            face = np.empty(len(tri), dtype=[("size", "u1"), ("index", "<i4", (3,))])
            face["size"], face["index"] = 3, tri
            target = directory / (name + ".ply")
            with target.open("wb") as f:
                header = [
                    "ply",
                    "format binary_little_endian 1.0",
                    f"element vertex {len(vertex)}",
                ]
                header += [
                    "property float " + k for k in ("x", "y", "z", "nx", "ny", "nz")
                ]
                header += [
                    f"element face {len(face)}",
                    "property list uchar int vertex_indices",
                    "end_header",
                ]
                f.write(("\n".join(header) + "\n").encode())
                f.write(vertex.tobytes())
                f.write(face.tobytes())
            rgb, metal, rough = FINISH[name]
            shape = {
                "type": "ply",
                "filename": str(target),
                "bsdf": {
                    "type": "principled",
                    "base_color": {"type": "rgb", "value": rgb},
                    "metallic": metal,
                    "roughness": rough,
                },
            }
            shapes["part_" + name] = shape
        return shapes


def collar(g, x, radius, accent):
    """Knurled outer sleeve, indexing grooves, chamfered lips and insulated face."""
    g.ring("graphite", x, 1.03, radius, radius * 0.65)
    g.ring("titanium", x + 0.09, 0.14, radius * 1.02, radius * 0.68)
    g.ring(accent, x + 0.25, 0.51, radius * 1.015, radius * 0.80)
    for i in range(44):
        a = i * TAU / 44
        g.ring(
            "graphite",
            x + 0.275,
            0.46,
            radius * 1.035,
            radius * 0.99,
            arc=(a, a + TAU / 88),
            sides=3,
        )
    g.ring("steel", x + 0.78, 0.12, radius * 1.055, radius * 0.70)
    g.ring("titanium", x + 0.92, 0.13, radius * 1.02, radius * 0.785)
    g.ring("rubber", x + 0.96, 0.15, radius * 0.79, 0.03)
    g.ring("bronze", x + 1.045, 0.075, radius * 0.79, radius * 0.73)


def inlet(g, x, radius, accent):
    g.ring("rubber", -7.2, x + 7.28, radius * 0.66, 0.01)
    for start in range(16):
        phi = start * TAU / 16
        for direction in (-1, 1):
            xs = np.linspace(-7.2, x + 0.12, 90)
            a = phi + direction * (xs + 7.2) * 2.5
            rr = radius * 0.666 + 0.009 * np.cos(16 * a)
            g.tube(
                "steel" if start % 4 == 0 else "graphite",
                np.stack((xs, rr * np.cos(a), rr * np.sin(a)), axis=-1),
                0.016,
                5,
            )
    for i in range(6):
        g.ring(
            "graphite",
            x - 0.65 + i * 0.108,
            0.074,
            radius * (0.70 + i * 0.048),
            radius * 0.62,
        )
    collar(g, x, radius, accent)


def filaments(g, mode, left, right):
    # The same ferrule opens into loose lit channels, a resonator, or a counter-wound pair.
    for i in range(37):
        phi = i * 2.399963
        r = 0.57 * math.sqrt((i + 0.5) / 37)
        steps = np.linspace(0, 1, 115)
        x = left + (right - left) * steps
        if mode == "webmcp":
            branch = i % 3
            phase = branch * TAU / 3 + 8.1 * steps
            envelope = np.sin(np.pi * steps) ** 0.95
            y = r * np.cos(phi + steps * 2) * 0.48 + 1.18 * envelope * np.cos(phase)
            z = r * np.sin(phi + steps * 2) * 0.48 + 1.18 * envelope * np.sin(phase)
            finish = ("deepblue", "cyan", "ice", "deepblue", "cyan", "steel")[i % 6]
        elif mode == "cves":
            a = phi + steps * (4.0 + 1.8 * r)
            envelope = r * (0.77 + 0.52 * np.sin(np.pi * steps))
            y, z = envelope * np.cos(a), envelope * np.sin(a)
            finish = ("copper", "flare", "red", "titanium", "copper", "gold")[i % 6]
        else:
            # Rays remain bundled through the first collimator and spread into separate endpoints.
            taper = np.clip((steps - 0.30) / 0.70, 0, 1)
            rise = taper * taper * (3 - 2 * taper)
            spread = r * (0.84 + rise * (2.4 if mode == "hero" else 4.4))
            a = (
                phi
                + steps * (2.2 if mode == "hero" else 0.6)
                + 0.56 * np.sin(TAU * steps) * r
            )
            y = spread * np.cos(a) + 0.60 * rise * np.sin(5.5 * steps)
            z = spread * np.sin(a) + 0.83 * rise * np.sin(4.9 * steps)
            x = x - rise * (i % 7) * 0.11
            finish = (
                "copper",
                "signal",
                "bronze",
                "gold",
                "amber",
                "porcelain",
                "copper",
            )[i % 7]
        g.tube(finish, np.stack((x, y, z), axis=-1), 0.026 + (i % 4) * 0.006, 7)
        if mode == "x402" and i % 5 == 0:
            at = 56 + i % 19
            path = np.stack((x, y, z), axis=-1)
            g.tube("bronze", path[at : at + 8], 0.061, 11)
            g.tube("gold", path[at + 4 : at + 6], 0.064, 11)
        if mode == "webmcp" and i % 4 == 0:
            path = np.stack((x, y, z), axis=-1)
            at = 10 + (i * 17) % 88
            g.tube("porcelain", path[at : at + 4], 0.053, 10)
        if mode == "x402":
            end, center = x[-1], (y[-1], z[-1])
            g.ring("graphite", end - 0.30, 0.22, 0.077, 0.018, center=center, sides=12)
            g.ring("bronze", end - 0.12, 0.12, 0.081, 0.025, center=center, sides=12)
            g.ring("gold", end - 0.004, 0.035, 0.049, 0.002, center=center, sides=12)
        if mode == "hero" and i % 3 == 0:
            end, center = x[-1], (y[-1], z[-1])
            g.ring("gold", end - 0.05, 0.06, 0.050, 0.002, center=center, sides=12)


def assembly(mode):
    g = Geometry()
    if mode == "hero":
        inlet(g, -3.8, 1.06, "amber")
        # One milled sector of the jacket survives the cutaway, revealing the ribbon below it.
        g.ring("steel", -2.75, 0.83, 1.13, 0.98, arc=(-0.48, 1.57))
        g.ring("titanium", -2.00, 0.11, 1.16, 0.97, arc=(-0.48, 1.57))
        for i in range(13):
            a = -0.44 + i * 0.16
            g.ring("titanium", -2.73, 0.73, 1.147, 1.125, arc=(a, a + 0.042), sides=3)
        g.ring("bronze", -2.4, 0.29, 0.93, 0.63)
        g.ring("titanium", -2.1, 0.085, 1.01, 0.72)
        g.ring("graphite", -1.56, 0.28, 1.15, 0.71)
        g.ring("titanium", -1.34, 0.09, 1.18, 1.08)
        for i in range(28):
            a = i * TAU / 28
            g.ring("bronze", -1.36, 0.13, 1.10, 0.87, arc=(a, a + 0.085), sides=4)
        g.ring("titanium", -0.52, 0.10, 1.06, 0.78)
        g.ring("amber", 0.17, 0.10, 0.94, 0.68)
        filaments(g, mode, -2.72, 5.25)
    elif mode == "x402":
        inlet(g, -3.65, 0.95, "bronze")
        g.ring("bronze", -2.30, 0.30, 0.77, 0.62)
        g.ring("porcelain", -1.91, 0.28, 0.82, 0.60)
        g.ring("titanium", -1.83, 0.11, 0.89, 0.63)
        for i in range(18):
            a = i * TAU / 18
            g.ring("graphite", -1.63, 0.034, 0.79, 0.70, arc=(a, a + 0.15), sides=4)
        filaments(g, mode, -2.56, 4.60)
    elif mode == "cves":
        inlet(g, -4.15, 0.78, "red")
        for i, (x, r) in enumerate(
            (
                (-2.55, 0.81),
                (-1.83, 1.04),
                (-1.05, 1.25),
                (-0.13, 1.52),
                (0.75, 1.40),
                (1.55, 1.03),
                (2.26, 0.78),
            )
        ):
            arc = (-0.60, 4.80) if i in (2, 3, 4) else (0, TAU)
            g.ring("graphite", x, 0.28, r, r * 0.75, arc=arc)
            g.ring("red", x + 0.035, 0.20, r * 1.012, r * 0.93, arc=arc)
            g.ring("flare", x + 0.10, 0.034, r * 1.019, r * 0.97, arc=arc)
            g.ring("titanium", x + 0.235, 0.05, r * 1.016, r * 0.83, arc=arc)
            for j in range(14):
                a = arc[0] + j * (arc[1] - arc[0]) / 14
                g.ring(
                    "bronze",
                    x + 0.278,
                    0.036,
                    r * 0.985,
                    r * 0.79,
                    arc=(a, a + 0.11),
                    sides=5,
                )
        filaments(g, mode, -3.1, 3.90)
        collar(g, 3.15, 0.74, "red")
        g.ring("graphite", 4.05, 2.4, 0.42, 0.02)
    else:
        inlet(g, -4.15, 0.82, "deepblue")
        g.ring("titanium", -2.85, 0.16, 0.75, 0.58)
        g.ring("cyan", -2.55, 0.07, 0.67, 0.53)
        filaments(g, mode, -3.02, 3.05)
        g.ring("ice", 2.75, 0.09, 0.58, 0.45)
        collar(g, 3.07, 0.76, "deepblue")
        g.ring("graphite", 4.08, 2.6, 0.48, 0.03)
    return g


def photograph(mode, width, spp):
    height = round(width * 0.7083)
    transform = mi.ScalarTransform4f
    direction = [7, -15, 8]
    # Positive camera roll gives the four plates a common rising engineering axis.
    camera = transform.look_at(origin=direction, target=[0, 0, 0], up=[0.58, 0.10, 1])
    sensor = {
        "type": "orthographic",
        "to_world": camera @ transform.scale([4.86, 4.86, 1]),
        "sampler": {"type": "independent", "sample_count": spp},
        "film": {
            "type": "hdrfilm",
            "width": width,
            "height": height,
            "pixel_format": "rgba",
            "rfilter": {"type": "gaussian", "stddev": 0.52},
        },
    }
    scene = {
        "type": "scene",
        "integrator": {
            "type": "direct",
            "bsdf_samples": 4,
            "emitter_samples": 2,
            "hide_emitters": True,
        },
        "sensor": sensor,
    }
    # An invisible studio dome paints softbox reflections without putting boards in the shot.
    rows, cols = np.meshgrid(np.arange(256), np.arange(512), indexing="ij")
    lon = (cols + 0.5) * TAU / 512
    lat = (rows + 0.5) * math.pi / 256
    directions = np.stack(
        (np.sin(lat) * np.sin(lon), np.cos(lat), -np.sin(lat) * np.cos(lon)), axis=-1
    )
    studio = np.full((256, 512, 3), 0.045)
    for at, light_width, light_height, color in [
        ((1, -3, 6), 0.92, 0.22, (4.6, 5.0, 5.4)),
        ((-3, 3, 4), 0.81, 0.16, (6.4, 4.7, 3.0)),
        ((4, 1, -2), 0.69, 0.15, (3.0, 4.4, 6.4)),
        ((2, -5, -2), 0.64, 0.10, (3.1, 3.6, 4.2)),
    ]:
        forward = np.array(at) / np.linalg.norm(at)
        side = np.cross(forward, [1, 0, 0])
        side /= np.linalg.norm(side)
        up = np.cross(side, forward)
        lateral = np.maximum(abs(directions @ side) - light_width, 0)
        vertical = np.maximum(abs(directions @ up) - light_height, 0)
        weight = np.exp(-(lateral * lateral + vertical * vertical) / 0.006) * (
            directions @ forward > 0
        )
        studio += weight[:, :, None] * np.array(color) * 0.76
    with tempfile.TemporaryDirectory() as temp:
        file = str(Path(temp) / "studio.exr")
        mi.Bitmap(studio.astype("float32")).write(file)
        scene["studio"] = {"type": "envmap", "filename": file}
        scene.update(assembly(mode).export(Path(temp)))
        picture = np.asarray(mi.render(mi.load_dict(scene), seed=53))
    rgb = np.maximum(picture[:, :, :3], 0)
    alpha = picture[:, :, 3]
    # Unpremultiply the anti-aliased silhouette before tone mapping.
    rgb = np.divide(rgb, np.maximum(alpha[:, :, None], 1e-5))
    rgb = np.clip(
        (rgb * (2.51 * rgb + 0.03)) / (rgb * (2.43 * rgb + 0.59) + 0.14), 0, 1
    )
    rgb = np.where(rgb <= 0.00313, 12.92 * rgb, 1.055 * rgb ** (1 / 2.4) - 0.055)
    image = Image.fromarray((rgb * 255).astype("uint8")).convert("RGBA")
    image.putalpha(Image.fromarray((np.clip(alpha, 0, 1) * 255).astype("uint8")))
    # Halation follows the warm or cool optical core and remains transparent around the assembly.
    red, green, blue = rgb.transpose(2, 0, 1)
    if mode == "webmcp":
        light = np.maximum(green - red * 1.4, 0) * np.clip((blue - 0.25) * 2, 0, 1)
        glow = (40, 219, 242)
    elif mode == "cves":
        light = np.maximum(red - green * 1.6, 0)
        glow = (255, 69, 18)
    else:
        light = np.maximum(red - blue * 1.8, 0) * green
        glow = (255, 146, 47)
    hot = Image.fromarray((255 * np.clip(light * alpha, 0, 1)).astype("uint8"))
    haze = Image.new("RGBA", image.size, glow)
    haze.putalpha(
        hot.filter(ImageFilter.GaussianBlur(width * 0.018)).point(
            lambda v: min(255, v * 1.4)
        )
    )
    haze.alpha_composite(image)
    highlight = Image.new("RGBA", image.size, glow)
    highlight.putalpha(
        hot.filter(ImageFilter.GaussianBlur(width * 0.003)).point(lambda v: v * 0.28)
    )
    haze.alpha_composite(highlight)
    return haze


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("modes", nargs="*", default=MODES)
    cli.add_argument("--width", type=int, default=1280)
    cli.add_argument("--samples", type=int, default=38)
    cli.add_argument("--out", type=Path, default=OUTPUT)
    args = cli.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    for mode in args.modes:
        if mode not in MODES:
            cli.error(f"unknown plate: {mode}")
        plate = photograph(mode, args.width, args.samples)
        out = args.out / f"signal-{mode}.webp"
        plate.save(out, quality=86, method=6)
        print(f"{out} ({out.stat().st_size:,} bytes)", flush=True)
