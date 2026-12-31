# Headless Blender: the Yatagarasu crest as a slab of dispersive glass, turning once per loop.
# It carries the look and the timing of the retired eagle GIF (`animatedIcon.gif`, 135 frames, three turns):
# white when it faces the viewer, streaks of cyan, indigo, pink and cream while it whips round, amber and lime rims.
#
#   Blender -b -P scripts/brand/render-crest-spin.py -- <crest.svg> <out-dir> --size 900 --fps 60 --samples 96 [--angles 0,30,…]
#
# With --angles it renders stills at those turn angles (degrees) instead of the loop. --range a:b renders part of the
# loop. Frames are RGBA PNGs.
import bpy, bmesh, sys, os, math, re, argparse
import numpy as np
from mathutils import Vector
from mathutils.geometry import delaunay_2d_cdt

ap = argparse.ArgumentParser()
ap.add_argument('svg'); ap.add_argument('out')
ap.add_argument('--size', type=int, default=900)
ap.add_argument('--fps', type=int, default=60)
ap.add_argument('--samples', type=int, default=96)
ap.add_argument('--angles', default='')
ap.add_argument('--range', default='')
ap.add_argument('--thickness', type=float, default=0.125)
ap.add_argument('--bevel', type=float, default=0.0095)
ap.add_argument('--env', default='')
args = ap.parse_args(sys.argv[sys.argv.index('--') + 1:])
os.makedirs(args.out, exist_ok=True)

# The old spin: a 360° turn every 44.68 GIF frames (1.9 s). It never stops: a steady drift carries it through the front
# view, and a cubic Bézier that starts and ends at rest whips it round. All of it was fitted to the silhouette widths of
# the old frames (RMS 6.8 px of 245), and the speed is continuous where the loop repeats.
TURN_SECONDS = 1.9
EASE = (0.613, 0.0, 0.185, 1.0)
DRIFT = 0.069                                       # the share of the turn covered by the steady drift
REST = 4.0                                          # degrees off centre where the loop repeats, its slowest moment


def eased(turn):
    x1, y1, x2, y2 = EASE
    lo, hi = 0.0, 1.0
    for _ in range(50):
        m = (lo + hi) / 2
        if 3 * (1 - m) ** 2 * m * x1 + 3 * (1 - m) * m * m * x2 + m ** 3 < turn:
            lo = m
        else:
            hi = m
    m = (lo + hi) / 2
    whip = 3 * (1 - m) ** 2 * m * y1 + 3 * (1 - m) * m * m * y2 + m ** 3
    return DRIFT * turn + (1 - DRIFT) * whip


bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene

# ------------------------------------------------------------------ crest: the master's own Béziers, extruded
svg = open(args.svg).read()
d = re.search(r'<path[^>]*?\sd="([^"]+)"', svg).group(1)
tokens = re.findall(r'[MCZ]|-?\d*\.?\d+(?:e-?\d+)?', d)
subpaths, i, cmd = [], 0, None
while i < len(tokens):
    if tokens[i] in 'MCZ':
        cmd = tokens[i]
        i += 1
        if cmd == 'Z':
            continue
    if cmd == 'M':
        subpaths.append([(None, None, (float(tokens[i]), float(tokens[i + 1])))])
        i += 2
    else:
        x = [float(t) for t in tokens[i:i + 6]]
        i += 6
        subpaths[-1].append(((x[0], x[1]), (x[2], x[3]), (x[4], x[5])))

UNIT = 1 / 256.0


def place(p):
    return ((p[0] - 256) * UNIT, (256 - p[1]) * UNIT, 0)


STEPS = 10                                          # points per Bézier segment


