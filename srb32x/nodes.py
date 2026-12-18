"""Build a fresh BSP tree in ZDoom's extended node format (XNOD).

SRB2's OpenGL renderer does not draw subsectors from their segs. It cuts the
map's bounding box along each node's partition line, then along the
subsector's own segs (hw_bsp.c HWR_CreatePlanePolygons), and a partition that
misses the polygon handed down to it gives the whole polygon to the front
child and nothing to the back (SplitPoly). The cartridge's trees have leaves
whose segs all lie on one line and partitions along the edges of their
parent's region, so in Greenflower 1 the bridge's subsector covered most of
the river and 38 subsectors had no floor at all. The Software renderer draws
the same trees correctly because it fills floors between walls.

This builder splits the cartridge's segs, which already say which side of
which line is drawn, until every leaf is a convex region of one sector, as
ordinary node builders do, so each partition crosses its parent's region.
Split points are exact rationals on two integer lines until they are written
as 16.16 fixed-point vertices, which XNOD stores and the classic format
would round to whole units. SRB2 computes seg angles and texture offsets
from the vertices and linedefs (p_setup.c P_LoadExtendedSubsectorsAndSegs);
the cartridge's offsets equal those distances.
"""
from math import ceil, floor, gcd
from struct import pack
import sys

# Evaluate at most this many candidate partitions for each node, spread
# evenly through the candidate list, so the build stays fast and
# deterministic.
CANDIDATES = 48
SPLIT_COST = 8


class Point:
    """X/D, Y/D with integers and D > 0."""
    __slots__ = ("x", "y", "d")

    def __init__(self, x, y, d=1):
        if d < 0:
            x, y, d = -x, -y, -d
        self.x, self.y, self.d = x, y, d

    def key(self):
        g = gcd(gcd(self.x, self.y), self.d)
        return self.x // g, self.y // g, self.d // g

    def fixed(self):
        # Round half away from zero to 16.16.
        def r(n):
            q, rem = divmod(abs(n) * 65536 * 2 + self.d, 2 * self.d)
            return q if n >= 0 else -q
        return r(self.x), r(self.y)


class Line:
    """The integer line through a linedef, in the direction of its seg."""
    __slots__ = ("x", "y", "dx", "dy")

    def __init__(self, x, y, dx, dy):
        self.x, self.y, self.dx, self.dy = x, y, dx, dy

    def cross(self, p):
        # Negative on the right, SRB2's front side (R_PointOnSide).
        return self.dx * (p.y - self.y * p.d) - self.dy * (p.x - self.x * p.d)

    def key(self):
        g = gcd(self.dx, self.dy)
        dx, dy = self.dx // g, self.dy // g
        if dx < 0 or dx == 0 and dy < 0:
            dx, dy = -dx, -dy
        # Lines are equal when parallel and through the same points.
        return dx, dy, dx * self.y - dy * self.x


class Seg:
    __slots__ = ("a", "b", "line", "side", "sector", "on")

    def __init__(self, a, b, line, side, sector, on):
        self.a, self.b, self.line, self.side, self.sector, self.on = a, b, line, side, sector, on


def side_of(part, seg):
    """0 front, 1 back, 2 crosses; collinear segs go by direction."""
    ca, cb = part.cross(seg.a), part.cross(seg.b)
    if ca == 0 and cb == 0:
        same = part.dx * seg.on.dx + part.dy * seg.on.dy > 0
        return 0 if same else 1
    if ca <= 0 and cb <= 0:
        return 0
    if ca >= 0 and cb >= 0:
        return 1
    return 2


def intersect(part, seg):
    """Where part crosses seg's own line, exactly."""
    l = seg.on
    den = part.dx * l.dy - part.dy * l.dx
    # Solve l.x + t*l.dx on part: part.cross == 0.
    num = part.dx * (l.y - part.y) - part.dy * (l.x - part.x)
    # t = -num/den, point = (l.x*den - num*l.dx, l.y*den - num*l.dy)/den
    return Point(l.x * den - num * l.dx, l.y * den - num * l.dy, den)


def snap(line, p):
    """The point on line nearest p, exactly."""
    if line.cross(p) == 0:
        return p
    n = line.dx * line.dx + line.dy * line.dy
    t = (p.x - line.x * p.d) * line.dx + (p.y - line.y * p.d) * line.dy  # times p.d
    return Point(line.x * n * p.d + t * line.dx, line.y * n * p.d + t * line.dy, n * p.d)


def convex(segs):
    sector = segs[0].sector
    for s in segs:
        if s.sector != sector:
            return False
        for t in segs:
            if t is s:
                continue
            ca, cb = s.on.cross(t.a), s.on.cross(t.b)
            if ca > 0 or cb > 0:
                return False
            if ca == 0 and cb == 0 and s.on.dx * t.on.dx + s.on.dy * t.on.dy < 0:
                return False
    return True


