#!/usr/bin/env python3
"""Dibuja Resources/AppIcon.svg: un pulpo de tinta con ocho brazos afilados cuyas ventosas marcan un nivel."""
import math
import pathlib

INK, IVORY = "#14242B", "#FFEBD1"


def bezier(p0, p1, p2, p3, steps=26):
    points = []
    for i in range(steps + 1):
        t = i / steps
        u = 1 - t
        points.append(tuple(u**3 * a + 3 * u * u * t * b + 3 * u * t * t * c + t**3 * d for a, b, c, d in zip(p0, p1, p2, p3)))
    return points


def curl(points, turn, radius, steps=16):
    """Prolonga el brazo con una espiral que se va cerrando."""
    (ax, ay), (bx, by) = points[-2], points[-1]
    angle = math.atan2(by - ay, bx - ax)
    x, y = bx, by
    out = list(points)
    for i in range(steps):
        r = radius * (1 - 0.62 * i / steps)
        step = turn / steps
        angle += step
        x += math.cos(angle) * r * abs(step)
        y += math.sin(angle) * r * abs(step)
        out.append((x, y))
    return out


def outline(points, base, tip):
    """Contorno de un trazo que se afila de `base` a `tip`."""
    lengths = [0]
    for a, b in zip(points, points[1:]):
        lengths.append(lengths[-1] + math.dist(a, b))
    left, right = [], []
    for i, (x, y) in enumerate(points):
        a, b = points[max(0, i - 1)], points[min(len(points) - 1, i + 1)]
        norm = math.dist(a, b) or 1
        nx, ny = -(b[1] - a[1]) / norm, (b[0] - a[0]) / norm
        half = (tip + (base - tip) * (1 - lengths[i] / lengths[-1]) ** 0.75) / 2
        left.append((x + nx * half, y + ny * half))
        right.append((x - nx * half, y - ny * half))
    text = lambda p: f"{p[0]:.1f} {p[1]:.1f}"
    return ("M" + "L".join(map(text, left)) + f"A{tip / 2:.1f} {tip / 2:.1f} 0 0 0 {text(right[-1])}"
            + "L" + "L".join(map(text, reversed(right))) + "Z"), lengths


# Brazos de la derecha, de dentro afuera; la izquierda es su reflejo.
arms = [
    ((536, 600), (548, 668), (540, 716), (572, 762), -2.6, 34),
    ((566, 590), (606, 650), (612, 706), (668, 736), -2.7, 33),
    ((596, 566), (668, 612), (690, 650), (750, 652), -2.8, 32),
    ((612, 530), (700, 548), (744, 552), (788, 512), -2.9, 31),
]
levels = [[5, 3, 4, 2], [3, 5, 2, 4]]
bodies, lit, dim = [], [], []
for side in (1, -1):
    for index, (p0, p1, p2, p3, turn, radius) in enumerate(arms):
        points = curl(bezier(p0, p1, p2, p3), turn, radius)
        points = [(512 + side * (x - 512), y) for x, y in points]
        path, lengths = outline(points, 84, 15)
        bodies.append(path)
        # Cinco ventosas por brazo; las encendidas suben desde la punta.
        for k in range(5):
            target = lengths[26] * (0.98 - k * 0.145)
            j = max(i for i, l in enumerate(lengths) if l <= target)
            t = (target - lengths[j]) / (lengths[j + 1] - lengths[j])
            x, y = (a + (b - a) * t for a, b in zip(points[j], points[j + 1]))
            r = 8.2 + k * 1.75
            (lit if k < levels[0 if side == 1 else 1][index] else dim).append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{r:.1f}"/>')

svg = f"""<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024" role="img" aria-labelledby="title">
  <title id="title">Octo</title>
  <defs>
    <linearGradient id="tile" x1="320" y1="100" x2="652" y2="924" gradientUnits="userSpaceOnUse">
      <stop stop-color="#74DACE"/>
      <stop offset=".48" stop-color="#38B1AD"/>
      <stop offset="1" stop-color="#1A7E8B"/>
    </linearGradient>
  </defs>
  <path fill="url(#tile)" d="M370 100H654C747 100 793 100 836 123C864 138 886 160 901 188C924 231 924 277 924 370V654C924 747 924 793 901 836C886 864 864 886 836 901C793 924 747 924 654 924H370C277 924 231 924 188 901C160 886 138 864 123 836C100 793 100 747 100 654V370C100 277 100 231 123 188C138 160 160 138 188 123C231 100 277 100 370 100Z"/>
  <g fill="{INK}">
    <path d="M512 186C622 186 698 262 698 362C698 428 662 462 650 506C640 560 620 640 512 640C404 640 384 560 374 506C362 462 326 428 326 362C326 262 402 186 512 186Z"/>
    {"".join(f'<path d="{path}"/>' for path in bodies)}
  </g>
  <g fill="{IVORY}" fill-opacity=".2">{"".join(dim)}</g>
  <g fill="{IVORY}">{"".join(lit)}
    <ellipse cx="438" cy="488" rx="50" ry="44"/><ellipse cx="586" cy="488" rx="50" ry="44"/>
  </g>
  <g fill="{INK}">
    <rect x="410" y="478" width="56" height="27" rx="13.5"/><rect x="558" y="478" width="56" height="27" rx="13.5"/>
    <path d="M380 436H496V468Q438 450 380 472Z"/><path d="M644 436H528V468Q586 450 644 472Z"/>
  </g>
</svg>
"""
pathlib.Path(__file__).resolve().parent.parent.joinpath("Resources/AppIcon.svg").write_text(svg)