def flatten(sub):
    """One closed subpath as an N×2 outline, without repeated points."""
    pts, prev = [], sub[0][2]
    segments = sub[1:]
    if math.dist(sub[0][2], sub[-1][2]) > 1e-3:
        segments = segments + [(sub[-1][2], sub[0][2], sub[0][2])]
    for c1, c2, end in segments:
        for k in range(STEPS):
            t = k / STEPS
            w = ((1 - t) ** 3, 3 * (1 - t) ** 2 * t, 3 * (1 - t) * t * t, t ** 3)
            q = place(tuple(sum(wi * c[j] for wi, c in zip(w, (prev, c1, c2, end))) for j in (0, 1)))[:2]
            if not pts or math.dist(q, pts[-1]) > 2e-4:
                pts.append(q)
        prev = end
    if math.dist(pts[0], pts[-1]) < 2e-4:
        pts.pop()
    return np.array(pts)


loops = [flatten(sub) for sub in subpaths]
flat_pts = np.concatenate(loops)
seg_a = flat_pts
seg_b = np.concatenate([np.roll(loop, -1, 0) for loop in loops])


def inside(points, seg_a=seg_a, seg_b=seg_b):
    """Even-odd test against every outline, as the master's fill rule."""
    x, y = points[:, 0:1], points[:, 1:2]
    ay, by = seg_a[None, :, 1], seg_b[None, :, 1]
    crosses = (ay > y) != (by > y)
    with np.errstate(divide='ignore', invalid='ignore'):
        at = seg_a[None, :, 0] + (y - ay) / (by - ay) * (seg_b[None, :, 0] - seg_a[None, :, 0])
    return (np.sum(crosses & (x < at), 1) % 2) == 1


def inward(loop):
    """Unit normals pointing into the glass."""
    t = np.roll(loop, -1, 0) - loop
    n = np.stack([-t[:, 1], t[:, 0]], 1)
    n /= np.linalg.norm(n, axis=1, keepdims=True)
    n = n + np.roll(n, 1, 0)
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-6)
    votes = inside(loop + n * 1e-3)
    return n if votes.mean() > 0.5 else -n


normals = np.concatenate([inward(loop) for loop in loops])


def local_width(origin, direction):
    """How far the glass reaches from an outline point along its inward normal."""
    o = origin + direction * 1e-4
    e = seg_b - seg_a
    det = direction[0] * e[:, 1] - direction[1] * e[:, 0]
    w = seg_a - o
    with np.errstate(divide='ignore', invalid='ignore'):
        t = (w[:, 0] * e[:, 1] - w[:, 1] * e[:, 0]) / det
        q = (w[:, 0] * direction[1] - w[:, 1] * direction[0]) / det
    hit = (np.abs(det) > 1e-12) & (t > 0) & (q >= 0) & (q <= 1)
    return t[hit].min() if hit.any() else 0.0


# The rounded edge is as deep as --bevel in the body and thins out into the feather tips, so it never crosses itself.
inset = np.array([min(args.bevel, 0.3 * local_width(p, n)) for p, n in zip(flat_pts, normals)])
for _ in range(3):
    start = 0
    for loop in loops:
        part = inset[start:start + len(loop)]
        inset[start:start + len(loop)] = np.minimum(part, (np.roll(part, 1) + part + np.roll(part, -1)) / 3)
        start += len(loop)

N = len(flat_pts)
following = np.concatenate([np.roll(np.arange(len(loop)), -1) + at for loop, at in
                            zip(loops, np.cumsum([0] + [len(loop) for loop in loops[:-1]]))])


def crossings(points):
    """Outline points whose edge properly crosses another edge."""
    p, q = points, points[following]
    d = q - p

    def side(o):
        rel = o[None, :, :] - p[:, None, :]
        return d[:, None, 0] * rel[..., 1] - d[:, None, 1] * rel[..., 0]

    s1, s2 = side(p), side(q)
    split = s1 * s2 < 0
    return np.flatnonzero((split & split.T).any(1))


for _ in range(40):
    bad = crossings(flat_pts + normals * inset[:, None])
    if not len(bad):
        break
    for _ in range(2):
        bad = np.unique(np.concatenate([bad, following[bad], np.flatnonzero(np.isin(following, bad))]))
    inset[bad] *= 0.6
RINGS = 5
profile = [(1 - math.cos(q), args.thickness - args.bevel + args.bevel * math.sin(q))
           for q in (math.pi / 2 * j / (RINGS - 1) for j in range(RINGS))]
