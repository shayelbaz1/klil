import {
  BoxGeometry, CircleGeometry, BufferGeometry, CanvasTexture, Color, DirectionalLight, Float32BufferAttribute, Group, HemisphereLight, MathUtils, Mesh,
  MeshBasicMaterial, MeshStandardMaterial, PCFShadowMap, PerspectiveCamera, PlaneGeometry, Quaternion, Euler, Scene, ShadowMaterial,
  SRGBColorSpace, Vector3, WebGLRenderer,
} from 'three'

const W = 3.5, D = 2.35            // laptop footprint
const SHUT = 0.13, OPEN = 1.88     // lid angle in radians: squashed under the pile, and free

const en = document.documentElement.lang === 'en', side = document.documentElement.dir === 'rtl' ? 1 : -1      // the scene sits opposite the text
const face = '"Noto Sans Variable", "Noto Sans Hebrew Variable"'
const names: Record<string, string> = { 'וידאו': 'Video', 'דפדפן': 'Browser', 'עיצוב': 'Design', "צ'אט": 'Chat', 'משחק': 'Game', 'מוזיקה': 'Music' }

export type Stage = 'hero' | 'story' | 'see' | 'mark' | 'free' | 'status' | 'health' | 'final'

/** Slab with rounded plan corners and soft edges, cut into strips along x so it can bow under load. */
function slab(w: number, h: number, d: number, R: number, e: number) {
  const pos: number[] = [], idx: number[] = [], xs: number[] = []
  for (let i = 0; i <= 10; i++) xs.push(-w / 2 + R * (1 - Math.cos((i / 10) * Math.PI / 2)))
  for (let i = 1; i < 30; i++) xs.push(-w / 2 + R + (w - 2 * R) * i / 30)
  for (let i = 10; i >= 0; i--) xs.push(w / 2 - R * (1 - Math.cos((i / 10) * Math.PI / 2)))
  const ring: [number, number][] = []       // one cross-section: signs and corner offsets
  for (const [sz, sy, a0] of [[1, 1, 0], [-1, 1, 1], [-1, -1, 2], [1, -1, 3]] as const)
    for (let k = 0; k <= 4; k++) { const a = (a0 + k / 4) * Math.PI / 2; ring.push([sz * 1e3 + Math.cos(a) * e, sy * 1e3 + Math.sin(a) * e]) }
  const n = ring.length
  for (const x of xs) {
    const over = Math.max(0, Math.abs(x) - (w / 2 - R)), half = d / 2 - R + Math.sqrt(Math.max(0, R * R - over * over))
    for (const [z, y] of ring) {
      const sz = Math.sign(z), sy = Math.sign(y)
      pos.push(x, sy * (h / 2 - e) + (y - sy * 1e3), sz * (half - e) + (z - sz * 1e3))
    }
  }
  for (let i = 0; i < xs.length - 1; i++) for (let k = 0; k < n; k++) {
    const a = i * n + k, b = i * n + (k + 1) % n
    idx.push(a, a + n, b, b, a + n, b + n)
  }
  for (const end of [0, xs.length - 1]) for (let k = 1; k < n - 1; k++) {
    const o = end * n
    end ? idx.push(o, o + k + 1, o + k) : idx.push(o, o + k, o + k + 1)
  }
  const g = new BufferGeometry()
  g.setAttribute('position', new Float32BufferAttribute(pos, 3)); g.setIndex(idx); g.computeVertexNormals()
  return g
}

