#!/usr/bin/env node
// Makes the App Store screenshots and the cover from raw captures: a caption over the real app, in Apple's sizes.
//   scripts/store-art.js RAW_DIR store/screenshots      (needs Playwright)
// RAW_DIR has iphone/, ipad/ (simulator screenshots) and mac/ (from the app's snapshot mode).
const {chromium} = require('playwright')
const {readFileSync, mkdirSync} = require('fs')
const {join, dirname} = require('path')

const [raw, out] = process.argv.slice(2)
if (!out) { console.error('usage: store-art.js RAW_DIR OUT_DIR'); process.exit(1) }

const DARK = {bg: 'radial-gradient(120% 80% at 50% 0%, #34343d, #0a0a0d 70%)', ink: '#fff', soft: '#ffffffa6'}
const YELLOW = {bg: 'linear-gradient(#ffe14d, #ffb800)', ink: '#111114', soft: '#111114b0'}
const RED = {bg: 'radial-gradient(120% 90% at 30% 0%, #ff6a50, #dc2d26 45%, #9a1212)', ink: '#fff', soft: '#ffffffc4'}

const phone = [
    ['1-home', YELLOW, 'Clip your latest<br>recording', 'It’s waiting when you open the app'],
    ['2-cut', DARK, 'Cut out<br>the boring bits', 'Remove as many parts as you like'],
    ['3-crop', RED, 'Crop to<br>what matters', 'Drag the corners, or pick a ratio'],
    ['4-speed', DARK, 'Speed it up,<br>or make a GIF', 'Exact to the frame'],
    ['5-export', YELLOW, 'Back in Photos,<br>ready to share', 'And the original gone, if you want'],
]
const mac = [
    ['full', YELLOW, 'Trim, cut and convert in one window', 'A queue on the left, every setting on the right'],
    ['compact', RED, 'Crop by dragging the edges', 'The compact layout keeps it all beside the video'],
    ['full-dark', DARK, 'Exact to the frame', 'Times, frame numbers or timecodes'],
    ['compact-dark', DARK, 'Your FFmpeg command, live', 'Copy it, or edit it and run your own'],
]
const src = (f) => `data:image/png;base64,${readFileSync(f).toString('base64')}`
const page = (t, body) => `<!doctype html><meta charset="utf8"><style>*{box-sizing:border-box;margin:0}
body{width:100vw;height:100vh;overflow:hidden;background:${t.bg};color:${t.ink};text-align:center;font-family:Inter,"SF Pro Display",sans-serif;display:flex;flex-direction:column;align-items:center}
h1{font-weight:800;letter-spacing:-.035em;line-height:1.02}p{color:${t.soft};font-weight:500;letter-spacing:-.01em}</style>${body}`

;(async () => {
    const browser = await chromium.launch()
    const shoot = async (html, w, h, file) => {
        mkdirSync(dirname(file), {recursive: true})
        const p = await browser.newPage({viewport: {width: w, height: h}})
        await p.setContent(html, {waitUntil: 'load'})
        await p.screenshot({path: file, type: 'jpeg', quality: 93})
        await p.close()
        console.log(file, `${w}x${h}`)
    }
    const device = (t, title, sub, img, o) => page(t, `<div style="height:${o.top}px;display:flex;flex-direction:column;justify-content:center"><h1 style="font-size:${o.h1}px">${title}</h1><p style="font-size:${o.p}px;margin-top:${o.p * .7}px">${sub}</p></div>
<div style="width:${o.w}px;padding:${o.bezel}px;background:#050506;border-radius:${o.r + o.bezel}px;box-shadow:0 0 0 ${o.bezel / 5}px #55555c, 0 ${o.bezel * 3}px ${o.bezel * 9}px #0007"><img src="${img}" style="display:block;width:100%;border-radius:${o.r}px"></div>`)
    await Promise.all([
        ...phone.map(([n, t, a, b]) => shoot(device(t, a, b, src(join(raw, 'iphone', n + '.png')), {top: 660, h1: 142, p: 52, w: 1060, bezel: 24, r: 128}), 1320, 2868, join(out, 'iphone', n + '.jpg'))),
        ...phone.map(([n, t, a, b]) => shoot(device(t, a.replace('<br>', ' '), b, src(join(raw, 'ipad', n + '.png')), {top: 480, h1: 138, p: 54, w: 1660, bezel: 34, r: 46}), 2064, 2752, join(out, 'ipad', n + '.jpg'))),
        ...mac.map(([n, t, a, b], i) => shoot(page(t, `<div style="height:330px;display:flex;flex-direction:column;justify-content:center"><h1 style="font-size:112px">${a}</h1><p style="font-size:46px;margin-top:24px">${b}</p></div>
<img src="${src(join(raw, 'mac', n + '.png'))}" style="display:block;height:1390px;border-radius:34px;box-shadow:0 0 0 1.5px #0005,0 40px 110px #0008">`), 2880, 1800, join(out, 'mac', `${i + 1}-${n}.jpg`))),
    ])
    await browser.close()
})()