profile = [(k, -z) for k, z in reversed(profile)] + profile     # back cap → back wall → front wall → front cap
verts = []
for k, z in profile:
    ring = flat_pts + normals * (inset * k)[:, None]
    verts += [(x, y, z) for x, y in ring]
faces, start = [], 0
for loop in loops:
    m = len(loop)
    solid_left = inside(loop + inward(loop) * 1e-3).mean() > 0.5 and np.sum(
        np.stack([-(np.roll(loop, -1, 0) - loop)[:, 1], (np.roll(loop, -1, 0) - loop)[:, 0]], 1) * inward(loop)) > 0
    for level in range(len(profile) - 1):
        lo, hi = level * N + start, (level + 1) * N + start
        for k in range(m):
            n1 = (k + 1) % m
            quad = (lo + k, lo + n1, hi + n1, hi + k)
            faces.append(quad if solid_left else quad[::-1])
    start += m
top = (len(profile) - 1) * N
cap = [Vector(verts[top + k][:2]) for k in range(N)]
edges, start = [], 0
for loop in loops:
    edges += [(start + k, start + (k + 1) % len(loop)) for k in range(len(loop))]
    start += len(loop)
cv, _, cf, orig, _, _ = delaunay_2d_cdt(cap, edges, [], 0, 1e-9)
assert len(cv) == N, f'the cap outline crosses itself: {len(cv)} points from {N}'
index = [o[0] for o in orig]
centres = np.array([[sum(cv[k][j] for k in f) / len(f) for j in (0, 1)] for f in cf])
ring = np.array([tuple(p) for p in cap])
keep = inside(centres, ring, ring[following])
for f, ok in zip(cf, keep):
    if ok:
        tri = [index[k] for k in f]
        faces.append(tuple(top + k for k in tri))
        faces.append(tuple(reversed(tri)))
mesh = bpy.data.meshes.new('crest')
mesh.from_pydata(verts, [], faces)
mesh.validate()
mesh.shade_smooth()
mesh.set_sharp_from_angle(angle=math.radians(40))
# The caps stay optically flat: their border is a sharp edge.
rim = {(top + p, top + q) for p, q in edges} | {(p, q) for p, q in edges}
rim |= {(q, p) for p, q in rim}
sharp = mesh.attributes.get('sharp_edge') or mesh.attributes.new('sharp_edge', 'BOOLEAN', 'EDGE')
for edge in mesh.edges:
    if tuple(edge.vertices) in rim:
        sharp.data[edge.index].value = True
probe = bmesh.new()
probe.from_mesh(mesh)
for e in [e for e in probe.edges if not e.is_manifold][:12]:
    print('OPEN', [tuple(round(x, 4) for x in q.co) for q in e.verts], len(e.link_faces))
print('MESH', len(mesh.vertices), 'points,', sum(not e.is_manifold for e in probe.edges), 'open edges, volume',
      round(probe.calc_volume(signed=True), 5))
probe.free()
crest = bpy.data.objects.new('crest', mesh)
scene.collection.objects.link(crest)
crest.rotation_euler = (math.pi / 2, 0, 0)          # faces −Y, towards the camera at rest

mat = bpy.data.materials.new('glass')
mat.use_nodes = True
glass = mat.node_tree.nodes['Principled BSDF']
for k, value in {'Base Color': (1, 1, 1, 1), 'Roughness': 0.0, 'IOR': 1.5, 'Transmission Weight': 1.0,
                 'Transmission Dispersion Scale': 1.0, 'Transmission Dispersion Abbe Number': 14.0}.items():
    glass.inputs[k].default_value = value
mesh.materials.append(mat)

# ------------------------------------------------------------------ the painted environment
# psi is the azimuth of a ray from the resting view direction. A flat slab does not bend a ray that crosses both faces,
# so at a turn of θ the crest shows the painting around psi = θ; the walls and bevels show the far bands above and below.
W, H = 4096, 2048
u = (np.arange(W) + 0.5) / W
v = (np.arange(H) + 0.5) / H
az = -(u - 0.5) * 2 * np.pi
psi = np.degrees(np.angle(np.exp(1j * (az - np.pi / 2))))[None, :].repeat(H, 0)
el = ((v - 0.5) * 180)[:, None].repeat(W, 1)
rng = np.random.default_rng(3)