/** Box with evenly rounded edges. */
function block(w: number, h: number, d: number, r = 0.11) {
  const g = new BoxGeometry(w, h, d, 14, 14, 14), p = g.attributes.position, n = g.attributes.normal
  const half = new Vector3(w, h, d).multiplyScalar(.5), v = new Vector3(), c = new Vector3()
  for (let i = 0; i < p.count; i++) {
    v.fromBufferAttribute(p, i)
    for (const k of ['x', 'y', 'z'] as const) {      // crowd the grid lines into the rounded zone
      const t = v[k] / half[k], a = Math.abs(t)
      v[k] = Math.sign(t) * (a < 3 / 7 - 1e-6 ? a / (3 / 7) * (half[k] - r) : half[k] - r + (a - 3 / 7) / (4 / 7) * r)
    }
    c.copy(v).clamp(half.clone().multiplyScalar(-1).addScalar(r), half.clone().subScalar(r))
    v.sub(c).normalize()
    n.setXYZ(i, v.x, v.y, v.z); v.multiplyScalar(r).add(c); p.setXYZ(i, v.x, v.y, v.z)
  }
  return g
}

function tick() {
  const c = document.createElement('canvas'); c.width = c.height = 128
  const x = c.getContext('2d')!
  x.fillStyle = '#29ccb3'; x.fillRect(0, 0, 128, 128)
  x.strokeStyle = '#0b2a35'; x.lineWidth = 15; x.lineCap = x.lineJoin = 'round'
  x.beginPath(); x.moveTo(36, 66); x.lineTo(56, 86); x.lineTo(92, 44); x.stroke()
  const t = new CanvasTexture(c); t.colorSpace = SRGBColorSpace
  return t
}

function label(text: string, aspect: number) {
  const c = document.createElement('canvas'); c.width = 512; c.height = Math.round(512 / aspect)
  const x = c.getContext('2d')!
  x.fillStyle = '#fff'; x.textAlign = 'center'; x.textBaseline = 'middle'; x.direction = en ? 'ltr' : 'rtl'
  let size = 170
  do { x.font = `800 ${size -= 4}px ${face}` } while (x.measureText(text).width > 400)
  x.fillText(text, 256, c.height / 2)
  const t = new CanvasTexture(c); t.colorSpace = SRGBColorSpace; t.anisotropy = 8
  return t
}

// Abstract apps, no real logos. at/turn: resting on the lid. air: where it drifts once released.
const blocks = [
  { text: 'וידאו',  size: [1.55, .92, 1.35], at: [-.78, 0, 1.12],     turn: [0, .05, 0],      air: [-2.55, 2.5, -.5],  spin: [.18, .4, -.14] },
  { text: 'דפדפן',  size: [1.42, 1.08, 1.4], at: [.88, 0, 1.08],      turn: [0, -.07, 0],     air: [3.0, 3.0, -.7],   spin: [.12, -.38, .13] },
  { text: 'עיצוב',  size: [1.35, .8, 1.15],  at: [-.02, 1.02, 1.1],   turn: [0, .16, .1],     air: [-1.25, 4.0, -.8],  spin: [-.12, .3, .16] },
  { text: "צ'אט",   size: [.72, .62, .72],   at: [1.22, 1.08, 1.2],   turn: [0, -.3, 0],      air: [3.0, 1.0, .7],   spin: [.2, -.5, -.2] },
  { text: 'משחק',   size: [.6, .54, .6],     at: [-1.2, .92, 1.25],   turn: [0, .35, 0],      air: [-2.7, .95, 1.0],   spin: [.1, .5, .22] },
  { text: 'מוזיקה', size: [1.0, .7, .9],     at: [-.12, 1.86, 1.08],  turn: [0, -.2, .1],     air: [.75, 4.35, -.9],   spin: [-.16, -.26, -.1] },
  { text: '',       size: [.46, .42, .46],   at: [-.1, 2.58, 1.05],   turn: [0, .5, .1],      air: [2.05, 4.45, -.4],    spin: [.4, .7, .2] },
] as const

const dark = ['#0a3a4a', '#066a74', '#0b4a86', '#0a7f80', '#123a6e', '#0b5f94', '#07555c'].map(c => new Color(c))
const pale = ['#6fe3d1', '#9fd2fb', '#a6f0e2', '#7fc0fa', '#c2f6ec', '#5fdcc8', '#bfe0ff'].map(c => new Color(c))
const base = dark.map(c => c.clone())
const hot = new Color('#c4481c')
const labelDark = new Color('#ffffff'), labelPale = new Color('#0b2a35')

