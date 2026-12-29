// The 3D scene that fills the first screen: a harbor at night, one ship for each dev server.
import {
  ACESFilmicToneMapping, AdditiveBlending, CanvasTexture, Color, CylinderGeometry, DirectionalLight, DynamicDrawUsage, ExtrudeGeometry, Group,
  InstancedMesh, Mesh, MeshBasicMaterial, MeshStandardMaterial, Object3D, PerspectiveCamera, PlaneGeometry, PMREMGenerator, PointLight,
  Scene, Shape, SphereGeometry, SRGBColorSpace, Vector3, WebGLRenderer,
} from './three.js'

const MINT = new Color('#4fe3ab'), ORANGE = new Color('#ff9a45'), WARM = new Color('#ffd79a'), SLATE = new Color('#50616e'), WHITE = new Color('#f4fffb')
const FONT = '-apple-system, system-ui, sans-serif', MONO = 'ui-monospace, Menlo, monospace', Q = Math.PI / 2
const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v)), mix = (a, b, t) => a + (b - a) * t
const smooth = (a, b, v) => { const t = clamp((v - a) / (b - a)); return t * t * (3 - 2 * t) }
const near = (v, to, rate, dt) => mix(v, to, 1 - Math.exp(-rate * dt))

/** The same made-up servers as the panel in the hero. x is the berth. */
const FLEET = [
  { port: 3000, name: 'acme-storefront', pid: 'node 48213', mem: 612, open: true, used: true, x: -3.9 },
  { port: 4321, name: 'docs-site', pid: 'node 48377', mem: 238, x: -1.3 },
  { port: 5174, name: 'admin-dashboard', pid: 'node 50112', mem: 391, open: true, used: true, x: 1.3 },
  { port: 8787, name: 'billing-api', pid: 'php 47790', mem: 655, x: 3.9 },
]
/** Where the camera stands and looks. The second one is for tall, narrow screens. */
const SHOTS = {
  names: [[0, 3, 17, 0, 1.05, -.6], [-2.6, 2.9, 16, -2.6, .75, -.6]], memory: [[2.2, 3.8, 17, .1, 1.05, -.6], [3.1, 3.4, 16, 2.65, .75, -.6]],
  exposed: [[-1.6, 4.3, 16.6, 0, .95, -.4], [-3, 4, 15.8, -2.6, .55, -.4]], phone: [[-3.4, 1.8, 10, -4.5, .8, 0], [-2.8, 1.9, 13, -3, .7, 0]],
  idle: [[-5, 2.4, 11.4, -2.9, .75, -2], [-2.2, 2.3, 12.4, -1.2, .8, -2]], restart: [[-1.6, 2.4, 11.4, -3.1, .75, -2], [-.5, 2.3, 12.4, -1.25, .8, -2]],
}
/** What the tag over ship i says: big line, small line, color. */
function tagOf(story, done, s, i) {
  if (story === 'names') return done ? [s.name, `Port ${s.port}`, 'mint'] : [s.pid, `Port ${s.port}`, 'gray']
  if (story === 'memory') return done ? [`${s.mem} MB`, s.name, i === 3 ? 'orange' : 'mint'] : ['? MB', s.name, 'gray']
  if (story === 'exposed') return !done ? [s.name, 'Who can reach it?', 'gray'] : s.open ? [s.name, 'Anyone on your Wi-Fi', 'orange'] : [s.name, 'Only this Mac', 'mint']
  if (story === 'phone') return i === 0 ? [s.name, '192.168.1.24:3000', 'mint'] : null
  if (i !== 1) return null
  if (story === 'idle') return done ? [s.name, 'Stopped, 238 MB freed', 'mint'] : [s.name, 'Idle for an hour', 'orange']
  return done ? [s.name, 'Running again', 'mint'] : [s.name, 'Recently stopped', 'gray']
}