def hexc(h):
    return np.array([(int(h[k:k + 2], 16) / 255) ** 2.2 for k in (1, 3, 5)])


def smooth(lo, hi, x):
    t = np.clip((x - lo) / (hi - lo), 0, 1)
    return t * t * (3 - 2 * t)


def mix(p, q, t):
    return p * (1 - t[..., None]) + q * t[..., None]


def flat(h):
    return np.ones((H, W, 1)) * hexc(h)


def streaks(palette, lo, hi, thin):
    """Horizontal bands over elevation: broad fields split by thin lines. Returns H×3."""
    out = np.zeros((H, 3))
    rows = (v - 0.5) * 180
    e = -90.0
    while e < 90:
        near = abs(e) < 16
        w = math.exp(rng.uniform(math.log(lo), math.log(hi))) * (1 if near else 5)
        if near and rng.random() < thin:
            w = rng.uniform(0.08, 0.28)
        out[(rows >= e) & (rows < e + w)] = hexc(palette[rng.integers(len(palette))])
        e += w
    return out


def blocks(palette, step):
    """Soft vertical fields over azimuth. Returns W×3."""
    xs = np.arange(-180, 181, step)
    cs = np.array([hexc(palette[rng.integers(len(palette))]) for _ in xs])
    cs[-1] = cs[0]
    return np.stack([np.interp(psi[0], xs, cs[:, k]) for k in range(3)], 1)


CYAN, SKY, INDIGO, VIOLET, PINK, ROSE, CREAM, WHITE, AMBER = (
    '#22D3E6', '#38B6F0', '#2B2FD0', '#6A3BD8', '#F28AD6', '#FF4F9A', '#FFF3B0', '#F6F6FA', '#F09A1E')
bandsA = streaks([INDIGO, INDIGO, SKY, CYAN, PINK, WHITE], 0.35, 1.7, 0.66)
bandsB = streaks([CREAM, INDIGO, CYAN, CREAM, INDIGO, SKY], 0.4, 2.0, 0.64)
bandsC = 1.15 * streaks([CREAM, WHITE, PINK, WHITE, SKY, CREAM], 1.6, 4.2, 0.2)
fieldsA = blocks([PINK, WHITE, CYAN, VIOLET, WHITE, SKY, PINK], 5.0)
fieldsB = blocks([CREAM, CYAN, WHITE, PINK, CREAM, SKY, ROSE], 6.0)

a = np.abs(psi)


def sector(x0, x1, soft):
    return smooth(x0 - soft, x0 + soft, a) * (1 - smooth(x1 - soft, x1 + soft, a))


def woven(bands, fields):
    return 0.68 * bands[:, None, :] + 0.42 * fields[None, :, :] * (0.25 + bands.mean(1)[:, None, None])


env = np.where((psi < 0)[..., None], woven(bandsA, fieldsA), woven(bandsB, fieldsB))
env = mix(env, bandsC[:, None, :].repeat(W, 1), sector(76, 104, 5))
# The first streaks to appear are a cyan sheet with a row of soft white windows, as on the old spin.
sheet = mix(flat(CYAN), bandsA[:, None, :].repeat(W, 1), np.full((H, W), 0.22))
windows = np.minimum(smooth(0, 0.6, 1.7 - np.abs(el - 0.4)), smooth(0, 0.6, 1.5 - np.abs((a - 27) % 5.2 - 2.6)))
env = mix(env, mix(sheet, flat(WHITE), windows * 0.85), sector(23, 40, 2) * (psi < 0))
# Far bands: what the walls and bevels show. Amber to one side, cool to the other.
warm = mix(flat(AMBER), flat(CREAM), smooth(-60, 60, el))
cool = mix(flat(INDIGO), flat(CYAN), smooth(-60, 60, el))
far = mix(warm, cool, smooth(0.3, 0.7, 0.5 + 0.5 * np.sin(np.radians(psi * 2))))
far = mix(far, flat(PINK), smooth(0.7, 1.0, np.sin(np.radians(psi * 5 - el)) * 0.5 + 0.5) * 0.7)
env = mix(env, far, smooth(8.5, 13, np.abs(el)) * 0.95)
# The white panels in front and behind, each with a deep blue slot: it crosses the crest as the turn settles.
panel = 1 - smooth(9, 14, np.abs(el))
env = mix(env, np.ones((H, W, 1)) * np.array([0.80, 0.80, 0.815]),
          (1 - smooth(20, 23, np.minimum(a, 180 - a))) * panel)
