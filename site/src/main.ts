import './style.css'

import type { Stage }  from './scene'

const canvas = document.querySelector('canvas')!
const holder = document.querySelector('.holder')!, slot = document.querySelector('.slot')!
const button = document.querySelector<HTMLButtonElement>('#free')!
const state = document.querySelector('#state')!
const marks = [...document.querySelectorAll<HTMLElement>('[data-stage]')]
const still = matchMedia('(prefers-reduced-motion: reduce)').matches

const en = document.documentElement.lang === 'en'
const words = en
  ? { free: 'Free up memory', again: 'Start over', up: 'The blocks floated off and the Mac opened. Light.', down: 'The blocks are back and the Mac is loaded again.' }
  : { free: 'פנה זיכרון', again: 'שוב מההתחלה', up: 'הקוביות התרוממו והמחשב נפתח. קליל.', down: 'הקוביות חזרו והמחשב שוב עמוס.' }

let light = false
let scene: { go(stage: Stage, light: boolean, pan: number): void } | undefined
// The headline loses weight together with the laptop: 900 when loaded, 200 when free.
const weigh = (p: number) => document.documentElement.style.setProperty('--weight', String(Math.round(900 - 700 * p)))

/** The section at the reading line decides what the scene shows. */
function follow() {
  const line = innerHeight * (innerWidth > 820 ? .55 : .75)
  const now = marks.findLast(m => m.getBoundingClientRect().top < line) ?? marks[0], box = now.getBoundingClientRect()
  document.body.dataset.now = now.dataset.stage
  const home = now.dataset.stage === 'final' ? slot : holder
  if (scene && canvas.parentElement !== home) home.append(canvas)
  scene?.go(now.dataset.stage as Stage, light, Math.min(1, Math.max(0, (line - box.top) / box.height * 1.5 - .3)))
}
let queued = false
const queue = () => { if (!queued) { queued = true; requestAnimationFrame(() => { queued = false; follow() }) } }
addEventListener('scroll', queue, { passive: true }); addEventListener('resize', queue)

button.addEventListener('click', () => {
  light = !light
  button.textContent = light ? words.again : words.free
  state.textContent = light ? words.up : words.down
  follow()
})

// A phone cannot install a Mac app, so there the main button sends the link instead. (iPads call themselves Macs.)
if (/iPhone|iPad|Android/i.test(navigator.userAgent) || (/Mac/.test(navigator.userAgent) && navigator.maxTouchPoints > 1)) document.body.classList.add('on-phone')
const url = document.querySelector<HTMLLinkElement>('link[rel=canonical]')!.href
document.querySelectorAll<HTMLButtonElement>('.share').forEach(b => b.addEventListener('click', async () => {
  if (navigator.share) {
    try { return await navigator.share({ title: document.title, url }) } catch (e) { if ((e as Error).name === 'AbortError') return }
  }
  try { await navigator.clipboard.writeText(url) } catch { prompt('', url); return }
  const text = b.textContent; b.textContent = state.textContent = b.dataset.done!
  setTimeout(() => { b.textContent = text }, 2500)
}))

// Text and buttons work first; the 3D arrives after them, and the page is complete without it.
requestAnimationFrame(() => setTimeout(async () => {
  try {
    const { createScene } = await import('./scene')
    scene = await createScene(canvas, { still, onProgress: weigh })
    follow()
    canvas.classList.add('ready')
  } catch (e) { console.warn('3D scene unavailable', e); 
    const img = Object.assign(new Image(), { className: 'still', src: `${import.meta.env.BASE_URL}scene-${en ? 'en' : 'he'}.webp`, alt: '' })
    canvas.remove(); slot.append(img.cloneNode()); holder.append(img); document.body.classList.add('no3d') }
}))