const drawings = [], threaded = typeof document === 'undefined'
function drawing(w, h, paint) {
  const c = threaded ? new OffscreenCanvas(w, h) : Object.assign(document.createElement('canvas'), { width: w, height: h })
  const g = c.getContext('2d'), map = new CanvasTexture(c); map.colorSpace = SRGBColorSpace; map.anisotropy = 8
  drawings.push(map); const draw = (...a) => { g.clearRect(0, 0, w, h); paint(g, w, h, ...a); map.needsUpdate = true }
  return { map, draw }
}
const box = (g, x, y, w, h, r, fill) => { g.fillStyle = fill; g.beginPath(); g.roundRect(x, y, w, h, r); g.fill() }
const text = (g, s, x, y, size, fill, weight = 600, align = 'left', font = FONT) => { g.font = `${weight} ${size}px ${font}`; g.fillStyle = fill; g.textAlign = align; g.fillText(s, x, y) }
let seed = 7; const rnd = () => (seed = seed * 16807 % 2147483647) / 2147483647

/** A flat slab with rounded corners, lying down, top face at y = 0. */
function slab(w, d, h, r, bevel = .012) {
  const s = new Shape(), x = w / 2 - bevel, y = d / 2 - bevel
  s.moveTo(-x + r, -y); s.lineTo(x - r, -y); s.absarc(x - r, -y + r, r, -Q, 0); s.lineTo(x, y - r); s.absarc(x - r, y - r, r, 0, Q)
  s.lineTo(-x + r, y); s.absarc(-x + r, y - r, r, Q, 2 * Q); s.lineTo(-x, -y + r); s.absarc(-x + r, -y + r, r, 2 * Q, 3 * Q)
  return new ExtrudeGeometry(s, { depth: h - bevel * 2, bevelEnabled: true, bevelSize: bevel, bevelThickness: bevel, bevelSegments: 2, curveSegments: 5 }).rotateX(-Q).translate(0, -h + bevel, 0)
}
/** A hull seen from above, bow towards -z, narrower at the waterline. */
function hullShape(half, length, height, lift, pinch) {
  const s = new Shape(), a = length / 2
  s.moveTo(-half * .86, -a); s.lineTo(half * .86, -a); s.quadraticCurveTo(half, -a, half, -a + .14); s.lineTo(half, a * .3); s.quadraticCurveTo(half * .95, a * .78, 0, a); s.quadraticCurveTo(-half * .95, a * .78, -half, a * .3); s.lineTo(-half, -a + .14); s.quadraticCurveTo(-half, -a, -half * .86, -a)
  const g = new ExtrudeGeometry(s, { depth: height, bevelEnabled: false, curveSegments: 14 }).rotateX(-Q).translate(0, lift, 0), p = g.attributes.position
  for (let i = 0; i < p.count; i++) if (p.getY(i) < lift + height / 2) { p.setX(i, p.getX(i) * pinch); p.setZ(i, p.getZ(i) * (p.getZ(i) < 0 ? pinch : .96)) }
  g.computeVertexNormals(); return g
}