for centre in (0, 180):
    x = (psi - centre + 180) % 360 - 180
    env = mix(env, flat('#3F8FE8'), smooth(7.6, 9.8, x) * smooth(14.2, 12.8, x) * panel)
    env = mix(env, flat('#1226A8'), smooth(9.2, 11.0, x) * smooth(13.4, 12.4, x) * panel)
rgba = np.ones((H, W, 4), np.float32)
rgba[..., :3] = np.clip(env, 0, 4)
img = bpy.data.images.new('env', W, H, float_buffer=True, alpha=False)
img.colorspace_settings.name = 'Linear Rec.709'
img.pixels.foreach_set(rgba.ravel())
img.update()
if args.env:
    img.filepath_raw = args.env
    img.file_format = 'OPEN_EXR'
    img.save()

world = bpy.data.worlds.new('env')
world.use_nodes = True
scene.world = world
nt = world.node_tree
tex = nt.nodes.new('ShaderNodeTexEnvironment')
tex.image = img
nt.links.new(tex.outputs['Color'], nt.nodes['Background'].inputs['Color'])

# ------------------------------------------------------------------ the camera orbits; the crest and its light stay put
pivot = bpy.data.objects.new('pivot', None)
scene.collection.objects.link(pivot)
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam'))
scene.collection.objects.link(cam)
cam.parent = pivot
cam.location = (0, -8.6, 0)
cam.rotation_euler = (math.pi / 2, 0, 0)
cam.data.sensor_width = 36
cam.data.lens = 36 / (2 * 1.06 / 8.6)               # 1.06 half-units each side of a crest that is 1 half-unit tall
scene.camera = cam

r = scene.render
r.engine = 'CYCLES'
r.resolution_x = r.resolution_y = args.size
r.resolution_percentage = 100
r.film_transparent = True
scene.cycles.film_transparent_glass = False
r.image_settings.file_format = 'PNG'
r.image_settings.color_mode = 'RGBA'
r.image_settings.color_depth = '8'
r.use_persistent_data = True
scene.view_settings.view_transform = 'Standard'
prefs = bpy.context.preferences.addons['cycles'].preferences
prefs.compute_device_type = 'METAL'
prefs.get_devices()
for device in prefs.devices:
    device.use = device.type == 'METAL'
c = scene.cycles
c.device = 'GPU'
c.samples = args.samples
c.use_adaptive_sampling = True
c.adaptive_threshold = 0.02
c.use_denoising = True
c.denoiser = 'OPENIMAGEDENOISE'
c.max_bounces = c.transmission_bounces = 14
c.glossy_bounces = 6
c.sample_clamp_indirect = 6
c.blur_glossy = 0


def shoot(theta, path):
    pivot.rotation_euler = (0, 0, math.radians(theta))
    r.filepath = path
    bpy.ops.render.render(write_still=True)


if args.angles:
    for t in args.angles.split(','):
        shoot(REST - float(t), os.path.join(args.out, f'angle-{int(float(t)):03d}.png'))
else:
    n = round(TURN_SECONDS * args.fps)
    lo, hi = (int(x) for x in args.range.split(':')) if args.range else (0, n)
    for f in range(lo, min(hi, n)):
        path = os.path.join(args.out, f'{f:04d}.png')
        if not os.path.exists(path):
            shoot(REST - 360 * eased(f / n), path)
    print('LOOP', n, 'frames')
