/* La Ratatouille, a local fictional meal planner for Ark. No network, storage or payment API. */
;(() => {
  'use strict'
  const $ = sel => document.querySelector(sel)
  const $$ = sel => Array.from(document.querySelectorAll(sel))
  const paths = {
    heart: 'M12 21 3.5 12.6C-2 6.2 6 0 12 6.7 18 0 26 6 20.5 12.6Z',
    leaf: 'M4 20 14.5 9.5M5.5 18C1 4.5 13 6 20.5 2.8 22 14 17 22 5.5 18Z',
    clock: 'M22 12A10 10 0 1 1 2 12a10 10 0 0 1 20 0M12 6v6l4 2',
    sort: 'M7 21V3M3 7l4-4 4 4M17 3v18m-4-4 4 4 4-4',
    down: 'M5 9 12 16 19 9',
    right: 'm9 5 7 7-7 7',
    arrow: 'M3 12h17m-7-7 7 7-7 7',
    plus: 'M4 12h16M12 4v16',
    minus: 'M5 12h14',
    close: 'M5 5l14 14M5 19 19 5',
    check: 'm4.5 12.5 5 5 10-11',
    people:
      'M13 8A4 4 0 1 1 5 8a4 4 0 0 1 8 0M2 21v-2a5 5 0 0 1 5-5h4a5 5 0 0 1 5 5v2m1-17a4 4 0 0 1 0 8m1 2a5 5 0 0 1 4 5v2',
    list: 'M9 5h12M9 12h12M9 19h12M2 5l1 1 2-3M2 12l1 1 2-3m-3 9 1 1 2-3',
    basket:
      'M2 9h20l-2 10a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2ZM5 9l5-7m9 7-5-7m-6 11 .5 4m3.5-4v4m4-4-.5 4',
    shield: 'M12 2 3.5 5v6q0 7 8.5 11 8.5-4 8.5-11V5ZM8 12l3 3 5-6'
  }
  const svg = (k, id = '') =>
    `<svg ${id ? 'id="' + id + '"' : ''} class="icon" viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[k]}"/></svg>`
  $$('[data-i]').forEach(el => (el.outerHTML = svg(el.dataset.i, el.id)))
  // Ingredient amounts are per six. Prices are integer cents per diner.
  const dishes = [
    {
      id: 'ratatouille',
      name: 'Provençal Ratatouille',
      short: 'Ratatouille',
      price: 460,
      time: 65,
      veg: true,
      key: 'Spread sweet red pepper sauce in a shallow dish. Tuck thin rounds of aubergine, tomato, yellow squash and courgette into a spiral. Bake until the edges curl, then finish with basil and olive oil.',
      items: [
        ['Aubergines', 2],
        ['Courgettes', 2],
        ['Yellow squash', 1],
        ['Plum tomatoes', 6],
        ['Red peppers', 2],
        ['Garlic cloves', 3],
        ['Fresh basil', 18, 'g'],
        ['Thyme', 6, 'g'],
        ['Olive oil', 40, 'ml']
      ]
    },
    {
      id: 'risotto',
      name: 'Charred Leek & Lemon Risotto',
      short: 'Leek & lemon risotto',
      price: 420,
      time: 40,
      veg: true,
      key: 'Seared leeks, lemon zest and a ladle of warm vegetable stock at a time. Finish with cheese off the heat.',
      items: [
        ['Arborio rice', 480, 'g'],
        ['Leeks', 3],
        ['Lemons', 2],
        ['Vegetable stock', 1500, 'ml'],
        ['Parmesan', 120, 'g'],
        ['Chives', 12, 'g']
      ]
    },
    {
      id: 'chicken',
      name: 'Herb-Roast Chicken Thighs',
      short: 'Herb-roast chicken',
      price: 510,
      time: 50,
      key: 'Fresh thyme and lemon roast alongside skin-on chicken and shallots. Spoon the pan juices over everything at the table.',
      items: [
        ['Chicken thighs', 12],
        ['Lemons', 2],
        ['Shallots', 6],
        ['Thyme', 18, 'g'],
        ['Garlic cloves', 6]
      ]
    },
    {
      id: 'burrata',
      name: 'Blistered Tomato & Burrata',
      short: 'Tomato & burrata',
      price: 340,
      time: 15,
      veg: true,
      key: 'Let the hot tomatoes burst over cool burrata. Tear the basil by hand and finish with the juices from the pan.',
      items: [
        ['Cherry tomatoes', 900, 'g'],
        ['Burrata with microbial rennet', 3],
        ['Fresh basil', 30, 'g'],
        ['Olive oil', 45, 'ml']
      ]
    },
    {
      id: 'salmon',
      name: 'Miso-Glazed Salmon',
      short: 'Miso salmon',
      price: 860,
      time: 20,
      key: 'A white miso glaze caramelises under the grill. A squeeze of lime and crisp ribbons of cucumber cut through the richness.',
      items: [
        ['Salmon fillets', 6],
        ['White miso', 90, 'g'],
        ['Cucumbers', 2],
        ['Limes', 3],
        ['Sesame seeds', 18, 'g'],
        ['Spring onions', 3]
      ]
    },
    {
      id: 'peach',
      name: 'Grilled Peach & Fennel',
      short: 'Peach & fennel',
      price: 310,
      time: 20,
      veg: true,
      key: 'Char ripe peaches just enough to mark them. Toss with paper-thin fennel, crushed pistachios and plenty of mint.',
      items: [
        ['Yellow peaches', 6],
        ['Fennel bulbs', 2],
        ['Pistachios', 60, 'g'],
        ['Mint', 18, 'g']
      ]
    },
    {
      id: 'shortrib',
      name: 'Slow-Braised Short Rib',
      short: 'Braised short rib',
      price: 980,
      time: 210,
      key: 'Red wine and shallots reduce to a glossy sauce. Serve the slow-braised beef over parsnip purée with gremolata.',
      items: [
        ['Bone-in beef short ribs', 2400, 'g'],
        ['Parsnips', 900, 'g'],
        ['Shallots', 6],
        ['Red wine', 450, 'ml'],
        ['Parsley', 20, 'g'],
        ['Lemons', 1]
      ]
    },
    {
      id: 'pannacotta',
      name: 'Burnt Honey Panna Cotta',
      short: 'Honey panna cotta',
      price: 290,
      time: 25,
      veg: true,
      key: 'Silky cream, set with agar and topped with amber honey, almonds and a ripe fig. Allow another four hours to chill.',
      items: [
        ['Cream', 750, 'ml'],
        ['Honey', 150, 'g'],
        ['Agar powder', 4, 'g'],
        ['Figs', 3],
        ['Flaked almonds', 45, 'g']
      ]
    }
  ]
  const slots = [
    ['fri-evening', 'Friday', '5–7 pm', 400],
    ['sat-morning', 'Saturday', '9–11 am', 300],
    ['sat-evening', 'Saturday', '5–7 pm', 300],
    ['sun-morning', 'Sunday', '9–11 am', 500]
  ].map(([id, day, time, cost]) => ({ id, day, time, cost }))
  const menu = new Set(),
    saved = new Set(),
    budget = 8000
  let count = 2,
    delivery = null,
    swapped = false,
    view = 'all',
    filter = 'all'
  const cash = cents => '$' + (cents / 100).toFixed(2)
  const image = id => '/demo/img/supper-' + id + '.jpg?v=paris01'
  $('#paris').src = image('paris')
  const label = (el, text) => el.setAttribute('aria-label', text)
  const pressed = (el, on) => el.setAttribute('aria-pressed', String(on))
  const picks = () => dishes.filter(d => menu.has(d.id))
  const fee = () => (delivery ? delivery.cost : 0)
  const sum = () => picks().reduce((s, d) => s + d.price * count, 0)
  const duration = d => d.time + (d.id === 'pannacotta' ? 240 : 0)
  const timeText = d =>
    d.id === 'pannacotta'
      ? '25 min + chill'
      : d.time >= 90
        ? d.time / 60 + ' hr'
        : d.time + ' min'
  const meta = d =>
    `<div class="meta">${svg('clock')} ${timeText(d)}${d.veg ? `<span class="diet">${svg('leaf')}${d.id === 'risotto' && !swapped ? 'Veg option' : 'Vegetarian'}</span>` : ''}</div>`
  const status = text => ($('#status').textContent = text)
  const dialog = $('#dialog')
  const open = content => {
    $('#modal-body').innerHTML = content
    if (!dialog.open) dialog.showModal()
    dialog.scrollTop = 0
  }
  $('.close').onclick = () => dialog.close()
  dialog.addEventListener('click', e => {
    if (e.target === dialog) dialog.close()
  })
  function ingredientList(selection) {
    const amounts = new Map()
    for (const dish of selection)
      for (const [ingredient, qty, unit = ''] of dish.items) {
        const name =
          ingredient === 'Parmesan' && swapped
            ? 'Vegetarian hard cheese'
            : ingredient
        const previous = amounts.get(name)?.qty || 0
        amounts.set(name, { qty: previous + qty, unit })
      }
    return (
      '<ul>' +
      Array.from(amounts, ([name, { qty, unit }]) => {
        const value = (qty * count) / 6
        const n = unit
          ? value < 5
            ? +value.toFixed(2)
            : Math.round(value)
          : Math.ceil(value)
        return `<li>${name}<span>${n} ${unit}</span></li>`
      }).join('') +
      '</ul>'
    )
  }
  function showDish(d) {
    open(`<img class="hero-image" alt="${d.name}" src="${image(d.id)}">
      <div class="inside">${meta(d)}<h2 id="modal-title">${d.name}</h2><p>${d.key}</p>
      ${d.id === 'risotto' && !swapped ? '<p class="receipt-note">For a vegetarian dish, swap Parmesan in your menu.</p>' : ''}
      <h3>Ingredients for ${count}</h3>${ingredientList([d])}
      <button class="pill" id="change-dish">${menu.has(d.id) ? 'Remove from menu' : 'Add to menu'} · ${cash(count * d.price)}</button></div>`)
    $('#change-dish').onclick = () => {
      toggleDish(d)
      dialog.close()
    }
  }
  function showList() {
    open(
      `<div class="inside"><h2 id="modal-title">Shopping list</h2><p>${count} servings of each dish · ${cash(sum())}</p>${ingredientList(picks())}<button class="pill" id="return">Back to menu</button></div>`
    )
    $('#return').onclick = () => dialog.close()
  }
  $('#shopping').onclick = showList
  $('#guide').onclick = () =>
    open(`<div class="inside"><h2 id="modal-title">How it works</h2>
    <h3>Choose your dishes</h3><p>Set the number of guests and add dishes with +. Prices are per guest. Open a dish for its ingredients or save it with the heart for this visit.</p>
    <h3>Make it yours</h3><p>Swap the Parmesan in the risotto for a vegetarian cheese. Pick a delivery time and see how much of the $80 budget is left.</p>
    <h3>Review together</h3><p>La Ratatouille is a fictional kitchen for Ark’s agent demo. You can review a sample order here. Nothing is bought or delivered.</p></div>`)
  function createDishes() {
    $('#recipes').innerHTML = dishes
      .map(
        (d, i) => `<article id="recipe-${d.id}">
      <div class="photo"><img src="${image(d.id)}" alt="${d.name}" decoding="async" loading="${i < 4 ? 'eager' : 'lazy'}">${d.id === 'ratatouille' ? '<span class="special">Chef’s pick</span>' : ''}</div>
      <button class="save round" id="save-${d.id}" aria-label="Save ${d.name}">${svg('heart')}</button>
      ${meta(d)}
      <h3><button id="read-${d.id}">${d.name}</button></h3>
      <div class="row"><div class="price">${cash(d.price)} <small>/ serving</small></div>
      <button class="add" id="add-${d.id}" aria-label="Add ${d.name}">${svg('plus')}</button></div></article>`
      )
      .join('')
    dishes.forEach(d => {
      $('#read-' + d.id).onclick = () => showDish(d)
      $('#add-' + d.id).onclick = () => toggleDish(d)
      $('#save-' + d.id).onclick = () => {
        if (saved.has(d.id)) saved.delete(d.id)
        else saved.add(d.id)
        refreshGallery()
        status((saved.has(d.id) ? 'Saved ' : 'Unsaved ') + d.name)
      }
    })
    $('#slots').innerHTML = slots
      .map(
        s => `<label class="slot">
      <input type="radio" name="slot" id="slot-${s.id}" aria-label="${s.day} ${s.time} delivery, ${cash(s.cost)}">
      <b>${s.day}</b><span>${s.time} · $${s.cost / 100}</span></label>`
      )
      .join('')
    slots.forEach(
      s =>
        ($('#slot-' + s.id).onchange = () => {
          delivery = s
          renderMenu()
        })
    )
  }
  function refreshGallery() {
    let shown = 0
    const justSaved = view === 'saved'
    $('#heading').innerHTML = justSaved
      ? 'Saved <em>dishes</em>'
      : 'A table in <em>Paris</em>'
    $('#invitation').innerHTML = justSaved
      ? 'A collection of favourites<br>for this visit.'
      : 'Choose your dishes.<br>We’ll bring the ingredients.'
    $('#save-count').textContent = saved.size ? '(' + saved.size + ')' : ''
    pressed($('#all-tab'), !justSaved)
    pressed($('#saved-tab'), justSaved)
    $$('[data-filter]').forEach(el => pressed(el, el.dataset.filter === filter))
    const sort = $('#sort')
    $('#sort-label').textContent = sort.selectedOptions[0].textContent
    const ordered = dishes.slice()
    if (sort.value === 'price') ordered.sort((a, b) => a.price - b.price)
    if (sort.value === 'time') ordered.sort((a, b) => duration(a) - duration(b))
    for (const [index, dish] of ordered.entries()) {
      const { id, name } = dish
      const card = $('#recipe-' + id),
        save = $('#save-' + id)
      card.hidden =
        (justSaved && !saved.has(id)) ||
        (filter === 'veg' && !dish.veg) ||
        (filter === 'fast' && duration(dish) >= 30)
      if (!card.hidden) shown++
      const parent = $('#recipes')
      if (parent.children[index] !== card)
        parent.insertBefore(card, parent.children[index])
      pressed(save, saved.has(id))
      label(save, (saved.has(id) ? 'Unsave ' : 'Save ') + name)
    }
    $('#no-dishes').hidden = shown > 0
    $('#no-dishes h2').textContent = saved.size
      ? 'No matches'
      : 'Save a dish for later'
    $('#no-dishes p').textContent = saved.size
      ? 'Try a different filter.'
      : 'The heart on each dish keeps it here for this visit.'
  }
  function browse(next = 'all') {
    view = next
    filter = 'all'
    $('#sort').value = 'featured'
    refreshGallery()
  }
  $('#all-tab').onclick = () => browse()
  $('#home').onclick = () => {
    browse()
    top()
  }
  $('#show-all').onclick = () => browse()
  $('#saved-tab').onclick = () => browse('saved')
  $('#sort').onchange = refreshGallery
  $$('[data-filter]').forEach(
    el =>
      (el.onclick = () => {
        filter = el.dataset.filter
        refreshGallery()
      })
  )
  function toggleDish(d) {
    if (menu.has(d.id)) {
      menu.delete(d.id)
      if (d.id === 'risotto') swapped = false
    } else {
      menu.add(d.id)
      if (d.id === 'risotto' && filter === 'veg') swapped = true
    }
    if (!menu.size) clearSlot()
    renderMenu()
    status(
      (menu.has(d.id) ? 'Added ' : 'Removed ') +
        d.name +
        '. Total ' +
        cash(sum() + fee())
    )
  }
  function clearSlot() {
    delivery = null
    $$('input[name=slot]').forEach(el => (el.checked = false))
  }
  function clearMenu() {
    menu.clear()
    swapped = false
    clearSlot()
    renderMenu()
  }
  $('#clear').onclick = clearMenu
  $('#swap-parmesan').onclick = () => {
    swapped = !swapped
    renderMenu()
    status($('#cheese').textContent + ' selected. Price unchanged.')
  }
  function guests(n, settle = true) {
    count = Math.min(20, Math.max(1, Math.floor(Number(n)) || 1))
    if (settle) $('#guests').value = String(count)
    renderMenu()
  }
  $('#guests').oninput = e => guests(e.target.value, false)
  $('#guests').onchange = e => guests(e.target.value)
  $('#guests').onblur = () => guests(count)
  $('#minus').onclick = () => guests(count - 1)
  $('#plus').onclick = () => guests(count + 1)
  function renderMenu() {
    const selection = picks()
    const full = !!menu.size,
      sub = sum(),
      total = sub + fee()
    $('#minus').disabled = count === 1
    $('#plus').disabled = count === 20
    $('.empty').hidden = full
    $('#bag').toggleAttribute('hidden', full)
    $('#clear').hidden = $('#shopping').hidden = !full
    for (const d of dishes) {
      const active = menu.has(d.id)
      const card = $('#recipe-' + d.id),
        add = $('#add-' + d.id)
      card.classList.toggle('chosen', active)
      if (add.getAttribute('aria-pressed') !== String(active)) {
        pressed(add, active)
        label(add, (active ? 'Remove ' : 'Add ') + d.name)
        add.innerHTML = svg(active ? 'check' : 'plus')
      }
      if (d.id === 'risotto') card.querySelector('.meta').outerHTML = meta(d)
    }
    $('#lines').innerHTML = selection
      .map(
        d =>
          `<div class="item"><img src="${image(d.id)}" alt=""><span>${d.short}</span><small>${cash(d.price * count)}</small><button aria-label="Remove ${d.name} from basket">${svg('close')}</button></div>`
      )
      .join('')
    $$('#lines button').forEach(
      (b, i) => (b.onclick = () => toggleDish(selection[i]))
    )
    $('#ingredient-parmesan').hidden = !menu.has('risotto')
    $('#ingredient-parmesan').classList.toggle('swapped', swapped)
    $('#cheese').textContent = swapped ? 'Vegetarian hard cheese' : 'Parmesan'
    $('#reason').textContent = swapped
      ? 'Replaces Parmesan · No extra cost'
      : 'Swap for a vegetarian option'
    $('#swap-parmesan').textContent = swapped ? 'Undo' : 'Swap'
    label(
      $('#swap-parmesan'),
      swapped ? 'Undo cheese swap' : 'Swap Parmesan for vegetarian hard cheese'
    )
    $$('.slot input').forEach(el => {
      const slot = slots.find(s => 'slot-' + s.id === el.id)
      label(
        el,
        (el.checked ? 'Selected ' : '') +
          slot.day +
          ' ' +
          slot.time +
          ' delivery, ' +
          cash(slot.cost)
      )
    })
    $('#portion').textContent = full
      ? 'Ingredients for ' + count
      : 'Ingredients'
    $('#subtotal').textContent = cash(sub)
    $('#delivery').textContent = delivery ? cash(fee()) : '—'
    $('#total').textContent = cash(total)
    $('.amounts').classList.toggle('over', total > budget)
    $('#budget-note').textContent =
      total > budget
        ? cash(total - budget) + ' over budget'
        : cash(budget - total) + ' left'
    $('.meter span').style.width = Math.min(100, (total / budget) * 100) + '%'
    $('#place-order').disabled = !(delivery && full)
    $('#jump span').textContent = full
      ? 'View menu (' + menu.size + ')'
      : 'View menu'
    $('#jump b').textContent = cash(total)
    $('#jump b').hidden = !full
  }
  $('#place-order').onclick = () => {
    if (!menu.size || !delivery) return
    open(`<div class="inside"><h2 id="modal-title">Demo complete</h2><p>No order was placed and no payment was taken.</p>
      <h3>Dinner for ${count}</h3><ul>${picks()
        .map(d => `<li>${d.name}<span>${cash(count * d.price)}</span></li>`)
        .join('')}
      <li>${delivery.day}, ${delivery.time}<span>${cash(fee())}</span></li></ul>
      <p class="receipt-note">Total including delivery · ${cash(sum() + fee())}</p><button class="pill" id="again">Start a new menu</button></div>`)
    $('#again').onclick = () => {
      dialog.close()
      reset()
    }
  }
  // Allow the full receipt to scroll into view in short windows.
  if ('ResizeObserver' in window) {
    const menuEl = $('#menu')
    const fit = () =>
      menuEl.style.setProperty('--paper-height', menuEl.offsetHeight + 'px')
    new ResizeObserver(fit).observe(menuEl)
    fit()
  }
  const top = () => window.scrollTo(0, 0)
  $('#top').onclick = top
  $('#jump').onclick = () => $('#menu').scrollIntoView({ block: 'start' })
  function reset() {
    browse()
    clearMenu()
    guests(2)
    top()
  }
  createDishes()
  refreshGallery()
  renderMenu()
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(
      ([entry]) =>
        document.body.classList.toggle('at-menu', entry.isIntersecting),
      { rootMargin: '0px 0px -65px 0px' }
    ).observe($('#menu'))
  }
})()
