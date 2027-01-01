// Preserve links to sections of the original single-page site.
if (location.pathname === '/') {
  if (location.hash === '#setup') location.replace('/setup')
  if (location.hash === '#editor') location.replace('/preview')
}

const $ = selector => document.querySelector(selector)
function choices(group, update) {
  const buttons = [...group.querySelectorAll('button')]
  for (const [index, button] of buttons.entries()) {
    button.addEventListener('click', () => {
      for (const b of buttons) b.setAttribute('aria-pressed', String(b === button))
      update(index, button.dataset)
    })
  }
  group.hidden = false
  return buttons
}

function demo() {
  const frames = [
    {
      name: 'puffin', source: [2400, 1600], crop: [521, 166, 1634, 1256],
      alt: 'A puffin on a grassy ledge',
      prompt: 'Crop closer. Keep both feet in frame.'
    },
    {
      name: 'rocks', source: [2400, 1828], crop: [612, 186, 1757, 1247],
      alt: 'A sea stack on a black sand beach',
      prompt: 'Crop out the cliff on the left.'
    },
    {
      name: 'light', source: [2400, 1591], crop: [77, 80, 1608, 1050],
      alt: 'A white lighthouse on a coastal cliff',
      prompt: 'Trim the rocks on the right.'
    }
  ]
  let current = 0
  const photo = $('.photo')
  const proof = $('#proof')
  const image = $('.image')
  function fit() {
    if (!proof.naturalWidth || !proof.naturalHeight) return
    // Size the crop guides to the image itself, excluding any letterboxing.
    const ratio = (proof.naturalWidth / proof.naturalHeight) / 1.5
    image.style.width = 100 * Math.min(1, ratio) + '%'
    image.style.height = 100 * Math.min(1, 1 / ratio) + '%'
  }
  proof.addEventListener('load', fit)
  fit()
  function show(index, mode) {
    current = index
    const {name, source: [w, h], crop: [x, y, cw, ch], alt, prompt} = frames[index]
    const src = '/assets/koma-' + name + (mode === 'after' ? '-after.jpg' : '-before.jpg')
    photo.dataset.mode = mode
    if (proof.getAttribute('src') !== src) proof.src = src
    proof.alt = alt + ({before: ', original', crop: ' with a suggested crop', after: ', edited'})[mode]
    $('.outline').style.inset = [y/h, 1-(x+cw)/w, 1-(y+ch)/h, x/w].map(v => 100*v+'%').join(' ')
    $('#prompt').textContent = prompt
    fit()
  }
  choices($('#modes'), (_, data) => show(current, data.mode))
  choices($('.examples'), index => show(index, photo.dataset.mode))
}

function preview() {
  const tools = $('#tools')
  const screenshot = $('#screenshot')
  const descriptions = {
    compare: screenshot.alt,
    ask: 'Ask AI on the first version. “Crop closer to the lighthouse, but keep the bend in the road. Make it a little warmer.”',
    crop: 'A puffin with golden ratio guides and both feet inside the crop.',
    adjust: 'A sea stack at dusk beside a histogram and six light and color controls.',
    grid: 'Twelve North Atlantic photos with the lighthouse and puffin starred.'
  }
  const buttons = choices(tools, (_, {tool}) => {
    const path = '/assets/koma-' + tool + '.jpg?v=1.7.0'
    for (const caption of $('#description').children) caption.hidden = caption.dataset.caption !== tool
    screenshot.alt = descriptions[tool]
    screenshot.src = path
    $('.screen').href = path
    if (location.hash !== '#' + tool) history.replaceState(null, '', '#' + tool)
  })
  // Keep single-letter shortcuts local to the focused screenshot picker.
  tools.addEventListener('keydown', event => {
    if (event.metaKey || event.ctrlKey || event.altKey || event.isComposing) return
    const target = buttons.find(b => b.getAttribute('aria-keyshortcuts') === event.key.toUpperCase())
    if (!target) return
    event.preventDefault()
    target.focus()
    target.click()
  })
  buttons.find(b => '#' + b.dataset.tool === location.hash)?.click()
}

function copyCommand(button) {
  button.hidden = false
  let reset
  button.onclick = async () => {
    clearTimeout(reset)
    try {
      await navigator.clipboard.writeText($('#command').textContent)
      button.textContent = 'Copied'
      $('#status').textContent = 'Command copied.'
    } catch {
      const range = document.createRange()
      range.selectNodeContents($('#command'))
      const selection = window.getSelection()
      selection.removeAllRanges()
      selection.addRange(range)
      button.textContent = '⌘C'
      $('#status').textContent = 'Command selected. Press Command C to copy.'
    }
    reset = setTimeout(() => {
      button.textContent = 'Copy'
      $('#status').textContent = ''
    }, 2500)
  }
}

if ($('#proof')) demo()
if ($('#tools')) preview()
if ($('#copy')) copyCommand($('#copy'))
