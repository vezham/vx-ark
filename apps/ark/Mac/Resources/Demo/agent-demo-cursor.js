// vx-bot/NOTE: AgentBridge invokes this function in the demo's isolated world. Native tools handle clicks, typing and notes.
// eslint-disable-next-line unused-imports/no-unused-vars -- AgentBridge.swift appends the call when injecting this script.
const moveDemoCursor = async (selector, press) => {
  const target = document.querySelector(selector)
  if (!target) return false
  const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches
  const behavior = reduced ? 'instant' : 'smooth'
  const id = 'ark-demo-pointer'
  let pointer = document.getElementById(id)

  const measure = () => {
    const r = target.getBoundingClientRect()
    const x =
      selector === '#heading'
        ? Math.min(innerWidth - 32, r.right + 4)
        : r.left + r.width / 2
    const y = r.top + r.height / 2
    return {
      x,
      y,
      scroll: scrollY,
      visible:
        r.width > 0 &&
        r.height > 0 &&
        x >= 0 &&
        x < innerWidth &&
        y >= 10 &&
        y < innerHeight - 12
    }
  }
  const reveal = p => {
    // vx-bot/NOTE: A tall sticky receipt can pin its first fields above a short window.
    const sticky =
      p.y < 10 &&
      target.closest('#menu') &&
      getComputedStyle(document.querySelector('#menu')).position === 'sticky'
    scrollTo({
      top: sticky ? 0 : Math.max(0, p.scroll + p.y - innerHeight / 2),
      behavior
    })
  }
  if (reduced) {
    pointer?.remove()
    if (!measure().visible)
      target.scrollIntoView({ block: 'center', inline: 'nearest', behavior })
    const p = measure()
    if (!p.visible) reveal(p)
    return measure().visible
  }

  // vx-bot/NOTE: Translate the outer layer so scaling the SVG keeps the pointer tip fixed.
  const place = (x, y) => {
    pointer.style.transform =
      'translate3d(' + (x - 2) + 'px,' + (y - 2) + 'px,0)'
  }
  if (!pointer) {
    pointer = document.createElement('div')
    pointer.id = id
    pointer.setAttribute('aria-hidden', 'true')
    pointer.style.cssText =
      'position:fixed;left:0;top:0;z-index:2147483647;pointer-events:none;line-height:0;will-change:transform;filter:drop-shadow(0 2px 3px #21120344)'
    pointer.innerHTML =
      '<svg width="29" height="33" viewBox="0 0 29 33" style="display:block;transform-box:view-box;transform-origin:2px 2px" aria-hidden="true"><path d="m1.7 2.6 4 25q.4 3.4 2.7 1l6-8.5 10.8-1.4q3.2-.4.9-2.4L4.1 1.1q-2.4-1.6-2.4 1.5Z" fill="#f8bd38" stroke="#211f1d" stroke-width="1.65"/></svg>'
    const start = measure()
    place(start.x, start.y)
    document.documentElement.appendChild(pointer)
  }
  clearTimeout(window.__arkDemoHide)
  const box = pointer.getBoundingClientRect()
  let x = box.left + 2,
    y = box.top + 2
  if (!measure().visible)
    target.scrollIntoView({ block: 'center', inline: 'nearest', behavior })

  return new Promise(resolve => {
    let frame, previous, flight, stillSince, landedAt
    const finish = ready => {
      cancelAnimationFrame(frame)
      clearTimeout(timeout)
      if (!ready) pointer.remove()
      else {
        if (press)
          pointer.firstElementChild.animate(
            [
              { transform: 'scale(1)' },
              { transform: 'scale(.87)', offset: 0.4 },
              { transform: 'scale(1)' }
            ],
            { duration: 210, easing: 'ease-in-out' }
          )
        window.__arkDemoHide = setTimeout(() => pointer.remove(), 3600)
      }
      resolve(ready)
    }
    // vx-bot/NOTE: Hidden web views can stop delivering frames. Cancel the pending click on timeout.
    const timeout = setTimeout(() => finish(false), 6000)
    const tick = now => {
      if (!target.isConnected || !pointer.isConnected) return finish(false)
      const p = measure()
      if (
        !previous ||
        Math.hypot(p.x - previous.x, p.y - previous.y) > 0.25 ||
        Math.abs(p.scroll - previous.scroll) > 0.25
      ) {
        previous = p
        stillSince = now
        landedAt = null
      }
      // vx-bot/NOTE: Wait for scrolling to settle and correct any later layout shift after the current stroke.
      if (flight) {
        const f = flight
        const t = Math.min(1, (now - f.start) / f.duration)
        const k = t * t * t * (10 + t * (-15 + 6 * t))
        const bow = 4 * k * (1 - k) * f.bend
        x = f.x + f.dx * k + f.dy * bow
        y = f.y + f.dy * k - f.dx * bow
        place(x, y)
        if (t === 1) flight = null
      } else if (!p.visible) {
        landedAt = null
        if (now - stillSince >= 180) {
          reveal(p)
          stillSince = now
        }
      } else if (Math.hypot(p.x - x, p.y - y) > 0.5) {
        landedAt = null
        if (now - stillSince >= 70) {
          const dx = p.x - x,
            dy = p.y - y,
            distance = Math.hypot(dx, dy)
          flight = {
            x,
            y,
            dx,
            dy,
            start: now,
            bend: Math.min(0.046, 26 / distance) * (dx < 0 ? -1 : 1),
            duration: Math.min(725, 145 + 17 * Math.sqrt(distance))
          }
        }
      } else {
        landedAt ??= now
        if (now - landedAt >= 170) return finish(true)
      }
      frame = requestAnimationFrame(tick)
    }
    frame = requestAnimationFrame(tick)
  })
}