def choose(segs):
    seen, lines = set(), []
    for s in segs:
        k = s.on.key()
        if k not in seen:
            seen.add(k)
            lines.append(s.on)
    if len(lines) > CANDIDATES:
        step = len(lines) / CANDIDATES
        lines = [lines[int(i * step)] for i in range(CANDIDATES)]
    best, best_cost = None, None
    for part in lines:
        front = back = splits = 0
        for s in segs:
            k = side_of(part, s)
            if k == 0:
                front += 1
            elif k == 1:
                back += 1
            else:
                splits += 1
        if not splits and not (front and back):
            continue
        cost = abs(front - back) + SPLIT_COST * splits
        if best_cost is None or cost < best_cost:
            best, best_cost = part, cost
    if best is None:
        # A non-convex set always has a separating seg line; check them all.
        for s in segs:
            k = [side_of(s.on, t) for t in segs]
            if 1 in k or 2 in k:
                return s.on
    return best


def xnod(vertices, linedefs, segs, sector_of):
    """vertices: integer (x, y). linedefs: (v1, v2) per line. segs:
    (v1, v2, line, side), one per drawn line side piece. sector_of(line,
    side) gives the side's sector."""
    points = [Point(x, y) for x, y in vertices]
    work = []
    for a, b, line, side in segs:
        if vertices[a] == vertices[b]:
            continue
        v1, v2 = linedefs[line]
        (x1, y1), (x2, y2) = vertices[v1], vertices[v2]
        on = Line(x2, y2, x1 - x2, y1 - y2) if side else Line(x1, y1, x2 - x1, y2 - y1)
        # The cartridge rounds its own split points to whole units, so a
        # seg can end slightly off its linedef, and the two sides of a line
        # can disagree. Put both ends exactly on the line.
        ends = [snap(on, points[v]) for v in (a, b)]
        if ends[0].key() == ends[1].key():
            continue
        work.append(Seg(*ends, line, side, sector_of(line, side), on))
    if not work:
        raise ValueError("map has no segs")

    index = {}
    for i, p in enumerate(points):
        index.setdefault(p.key(), i)
    extra = []

    def vertex(p):
        k = p.key()
        if k not in index:
            index[k] = len(vertices) + len(extra)
            extra.append(p.fixed())
        return index[k]

    subsectors, out_segs, nodes = [], [], []

    def bounds(group):
        xs = [c for s in group for p in (s.a, s.b) for c in (p.x / p.d,)]
        ys = [c for s in group for p in (s.a, s.b) for c in (p.y / p.d,)]
        return ceil(max(ys)), floor(min(ys)), floor(min(xs)), ceil(max(xs))

    def leaf(group):
        subsectors.append(len(group))
        for s in group:
            out_segs.append((vertex(s.a), vertex(s.b), s.line, s.side))
        return 0x80000000 | (len(subsectors) - 1)

    def walk(group):
        if convex(group):
            return leaf(group), bounds(group)
        part = choose(group)
        if part is None:
            # Overlapping lines of two sectors, as in Castle Eggman 1, leave
            # a convex group that no seg line separates.
            return leaf(group), bounds(group)
        front, back = [], []
        for s in group:
            k = side_of(part, s)
            if k == 0:
                front.append(s)
            elif k == 1:
                back.append(s)
            else:
                p = intersect(part, s)
                one = Seg(s.a, p, s.line, s.side, s.sector, s.on)
                two = Seg(p, s.b, s.line, s.side, s.sector, s.on)
                if part.cross(s.a) < 0:
                    front.append(one)
                    back.append(two)
                else:
                    back.append(one)
                    front.append(two)
        if not front or not back:
            raise ValueError("partition separates nothing")
        right, rbox = walk(front)
        left, lbox = walk(back)
        x, y, dx, dy = part.x, part.y, part.dx, part.dy
        while not all(-32768 <= v <= 32767 for v in (dx, dy)):
            g = gcd(dx, dy)
            if g > 1:
                dx, dy = dx // g, dy // g
            else:
                raise ValueError("partition too long for XNOD")
        nodes.append(pack("<4h8h2I", x, y, dx, dy, *rbox, *lbox, right, left))
        box = (max(rbox[0], lbox[0]), min(rbox[1], lbox[1]), min(rbox[2], lbox[2]), max(rbox[3], lbox[3]))
        return len(nodes) - 1, box

    limit = sys.getrecursionlimit()
    sys.setrecursionlimit(max(limit, 20000))
    try:
        walk(work)
    finally:
        sys.setrecursionlimit(limit)
    if len(subsectors) >= 0x8000 or len(nodes) >= 0x8000:
        raise ValueError("too many subsectors for SRB2")

    data = bytearray(b"XNOD")
    data += pack("<II", len(vertices), len(extra))
    for x, y in extra:
        data += pack("<ii", x, y)
    data += pack("<I", len(subsectors))
    for n in subsectors:
        data += pack("<I", n)
    data += pack("<I", len(out_segs))
    for a, b, line, side in out_segs:
        data += pack("<IIHB", a, b, line, side)
    data += pack("<I", len(nodes))
    for node in nodes:
        data += node
    return bytes(data)