/** Damped spring; under 1 damping it overshoots, which is what makes the release feel springy. */
class Spring {
  v = 0
  constructor(public x: number, public to = x, public k = 60, public damp = .6) {}
  step(dt: number) { this.v += ((this.to - this.x) * this.k - this.v * 2 * this.damp * Math.sqrt(this.k)) * dt; this.x += this.v * dt }
  get resting() { return Math.abs(this.v) < 1e-3 && Math.abs(this.to - this.x) < 1e-3 }
}

export async function createScene(canvas: HTMLCanvasElement, opts: { still: boolean; onProgress(p: number): void }) {
  await Promise.all([300, 800].map(w => document.fonts.load(`${w} 40px ${face}`, en ? 'Klil' : 'קליל')))
  const small = innerWidth <= 820
  const renderer = new WebGLRenderer({ canvas, antialias: true, alpha: true, powerPreference: 'low-power' })
  renderer.shadowMap.enabled = true; renderer.shadowMap.type = PCFShadowMap

  const scene = new Scene(), camera = new PerspectiveCamera(30, 1, .1, 60)
  const world = new Group(); scene.add(world)
  scene.add(new HemisphereLight('#ffffff', '#a9c6cc', 2.1))
  const sun = new DirectionalLight('#fff7ea', 2.6)
  sun.position.set(-4, 9, 6); sun.castShadow = true; sun.shadow.mapSize.setScalar(small ? 512 : 1024); sun.shadow.radius = 6
  Object.assign(sun.shadow.camera, { left: -6, right: 6, top: 6, bottom: -6, near: 1, far: 22 }); sun.shadow.bias = -.0006; sun.shadow.normalBias = .03
  scene.add(sun)
  const ground = new Mesh(new PlaneGeometry(40, 40), new ShadowMaterial({ color: '#0b2a35', opacity: .22 }))
  ground.rotation.x = -Math.PI / 2; ground.receiveShadow = true; scene.add(ground)

  // Laptop. Everything bowing shares one uniform.
  const bow = { value: 0 }
  const bend = <M extends MeshStandardMaterial | MeshBasicMaterial>(m: M) => {
    m.onBeforeCompile = s => {
      s.uniforms.bow = bow
      s.vertexShader = 'uniform float bow;\n' + s.vertexShader.replace('#include <begin_vertex>', `#include <begin_vertex>\ntransformed.${'BOW' in m.userData ? 'z -=' : 'y +='} bow * position.x * position.x;`)
    }
    return m
  }
  const metal = bend(new MeshStandardMaterial({ color: '#bccace', roughness: .5, metalness: .1 }))
  const mk = (g: BufferGeometry, m: MeshStandardMaterial | MeshBasicMaterial, parent: Group) => {
    const o = new Mesh(g, m); o.castShadow = o.receiveShadow = true; parent.add(o); return o
  }
  const laptop = new Group(); world.add(laptop)
  mk(slab(W, .15, D, .26, .05), metal, laptop).position.y = .075
  const keys = mk(slab(W * .86, .012, D * .42, .06, .004), bend(new MeshStandardMaterial({ color: '#27434d', roughness: .8 })), laptop)
  keys.position.set(0, .154, -.36); keys.castShadow = false
  const pad = mk(slab(1.15, .008, .62, .07, .003), bend(new MeshStandardMaterial({ color: '#c3cfd3', roughness: .6 })), laptop)
  pad.position.set(0, .152, .66); pad.castShadow = false
  const lid = new Group(); lid.position.set(0, .19, -D / 2); laptop.add(lid)
  mk(slab(W, .075, D, .26, .034), metal, lid).position.z = D / 2

  // Screen: a drawn gauge that goes from overloaded to light. No made-up numbers.
  const sc = document.createElement('canvas'); const fine = small ? 1 : 1.5; sc.width = 1120 * fine; sc.height = 730 * fine
  const ctx = sc.getContext('2d')!, tex = new CanvasTexture(sc); tex.colorSpace = SRGBColorSpace; tex.anisotropy = 8
  const good = new Color('#29ccb3'), bad = new Color('#ff7a4d'), mix = new Color()
  const shots = Object.fromEntries(['status', 'health'].map(n => { const i = new Image(); i.src = `${import.meta.env.BASE_URL}${en ? 'en' : 'he'}-${n}.webp`; i.onload = () => { shown = -1; wake() }; return [n, i] }))
  ctx.scale(fine, fine)
  function drawScreen(p: number) {
    ctx.fillStyle = '#0b2a35'; ctx.fillRect(0, 0, 1120, 730)
    const cx = 560, cy = 400, from = Math.PI * .86, sweep = Math.PI * 1.28, amount = MathUtils.lerp(.95, .22, p)
    const col = '#' + mix.copy(bad).lerp(good, p).getHexString()
    ctx.lineCap = 'round'; ctx.lineWidth = 58
    ctx.strokeStyle = '#1d4552'; ctx.beginPath(); ctx.arc(cx, cy, 235, from, from + sweep); ctx.stroke()
    ctx.strokeStyle = col; ctx.beginPath(); ctx.arc(cx, cy, 235, from, from + sweep * amount); ctx.stroke()
    const a = from + sweep * amount
    ctx.lineWidth = 26; ctx.strokeStyle = '#fff'; ctx.beginPath(); ctx.moveTo(cx, cy); ctx.lineTo(cx + Math.cos(a) * 150, cy + Math.sin(a) * 150); ctx.stroke()
    ctx.fillStyle = '#fff'; ctx.beginPath(); ctx.arc(cx, cy, 32, 0, 7); ctx.fill()
    ctx.textAlign = 'center'; ctx.direction = en ? 'ltr' : 'rtl'; ctx.font = `${p > .5 ? 300 : 800} 104px ${face}`
    ctx.fillText(p > .5 ? (en ? 'Light' : 'קליל') : (en ? 'Loaded' : 'עמוס'), cx, 640)
    const img = shots[view]
    if (popS.x > .01 && img.complete && img.naturalWidth) {      // the real window drops from the menu bar, and scrolls with the page
      const w = innerWidth > 820 ? 720 : 1040, k = w / img.naturalWidth, h = img.naturalHeight * k, room = 730 - 56
      ctx.fillStyle = '#0b2a35'; ctx.globalAlpha = Math.min(1, popS.x) * .85; ctx.fillRect(0, 0, 1120, 730); ctx.globalAlpha = 1
      ctx.save(); ctx.translate(0, (popS.x - 1) * 760)
      ctx.beginPath(); ctx.roundRect(cx - w / 2, 28, w, room, 26); ctx.fillStyle = '#fff'; ctx.fill(); ctx.clip()
      ctx.drawImage(img, cx - w / 2, 28 - Math.max(0, h - room) * pan, w, h)
      ctx.restore()
    }
    tex.needsUpdate = true
  }
  const screenMat = new MeshBasicMaterial({ map: tex, toneMapped: false }); screenMat.userData.BOW = true
  const screen = new Mesh(new PlaneGeometry(W * .93, D * .9, 30, 1), bend(screenMat))
  screen.rotation.x = Math.PI / 2; screen.position.set(0, -.0405, D / 2); lid.add(screen)

  // Blocks. "at" is measured on the squashed lid, from the hinge towards the viewer.
  const tilt = new Quaternion().setFromEuler(new Euler(-SHUT, 0, 0)), hinge = new Vector3(0, .19, -D / 2)
  const tickMat = new MeshBasicMaterial({ map: tick() }), level = [0, 0, 1, 1, 1, 2, 3]
  const items = blocks.map((b, i) => {
    const [w, h, d] = b.size
    const mat = new MeshStandardMaterial({ color: dark[i], roughness: .78 })
    const mesh = new Mesh(block(w, h, d), mat); mesh.castShadow = mesh.receiveShadow = true; world.add(mesh)
    let ink: MeshBasicMaterial | undefined
    if (b.text) {
      ink = new MeshBasicMaterial({ map: label(en ? names[b.text] : b.text, w / h), transparent: true, depthWrite: false })
      const face = new Mesh(new PlaneGeometry(w * .94, h * .94), ink); face.position.z = d / 2 + .004; mesh.add(face)
    }
    const check = new Mesh(new CircleGeometry(.17, 32), tickMat); check.position.set(w / 2 - .1, h / 2 - .08, d / 2 + .03); mesh.add(check)
    const rest = new Vector3(b.at[0], b.at[1] + h / 2 + .045, b.at[2]).applyQuaternion(tilt).add(hinge)
    const restQ = tilt.clone().multiply(new Quaternion().setFromEuler(new Euler(...b.turn)))
    return { mesh, mat, ink, check, mark: new Spring(0, 0, 160, .55), i, rest, restQ, air: new Vector3(...b.air), airQ: new Quaternion().setFromEuler(new Euler(...b.spin)),
      lift: new Spring(0, 0, 26, .62), drop: new Spring(opts.still ? 0 : 1, 0, 70, .8), wait: opts.still ? 0 : .12 * i, goal: 0 }
  })
  const chat = items[3], keepAt = new Vector3(-1.9, .32, 2.15), keepQ = new Quaternion().setFromEuler(new Euler(0, .5, 0))   // not marked, so it stays open: it steps off the lid

  const lidS = new Spring(SHUT, SHUT, 62, .42), bowS = new Spring(opts.still ? .055 : 0, .055, 130, .32), hover = new Spring(0, 0, 28, .55), tone = new Spring(0, 0, 14, 1)
  const zoomS = new Spring(0, 0, 16, 1), spreadS = new Spring(0, 0, 60, .6), hotS = new Spring(0, 0, 30, 1), keepS = new Spring(0, 0, 26, .9), popS = new Spring(0, 0, 40, .85)
  const extras = [zoomS, spreadS, hotS, keepS, popS]
  let stage: Stage = 'hero', view = 'status', pan = 0
  const look = { x: 0, y: 0, tx: 0, ty: 0 }
  let light = false, clock = 0, sinceSet = 99, sinceStage = 0, last = 0, raf = 0, visible = true, shown = -1, popped = 0, landed = 0

  function go(to: Stage, userLight: boolean, at: number) {
    const next = to === 'hero' ? userLight : to !== 'story' && to !== 'see' && to !== 'mark', app = to === 'status' || to === 'health'
    if (app && (at !== pan || to !== view)) { pan = at; view = to; shown = -1 }
    const moved = to !== stage; stage = to
    if (moved) {
      sinceStage = 0
      zoomS.to = popS.to = app ? 1 : 0; keepS.to = app || to === 'free' ? 1 : 0
      spreadS.to = to === 'see' || to === 'mark' ? 1 : 0; hotS.to = to === 'see' ? 1 : 0
      items.forEach(o => { o.mark.to = (to === 'mark' || to === 'free') && o !== chat ? 1 : 0 })
    }
    if (next !== light) {
      light = next; sinceSet = 0
      items.forEach(o => { o.goal = next ? 1 : 0; o.wait = next ? .055 * (items.length - 1 - o.i) : .32 + .1 * o.i })   // top of the pile leaves first
      landed = next ? 0 : items.length
    }
    if (opts.still) { jump(); draw() } else wake()
  }
  function jump() {
    items.forEach(o => { o.lift.x = o.lift.to = o.goal; o.lift.v = 0; o.drop.x = 0 })
    const p = light ? 1 : 0
    lidS.x = light ? OPEN : SHUT; bowS.x = light ? 0 : .055; hover.x = p; tone.x = p
    for (const x of [...extras, ...items.map(o => o.mark)]) { x.x = x.to; x.v = 0 }
  }

  const v = new Vector3(), q = new Quaternion()
  function step(dt: number) {
    clock += dt; sinceSet += dt; sinceStage += dt
    items.forEach(o => {
      if ((o.wait -= dt) <= 0) { o.lift.to = o.goal; o.drop.step(dt) }
      const before = o.lift.x
      o.lift.step(dt)
      if (!light && landed && before > .03 && o.lift.x <= .03) bowS.v += .22 * (blocks[o.i].size[0] / 1.5)      // each landing jolts the laptop
      if (!light && o.lift.x < 0) { o.lift.x = 0; o.lift.v *= -.25 }                                             // land on the lid, not through it
    })
    lidS.to = light && sinceSet > .5 ? OPEN : SHUT
    bowS.to = light && sinceSet > .25 ? 0 : .055
    if (!light && sinceSet < .3) lidS.k = 140; else lidS.k = 62
    hover.to = light && sinceSet > .45 ? 1 : 0; tone.to = light ? 1 : 0
    for (const s of [lidS, bowS, hover, tone, ...extras]) s.step(dt)
    items.forEach(o => { if (o.mark.to === 0 || sinceStage > .09 * o.i) o.mark.step(dt) })
    if (lidS.x < SHUT) { lidS.x = SHUT; lidS.v *= -.2 }
    look.x += (look.tx - look.x) * Math.min(1, dt * 4); look.y += (look.ty - look.y) * Math.min(1, dt * 4)
  }
  function draw() {
    const p = MathUtils.clamp(tone.x, 0, 1)
    for (const o of items) {
      const t = o.lift.x, kept = o === chat ? keepS.x : 0, c = MathUtils.clamp(t * (1 - kept), 0, 1)
      const bob = opts.still ? 0 : c * .09 * Math.sin(clock * 1.1 + o.i * 1.7)
      v.copy(o.air).lerp(keepAt, kept); v.lerpVectors(o.rest, v, t)
      v.y += bob + o.drop.x * 7 + Math.sin(MathUtils.clamp(t, 0, 1) * Math.PI) * (.35 + kept) + spreadS.x * (1 - MathUtils.clamp(t, 0, 1)) * .16 * level[o.i]
      if (kept) { v.x -= zoomS.x * 5 * side; v.y = Math.max(v.y, keepAt.y) } else v.y += zoomS.x * 5       // clear the view for the screen
      o.mesh.position.copy(v); o.mesh.castShadow = zoomS.x < .3
      q.copy(o.airQ).slerp(keepQ, kept); o.mesh.quaternion.copy(o.restQ).slerp(q, MathUtils.clamp(t, 0, 1.15))
      if (!opts.still) o.mesh.rotateY(c * .12 * Math.sin(clock * .7 + o.i))
      o.mat.color.copy(base[o.i]).lerp(hot, o.i < 2 ? hotS.x : 0).lerp(pale[o.i], c); o.ink?.color.copy(labelDark).lerp(labelPale, c)
      o.check.visible = o.mark.x > .01; o.check.scale.setScalar(Math.max(.01, o.mark.x))
    }
    bow.value = bowS.x
    lid.rotation.x = -lidS.x
    laptop.position.y = Math.max(0, hover.x) ** 3 * .3 + (opts.still ? 0 : hover.x * .035 * Math.sin(clock * 1.3))
    world.rotation.set(look.y * .05, MathUtils.lerp(-.36 * side + look.x * .16, -.1 * side + look.x * .05, zoomS.x), 0)
    if (Math.abs(p - shown) > .004 || Math.abs(popS.x - popped) > .002) {
      popped = popS.x; drawScreen(p); opts.onProgress(p); shown = p }
    aim(); renderer.render(scene, camera)
  }

  // Close on the pile while it weighs, then back away to make room for everything that floats.
  let near = 10, far = 10, close = 10
  function aim() {
    const p = hover.x, dist = MathUtils.lerp(near, far, p), y = MathUtils.lerp(1.38, 2.15, p)
    v.set(0, y + dist * .2, dist).lerp(new Vector3(0, 1.5 + close * .1, close - 1.4), zoomS.x); camera.position.copy(v)
    camera.lookAt(0, MathUtils.lerp(y, 1.4, zoomS.x), -1.4 * zoomS.x)
  }

  function resize() {
    const w = canvas.clientWidth, h = canvas.clientHeight
    if (!w || !h) return
    const wide = innerWidth > 820
    renderer.setPixelRatio(Math.min(devicePixelRatio, wide ? 2 : 1.5)); renderer.setSize(w, h, false)
    camera.aspect = w / h
    // Fit the floating ring (about 7.6 wide, 5.4 tall) into the part of the canvas the scene owns.
    const share = wide ? .54 : 1, tan = Math.tan(MathUtils.degToRad(camera.fov / 2))
    far = Math.max(3.05 / tan, 4.25 / (tan * camera.aspect * share))
    close = Math.max(1.6 / tan, 2.3 / (tan * camera.aspect * share))
    near = Math.max(2.35 / tan, 2.35 / (tan * camera.aspect * share))
    if (wide) camera.setViewOffset(w, h, w * .23 * side, 0, w, h); else camera.clearViewOffset()
    camera.updateProjectionMatrix(); draw()
  }

  function frame(now: number) {
    raf = 0
    if (!visible || document.hidden) return
    let dt = Math.min(.05, (now - last) / 1000 || 0); last = now
    while (dt > 0) { step(Math.min(dt, 1 / 120)); dt -= 1 / 120 }
    draw(); raf = requestAnimationFrame(frame)
  }
  function wake() { if (!raf && !opts.still && visible && !document.hidden) { last = performance.now(); raf = requestAnimationFrame(frame) } }

  const night = matchMedia('(prefers-color-scheme: dark)')
  const dim = () => {      // on a dark page the loaded blocks need to be lighter to stand out
    blocks.forEach((_, i) => { base[i].copy(dark[i]); if (night.matches) base[i].lerp(pale[i], .15) })
    ground.material.color.set(night.matches ? '#000000' : '#0b2a35'); ground.material.opacity = night.matches ? .45 : .22
    metal.color.set(night.matches ? '#94a7ad' : '#bccace')
    draw()
  }
  night.addEventListener('change', dim)
  if (opts.still) jump()
  drawScreen(0)
  await renderer.compileAsync(scene, camera)      // compile shaders off the main thread, so scrolling is free meanwhile
  new ResizeObserver(resize).observe(canvas); resize(); dim()
  new IntersectionObserver(([e]) => { visible = e.isIntersecting; wake() }).observe(canvas)
  document.addEventListener('visibilitychange', wake)
  if (!opts.still && matchMedia('(pointer: fine)').matches)
    addEventListener('pointermove', e => { look.tx = e.clientX / innerWidth * 2 - 1; look.ty = e.clientY / innerHeight * 2 - 1 }, { passive: true })
  wake()
  if (import.meta.env.DEV) Object.assign(window, { klilCost: () => { const gl = renderer.getContext(), px = new Uint8Array(4), t = performance.now(); for (let i = 0; i < 30; i++) { step(1 / 60); draw(); gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px) } return { msPerFrame: (performance.now() - t) / 30, triangles: renderer.info.render.triangles, calls: renderer.info.render.calls, size: [canvas.width, canvas.height] } } })
  if (import.meta.env.DEV) (window as any).klilAdvance = (s: number) => { for (let t = 0; t < s; t += 1 / 120) step(1 / 120); draw() }
  return { go }
}