export function createWorld(canvas, calm, sharpness) {
  const renderer = new WebGLRenderer({ canvas, antialias: true, powerPreference: 'low-power' })
  renderer.autoClear = false; renderer.toneMapping = ACESFilmicToneMapping; renderer.toneMappingExposure = 1.1
  const scene = new Scene(), world = new Group(), camera = new PerspectiveCamera(32, 1, .1, 120); scene.add(world)
  const add = (parent, geometry, material, x = 0, y = 0, z = 0) => { const m = new Mesh(geometry, material); m.position.set(x, y, z); parent.add(m); return m }
  const flat = (map, more) => new MeshBasicMaterial({ map, transparent: true, toneMapped: false, ...more })
  const solid = (color, roughness, metalness) => new MeshStandardMaterial({ color, roughness, metalness })
  const lamp = (map, color, more) => flat(map, { color, blending: AdditiveBlending, depthWrite: false, ...more })
  const glowArt = drawing(128, 128, g => { const r = g.createRadialGradient(64, 64, 0, 64, 64, 64); r.addColorStop(0, '#fff'); r.addColorStop(.18, '#ffffff88'); r.addColorStop(.5, '#ffffff1c'); r.addColorStop(1, '#fff0'); g.fillStyle = r; g.fillRect(0, 0, 128, 128) }); glowArt.draw(); const glow = glowArt.map

  // Moonlight and quay lamps, baked into what the hulls reflect
  const studio = new Scene()
  for (const [c, k, x, y, z, w, h] of [['#8ff5e0', 5, 4, 3, -8, 16, 3], ['#5fd0ff', 1.6, -8, 4, -2, 4, 7], ['#ffd9a0', 2.6, 3, 5, 8, 10, 2.5], ['#d8fff2', 2.4, 0, 9, 0, 9, 3], ['#123a44', 1.2, 0, 1, 9, 16, 6]]) {
    const p = add(studio, new PlaneGeometry(w, h), new MeshBasicMaterial({ color: new Color(c).multiplyScalar(k), side: 2 }), x, y, z); p.lookAt(0, 0, 0)
  }
  const pm = new PMREMGenerator(renderer); scene.environment = pm.fromScene(studio, .03).texture; pm.dispose()
  const moon = new DirectionalLight('#a6fff0', 1.5); moon.position.set(5, 4.5, -7); const fill = new DirectionalLight('#ffe2b8', 1.25); fill.position.set(-3, 5, 8); scene.add(moon, fill)

  // Night sky, moon, far coast
  const sky = drawing(2048, 1024, (g, w, h) => {
    const a = g.createLinearGradient(0, 0, 0, h * .76); [[0, '#05070d'], [.5, '#081019'], [.72, '#0b2530'], [.88, '#125058'], [.96, '#2b8f86'], [1, '#7fdcc0']].forEach(([p, c]) => a.addColorStop(p, c)); g.fillStyle = a; g.fillRect(0, 0, w, h)
    for (let i = 0; i < 260; i++) { g.fillStyle = `rgba(225,255,247,${.15 + rnd() * .6})`; const r = .6 + rnd() * 1.1; g.beginPath(); g.arc(rnd() * w, h * (.24 + rnd() * .4), r, 0, 7); g.fill() }
    const x = w * .615, y = h * .6, r = g.createRadialGradient(x, y, 0, x, y, 330); r.addColorStop(0, '#f6fff6'); r.addColorStop(.135, '#e2fbea'); r.addColorStop(.15, '#8ff0d05a'); r.addColorStop(.5, '#5eead41a'); r.addColorStop(1, '#5eead400'); g.fillStyle = r; g.fillRect(0, 0, w, h)
    const ridge = (base, amp, f, s, c) => { g.fillStyle = c; g.beginPath(); g.moveTo(0, h); for (let x = 0; x <= w; x += 8) g.lineTo(x, h * base - amp * (Math.sin(x * f + s) + .6 * Math.sin(x * f * 2.3 + s * 2) + .25 * Math.sin(x * f * 5.7 + s))); g.lineTo(w, h); g.fill() }
    ridge(.735, 17, .0052, 1, '#17606180'); ridge(.75, 9, .009, 4, '#0c3a42')
    for (let i = 0; i < 120; i++) { g.fillStyle = rnd() < .75 ? '#ffd79ac0' : '#8ff0d0a0'; g.fillRect(rnd() * w, h * (.7505 + rnd() * .008), 1.6, 1.6) }
  }); sky.draw(); sky.map.repeat.y = .76; sky.map.offset.y = .24
  add(world, new PlaneGeometry(112, 42.5), new MeshBasicMaterial({ map: sky.map, toneMapped: false, depthWrite: false }), 4, 21.25, -40).renderOrder = -3
  // Water: the world is drawn upside down first, then this over it
  const water = drawing(512, 512, g => { g.fillStyle = '#06161d'; g.fillRect(0, 0, 512, 512); for (let i = 0; i < 230; i++) { const w = 30 + rnd() * 120, x = rnd() * 512, y = rnd() * 512; for (const o of [0, -512]) box(g, x + o, y, w, 1.5 + rnd() * 1.6, 2, `rgba(130,240,215,${.03 + rnd() * .1})`) } }); water.draw()
  water.map.wrapS = water.map.wrapT = 1000; water.map.repeat.set(9, 14)
  const sea = add(scene, new PlaneGeometry(120, 80).rotateX(-Q), new MeshBasicMaterial({ map: water.map, transparent: true, opacity: .7, depthWrite: false, toneMapped: false })); sea.renderOrder = -1

  // The quay you stand on, its fingers, and a numbered board for each berth
  const stone = solid('#33454d', .85, .1), timber = solid('#5a5148', .8, .05), iron = solid('#1a252c', .5, .5)
  for (const x of [-5.2, -2.6, 0, 2.6, 5.2]) {
    add(world, slab(.46, 3.7, .1, .04), timber, x, .26, .15); for (const z of [-1.5, .1, 1.7]) add(world, new CylinderGeometry(.05, .05, .3, 10), iron, x + .16, .1, z)
    const post = add(world, new CylinderGeometry(.016, .022, .62, 8), iron, x, .57, -1.55); add(world, new SphereGeometry(.045, 12, 8), new MeshBasicMaterial({ color: WARM, toneMapped: false }), x, .9, post.position.z); add(world, new PlaneGeometry(.8, .8), lamp(glow, WARM, { opacity: .7 }), x, .9, post.position.z + .02)
  }
  add(world, slab(40, 2.4, .5, .05), stone, 0, .27, 3.15)
  const boards = FLEET.map(s => {
    const art = drawing(420, 190, (g, w, h, on) => { box(g, 0, 0, w, h, 34, on ? '#0c2a2b' : '#141c22'); g.strokeStyle = on ? '#4fe3ab' : '#475763'; g.lineWidth = 7; g.beginPath(); g.roundRect(7, 7, w - 14, h - 14, 28); g.stroke(); text(g, s.port, w / 2, 134, 112, on ? '#6ff0bd' : '#7b8b97', 700, 'center', MONO) }); art.draw(true)
    for (const k of [-.3, .3]) add(world, new CylinderGeometry(.018, .018, .34, 8), iron, s.x + k, .4, 2.06)
    add(world, slab(.96, .44, .05, .07).rotateX(Q), iron, s.x, .68, 2.06); add(world, new PlaneGeometry(.93, .42), flat(art.map), s.x, .68, 2.075); return art
  })

  // The ships
  const hullTop = hullShape(.42, 2.35, .3, .1, .84), hullBand = hullShape(.425, 2.36, .05, .33, 1), crate = slab(.33, .37, .185, .015, .008), PAINT = ['#37c98f', '#2b8f93', '#e9dcc0', '#e58a3e', '#3f6f86'].map(c => new Color(c))
  const windows = drawing(256, 96, g => { box(g, 0, 0, 256, 96, 10, '#0d1a20'); for (let i = 0; i < 4; i++) box(g, 16 + i * 58, 24, 48, 48, 8, '#fff') }); windows.draw()
  const dummy = new Object3D(), tint = new Color(), p = new Vector3(), q = new Vector3()
  const ships = FLEET.map((s, i) => {
    const body = new Group(), n = Math.round(s.mem / 40); world.add(body)
    add(body, hullTop, solid(['#23505a', '#2a4658', '#1f5650', '#33475c'][i], .38, .45)); add(body, hullBand, solid('#3ecb98', .5, .1)); add(body, slab(.7, 1.6, .02, .05, .004), solid('#6d6357', .8, .05), 0, .395, .3)
    const white = solid('#cfd8d6', .5, .1), glass = new MeshBasicMaterial({ map: windows.map, toneMapped: false })
    add(body, slab(.66, .42, .42, .05), white, 0, .8, -.62); add(body, slab(.74, .34, .2, .05), white, 0, 1.0, -.62)
    add(body, new PlaneGeometry(.62, .17), glass, 0, .9, -.446); add(body, new PlaneGeometry(.3, .15).rotateY(Q), glass, .372, .9, -.62); add(body, new PlaneGeometry(.3, .15).rotateY(-Q), glass, -.372, .9, -.62)
    add(body, new CylinderGeometry(.075, .085, .3, 16), solid('#3ecb98', .5, .1), .17, 1.12, -.7); add(body, new CylinderGeometry(.012, .016, .5, 8), iron, -.1, 1.24, -.62)
    const bulb = add(body, new SphereGeometry(.05, 14, 10), new MeshBasicMaterial({ toneMapped: false }), -.1, 1.5, -.62), halo = add(body, new PlaneGeometry(.95, .95), lamp(glow, MINT), -.1, 1.5, -.62)
    const cargo = new InstancedMesh(crate, solid('#ffffff', .6, .15), n), paint = Array.from({ length: n }, (_, k) => PAINT[(k * 7 + i * 3 + (k / 6 | 0)) % 5]); cargo.instanceMatrix.setUsage(DynamicDrawUsage); cargo.frustumCulled = false; for (let k = 0; k < n; k++) cargo.setColorAt(k, paint[k]); body.add(cargo)
    const art = drawing(760, 224, (g, w, h, big, small, tone) => { const c = { mint: '#6ff0bd', orange: '#ffb066', gray: '#a9b7c0' }[tone]; box(g, 0, 0, w, h, 46, '#0a1318e8'); g.strokeStyle = `${c}80`; g.lineWidth = 4; g.beginPath(); g.roundRect(3, 3, w - 6, h - 6, 43); g.stroke(); text(g, big, w / 2, 106, 76, '#f2fffa', 700, 'center'); text(g, small, w / 2, 176, 48, c, 600, 'center') })
    const tag = add(world, new PlaneGeometry(2.05, .604), flat(art.map, { depthTest: false })); tag.renderOrder = 8
    return { s, i, n, body, glass, bulb, halo, cargo, paint, art, tag, flip: 1, said: '', size: 0 }
  })

  // Rings on the water around a ship the whole Wi-Fi can reach
  const ringArt = drawing(256, 256, g => { g.strokeStyle = '#fff'; g.lineWidth = 5; g.beginPath(); g.arc(128, 128, 120, 0, 7); g.stroke() }); ringArt.draw()
  const rings = [0, 2].flatMap(i => [0, 1, 2].map(k => ({ i, k, m: add(world, new PlaneGeometry(1, 1).rotateX(-Q), lamp(ringArt.map, ORANGE), FLEET[i].x, .035, -.4) })))

  // The lighthouse
  const tower = new Group(); tower.position.set(8.2, 0, -8); world.add(tower)
  add(tower, new CylinderGeometry(1.1, 1.7, .6, 9), solid('#1b2a31', .95, 0), 0, .1, 0); for (let i = 0; i < 4; i++) add(tower, new CylinderGeometry(.36 - i * .045, .405 - i * .045, .8, 24), solid(i % 2 ? '#2fae80' : '#d5dedb', .6, .05), 0, .78 + i * .8, 0)
  add(tower, new CylinderGeometry(.34, .34, .06, 24), iron, 0, 3.6, 0); const eye = add(tower, new CylinderGeometry(.16, .16, .34, 18), new MeshBasicMaterial({ color: '#f2fff4', toneMapped: false }), 0, 3.8, 0); add(tower, new CylinderGeometry(.02, .27, .24, 24), iron, 0, 4.09, 0)
  const flare = add(tower, new PlaneGeometry(3.4, 3.4), lamp(glow, '#d9ffe9'), 0, 3.8, .1)
  const beamArt = drawing(8, 256, g => { const a = g.createLinearGradient(0, 0, 0, 256); a.addColorStop(0, '#fff0'); a.addColorStop(.35, '#ffffff26'); a.addColorStop(1, '#ffffffa0'); g.fillStyle = a; g.fillRect(0, 0, 8, 256) }); beamArt.draw()
  const beam = new Group(); beam.position.set(8.2, 3.8, -8); world.add(beam); const ray = add(beam, new CylinderGeometry(1.15, .1, 15, 28, 1, true).translate(0, 7.5, 0).rotateX(Q), lamp(beamArt.map, '#c9ffe6', { side: 2, opacity: .3 })); ray.renderOrder = 4
  const aim = new Vector3(0, 0, 0)

  // The phone, and the light that reaches it
  const qr = drawing(480, 980, (g, w, h, on) => {
    box(g, 0, 0, w, h, 62, on ? '#f6faf8' : '#0b1217')
    if (!on) { const m = 13, x0 = 58, y0 = 290; box(g, 34, 266, 412, 412, 34, '#fff'); seed = 91; for (let r = 0; r < 28; r++) for (let c = 0; c < 28; c++) if (rnd() < .48) { g.fillStyle = '#0b1217'; g.fillRect(x0 + c * m, y0 + r * m, m, m) }
      for (const [c, r] of [[0, 0], [21, 0], [0, 21]]) { const x = x0 + c * m, y = y0 + r * m; box(g, x - 4, y - 4, 7 * m + 8, 7 * m + 8, 0, '#fff'); box(g, x, y, 7 * m, 7 * m, 16, '#0b1217'); box(g, x + m, y + m, 5 * m, 5 * m, 10, '#fff'); box(g, x + 2 * m, y + 2 * m, 3 * m, 3 * m, 6, '#0b1217') }
      text(g, 'Scan to open', w / 2, 180, 50, '#f2fffa', 700, 'center'); text(g, '192.168.1.24:3000', w / 2, 766, 38, '#6ff0bd', 600, 'center', MONO); return }
    text(g, 'Acme', 44, 134, 56, '#0b1217', 750); box(g, 380, 92, 56, 48, 14, '#d7e4df'); box(g, 36, 176, 408, 330, 34, '#37c98f'); text(g, 'New in store', 70, 420, 46, '#062018', 700); box(g, 70, 442, 150, 40, 20, '#062018')
    for (const [x, y, c] of [[36, 536, '#e9dcc0'], [252, 536, '#bfe3dc'], [36, 772, '#f3c79a'], [252, 772, '#cdd9e6']]) { box(g, x, y, 192, 150, 26, c); box(g, x, y + 166, 120, 16, 8, '#0b121755') }
  }); qr.draw(false)
  const phone = new Group(); phone.position.set(-2.05, 1.0, 1.9); phone.rotation.set(-.12, -.12, .03); world.add(phone); phone.userData.s = 0
  add(phone, slab(.72, 1.44, .07, .1, .016).rotateX(Q), solid('#20272c', .3, .8)); add(phone, new PlaneGeometry(.665, 1.358), flat(qr.map), 0, 0, .006)
  const shine = new PointLight('#7dffd0', 0, 3.5, 1.8); shine.position.set(-2.05, 1.1, 2.6); world.add(shine)
  const MOTES = 26, motes = new InstancedMesh(new PlaneGeometry(.3, .3), lamp(glow, MINT), MOTES); motes.instanceMatrix.setUsage(DynamicDrawUsage); motes.frustumCulled = false; motes.renderOrder = 5; world.add(motes)

  let story = 'names', fixed = false, heal = 0, time = 0, away = 0, look = { x: 0, y: 0 }, lean = { x: 0, y: 0 }, fly = null, aspect = 1.6
  const tall = () => aspect < .9, shot = () => SHOTS[story][tall() ? 1 : 0]; let cam = [...shot()]
  const hush = calm ? 0 : 1

  function pose(dt) {
    water.map.offset.set(time * .004, time * .012)
    // docs-site leaves for the horizon, or comes back from it
    const gone = (story === 'idle' && fixed) || (story === 'restart' && !fixed) ? 1 : 0, was = away; away = clamp(away + Math.sign(gone - away) * dt / (story === 'idle' || story === 'restart' ? 3.4 : .9)); if (Math.abs(gone - away) < .004) away = gone
    if ((was > .5) !== (away > .5)) boards[1].draw(away <= .5)
    for (const o of ships) {
      const { s, i, body } = o, out = i === 1 ? smooth(0, 1, away) : 0, asleep = i === 1 && (story === 'idle' || (story === 'restart' && away > .6)), live = s.used || (i === 1 && story === 'restart' && fixed && away < .3)
      body.position.set(s.x + out * out * 3.2, Math.sin(time * 1.1 + i * 1.9) * .022 * hush - .03, -.4 - out * out * 25); body.rotation.set(Math.sin(time * .9 + i) * .012 * hush, mix(.42, -.12, smooth(0, .3, out)), Math.sin(time * 1.3 + i * 2.2) * .018 * hush)
      const small = 1 - smooth(.93, 1, away) * (i === 1 ? 1 : 0); body.visible = small > .01; body.scale.setScalar(Math.max(.001, small))
      o.lit = near(o.lit ?? 1, asleep ? .12 : 1, 3, dt); o.glass.color.copy(WARM).multiplyScalar(o.lit)
      const alarm = story === 'exposed' && s.open ? smooth(.1, .7, heal) : 0, on = Math.max(alarm, live ? 1 : .1); tint.copy(live ? MINT : SLATE).lerp(ORANGE, alarm); o.bulb.material.color.copy(tint).multiplyScalar(live || alarm ? 1 : .6); o.halo.material.color.copy(tint).multiplyScalar(on * (.8 + .2 * Math.sin(time * 3 + i))); o.halo.quaternion.copy(camera.quaternion).premultiply(body.quaternion.clone().invert())
      // Cargo is memory: one crate for every 40 MB, all of them gray until it's weighed
      const hidden = story === 'memory' ? 1 - heal : 0
      for (let k = 0; k < o.n; k++) { const at = smooth(k / o.n * .75, k / o.n * .75 + .25, heal), drop = story === 'memory' && fixed ? (1 - at) : 0
        dummy.position.set((k % 2 - .5) * .35, .585 + (k / 6 | 0) * .19 + drop * .5, -.13 + (k % 6 >> 1) * .39); dummy.scale.setScalar(1); dummy.rotation.set(0, 0, 0); dummy.updateMatrix(); o.cargo.setMatrixAt(k, dummy.matrix); o.cargo.setColorAt(k, tint.copy(o.paint[k]).lerp(SLATE, story === 'memory' ? (fixed ? 1 - at : 1) * .92 : hidden)) }
      o.cargo.instanceMatrix.needsUpdate = o.cargo.instanceColor.needsUpdate = true
      // Tags turn over when what they say changes, one ship after the other
      const say = tagOf(story, fixed && heal > .12 + i * .16, s, i), key = say ? say.join('|') : ''
      if (key !== o.said && key) { if (o.said && o.size > .5) o.flip = 0; else o.art.draw(...say); o.said = key; o.next = say } else if (!key) o.said = ''
      if (o.flip < 1) { const b = o.flip; o.flip = Math.min(1, o.flip + dt * 2.4); if (b < .5 && o.flip >= .5) o.art.draw(...o.next) }
      o.size = near(o.size, key ? 1 : 0, 7, dt); o.tag.visible = o.size > .01; o.tag.position.set(s.x + .02, 2.02 + Math.sin(time * 1.2 + i) * .025 * hush, -.4); o.tag.quaternion.copy(camera.quaternion); o.tag.scale.set(o.size, Math.max(.001, o.size * Math.abs(Math.cos(o.flip * Math.PI))), 1)
    }
    const spread = story === 'exposed' ? smooth(.1, .5, heal) : 0
    for (const { i, k, m } of rings) { const u = calm ? (k + 1) / 3.4 : (time * .3 + k / 3 + i * .1) % 1; m.scale.setScalar(1.2 + u * 3.4); m.material.opacity = spread * (1 - u) * .85; m.visible = spread > .01 }
    // The lighthouse looks at what matters, and otherwise sweeps the harbor
    const t = ships[1].body.position, goal = story === 'idle' ? q.set(t.x, .7, t.z) : q.set(Math.sin(time * .35) * 7, .2, 1.5 + Math.cos(time * .35) * 2); aim.lerp(goal, 1 - Math.exp(-1.8 * dt)); beam.lookAt(aim); ray.material.opacity = .2 + (story === 'idle' ? .16 : 0); flare.quaternion.copy(camera.quaternion); flare.scale.setScalar(.9 + .1 * Math.sin(time * 2))
    const show = phone.userData.s = near(phone.userData.s, story === 'phone' ? 1 : 0, 6, dt); phone.visible = show > .01; phone.scale.setScalar(Math.max(.001, show)); phone.position.y = 1.0 + Math.sin(time * 1.1) * .02 * hush; phone.rotation.y = -.12 + (story === 'phone' && fixed ? Math.sin(smooth(0, 1, heal) * Math.PI) * .5 : 0); shine.intensity = show * heal * 2.2
    const flow = story === 'phone' ? smooth(.05, .3, heal) : 0; motes.visible = flow > .01
    for (let k = 0; k < MOTES && flow > .01; k++) { const u = calm ? k / MOTES : (k / MOTES + time * .3) % 1, v = 1 - u; dummy.position.set(-4, 1.46, -.95).multiplyScalar(v * v).addScaledVector(p.set(-3.2, 3.1, .6), 2 * v * u).addScaledVector(p.set(-2.1, 1.3, 1.98), u * u); dummy.quaternion.copy(camera.quaternion); dummy.scale.setScalar(Math.max(.001, flow * smooth(0, .1, u) * smooth(1, .92, u))); dummy.updateMatrix(); motes.setMatrixAt(k, dummy.matrix) } motes.instanceMatrix.needsUpdate = true
  }
  function shoot(dt) {
    const to = shot()
    if (fly) { fly.t = Math.min(1, fly.t + dt / 1.7); const e = fly.t < .5 ? 4 * fly.t ** 3 : 1 - (2 - 2 * fly.t) ** 3 / 2; cam = to.map((v, i) => mix(fly.from[i], v, e)); if (fly.t === 1) fly = null } else cam = [...to]
    lean.x = near(lean.x, look.x, 3, dt); lean.y = near(lean.y, look.y, 3, dt); const drift = Math.sin(time * .25) * .12 * hush
    // Step back when the picture is narrower than the one the shot was made for, so nothing is cut off
    const back = Math.max(1, (tall() ? .54 : 1.45) / aspect), [x, y, z, tx, ty, tz] = cam
    camera.position.set(tx + (x - tx) * back + lean.x * .45 + drift, ty + (y - ty) * back - lean.y * .2, tz + (z - tz) * back); camera.lookAt(tx, ty, tz)
  }
  function render() {
    renderer.clear(); world.scale.y = -1; sea.visible = false; renderer.render(scene, camera); renderer.clearDepth()
    world.scale.y = 1; sea.visible = true; renderer.render(scene, camera)
  }
  const tick = dt => { time += dt; heal = fixed ? Math.min(1, heal + dt / 1.7) : near(heal, 0, 8, dt); shoot(dt); pose(dt) }
  return {
    // Prepare the graphics in the background: Safari freezes for seconds when it has to do this while drawing.
    // Pictures then go to the graphics chip one at a time, so no single frame waits for all of them
    async ready() { await renderer.compileAsync(scene, camera); for (const m of drawings) if (m.version) { await new Promise(f => setTimeout(f)); renderer.initTexture(m) } },
    step(dt) { tick(dt); render() },
    /** No motion wanted: run the scene ahead unseen, then draw one still picture. */
    still() { fly = null; for (let i = 0; i < 150; i++) tick(.03); shoot(9); render() },
    show(k) { fly = { from: [...cam], t: 0 }; if (k === 'restart') away = Math.max(away, .98); story = k; fixed = false; heal = 0; qr.draw(false) },
    fix() { fixed = true; if (story === 'phone') qr.draw(true) },
    point(x, y) { look = { x, y } },
    size(w, h) { aspect = w / h; renderer.setPixelRatio(Math.min(sharpness, 2, Math.sqrt(4e6 / (w * h)))); renderer.setSize(w, h, false); camera.aspect = aspect; camera.setViewOffset(w, h, 0, 172 - h * .37, w, h) /* boards end just above the 172px bar */; shoot(0) },
  }
}

// On its own thread, so preparing and drawing never hold up the page. The page sends [method, ...arguments].
if (threaded) {
  let world, due = 0, waiting = false
  const draw = () => { waiting = false; const dt = Math.min(due, .05); due = 0; world.step(dt) }
  onmessage = async ({ data: [method, ...rest] }) => {
    if (method === 'start') { try { world = createWorld(...rest); await world.ready(); postMessage('ready') } catch (e) { postMessage(String(e.message)) } }
    // Late frames are merged into one, never queued
    else if (method === 'step' && rest[0]) { due += rest[0]; if (!waiting) { waiting = true; requestAnimationFrame(draw) } }
    else world[method](...rest)
  }
  postMessage('loaded')
}
