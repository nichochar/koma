const frames = [
  {
    name: 'puffin', source: [2400, 1600], crop: [521, 166, 1634, 1256],
    alt: 'A puffin standing on a grassy ledge above a blue sea',
    note: 'I kept both feet on the ridge and left room in front of the beak.'
  },
  {
    name: 'rocks', source: [2400, 1828], crop: [612, 186, 1757, 1247],
    alt: 'A dark sea stack rising out of the surf on a black sand beach',
    note: 'I trimmed the cliff on the left to let the sea stack stand alone.'
  },
  {
    name: 'light', source: [2400, 1591], crop: [77, 80, 1608, 1050],
    alt: 'A white lighthouse at the edge of a coastal cliff',
    note: 'I cut the rocks on the right so the eye follows the cliff to the lighthouse.'
  }
]
const panels = {
  grid: ['Twelve photos in the Koma window with two starred picks', 'Press G to browse the whole shoot. Filter to Picks, then click a photo to compare it. Escape takes you back to where you were.'],
  compare: ['Koma Compare view with a lighthouse, a crop outline and an agent note', 'Press V to compare every edit with the original. If both framing and color changed, press M to see the same crop on both sides.'],
  crop: ['Puffin with golden ratio crop guides in Koma', 'Drag any edge to refine the crop. Trace a horizon to straighten it, or hold Space to check the camera original.'],
  adjust: ['Sea stack next to a histogram and six tone sliders', 'Lift the shadows or warm up the light. Ask your agent for a subtle correction and tune the same sliders yourself.']
}
const $ = selector => document.querySelector(selector)
let current = 0
const photo = $('.photo')
const proof = $('#proof')
const image = $('.image')

// The frame stays at 3:2. Fit the overlay to the actual photo, including when
// an edited image is wider than the frame and has padding above and below.
function fitProof() {
  if (!proof.naturalWidth || !proof.naturalHeight) return
  const ratio = (proof.naturalWidth / proof.naturalHeight) / (3 / 2)
  image.style.width = Math.min(100, 100 * ratio) + '%'
  image.style.height = Math.min(100, 100 / ratio) + '%'
}
proof.addEventListener('load', fitProof)
fitProof()

function view(index, mode) {
  current = (index + frames.length) % frames.length
  const {name, source: [w,h], crop: [x,y,cw,ch], alt, note} = frames[current]
  photo.dataset.mode = mode
  const source = '/assets/koma-' + name + (mode === 'after' ? '-after.jpg' : '-before.jpg')
  if (proof.getAttribute('src') !== source) proof.src = source
  proof.alt = alt + (mode === 'after' ? ', edited' : ', original')
  const outline = $('.outline').style
  outline.inset = [y/h, 1-(x+cw)/w, 1-(y+ch)/h, x/w].map(v => 100*v+'%').join(' ')
  $('#caption').textContent = '0' + (current+1) + ' / 03　·　Agent note'
  $('#note').textContent = note
}
function modes(id, update) {
  const buttons = [...$(id).querySelectorAll('button')]
  for (const button of buttons) button.onclick = () => {
    for (const b of buttons) b.setAttribute('aria-pressed', String(b === button))
    update(button.dataset)
  }
}
modes('#modes', ({mode}) => view(current, mode))
$('#prev').onclick = () => view(current-1, photo.dataset.mode)
$('#next').onclick = () => view(current+1, photo.dataset.mode)
modes('#tools', ({tool}) => {
  const path = '/assets/koma-' + tool + '.jpg?v=1.5.0'
  $('#screenshot').src = path
  $('.screen').href = path
  $('#screenshot').alt = panels[tool][0]
  $('#description').textContent = panels[tool][1]
})
$('#copy').onclick = async () => {
  try {
    await navigator.clipboard.writeText($('#command').textContent)
    $('#copy').textContent = 'Copied'
  } catch {
    const range = document.createRange()
    range.selectNodeContents($('#command'))
    const selection = window.getSelection()
    selection.removeAllRanges()
    selection.addRange(range)
    $('#copy').textContent = 'Press ⌘C'
  }
  setTimeout(() => { $('#copy').textContent = 'Copy' }, 2200)
}
