// The iPhone widget's logic, run in plain Node with its drawing primitives stubbed out.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import vm from 'node:vm'

const source = readFileSync(new URL('../protocol-watch/widget/widget.js', import.meta.url), 'utf8')
const NOW = Date.parse('2026-12-21T12:00Z')
const HOUR = 3600e3

function widget(data) {
  const node = (kind) => (...args) => ({ kind, args })
  const box = { storage: { get: () => data }, Intl, Date }
  for (const k of ['Text', 'ZStack', 'HStack', 'VStack', 'Circle', 'Icon', 'Spacer', 'Link', 'Dots', 'List', 'Header']) box[k] = node(k)
  vm.createContext(box)
  // The top-level consts are not properties of the context, so hand them out.
  vm.runInContext(`${source}\n;globalThis.api = { STATES, LETTERS, ST, tagOf, issues, isStale, widget }`, box)
  return box.api
}

async function shown(data, family = 'extraLarge', now = NOW) {
  const { widget: w } = widget(data)
  const ctx = { state: structuredClone(w.initialState), family, width: 400, now, locale: 'en-US', timeZone: 'UTC' }
  await w.load(ctx)
  return { state: ctx.state, text: JSON.stringify(w.render(ctx)), lock: JSON.stringify(Object.values(w.lockScreen).map((f) => f(ctx))) }
}

const base = { at: '2026-12-21T11:07Z', headline: 'h', findings: [], history: ['g', 'u', 'a'] }

const lum = (hex) => {
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255).map((c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4))
  return 0.2126 * r + 0.7152 * g + 0.0722 * b
}
const contrast = (a, b) => (Math.max(lum(a), lum(b)) + 0.05) / (Math.min(lum(a), lum(b)) + 0.05)

test('every status has its own word, icon and lamp', () => {
  const { STATES } = widget(null)
  const real = ['green', 'blue', 'yellow', 'orange', 'red', 'attention', 'unknown']
  for (const key of ['word', 'lamp']) assert.equal(new Set(real.map((s) => STATES[s][key])).size, real.length)
  assert.equal(new Set(real.map((s) => STATES[s].icon)).size, real.length)
})

test('the new states read well in light and dark, and are not purple', () => {
  const { STATES } = widget(null)
  for (const s of ['attention', 'unknown']) {
    const { ink, lamp } = STATES[s]
    assert.ok(contrast(ink.light, '#FFFFFF') >= 4.5 && contrast(ink.dark, '#1F1F1F') >= 4.5, `${s} word`)
    assert.ok(contrast('#1A1A1A', lamp) >= 4.5, `${s} icon on its lamp`)
    const [r, g, b] = [1, 3, 5].map((i) => parseInt(lamp.slice(i, i + 2), 16))
    assert.ok(g >= r - 1 && g >= b - 6, `${s} is not purple`)
  }
})

for (const [status, word, line] of [['attention', 'Blocked', 'App Store release stuck'], ['unknown', 'No result', 'Check could not run']])
  test(`shows ${status} in every size`, async () => {
    for (const family of ['small', 'medium', 'large', 'extraLarge', 'extraWide']) {
      const s = await shown({ ...base, status }, family)
      assert.ok(s.text.includes(word), family)
      assert.ok(s.lock.includes(line))
      assert.equal(s.state.history, 'gua')
    }
  })

test('tells simulated from robot-tested versions', () => {
  const { tagOf } = widget(null)
  assert.equal(tagOf('2027.1', '2027.0', '2027.0'), 'new')
  assert.equal(tagOf('2027.1', '2027.1', '2027.0'), 'sim')
  assert.equal(tagOf('2027.1', '2027.1', '2027.1'), '')
  assert.equal(tagOf('2027.1', '', ''), '')
})

test('reads the old data, which has only verified versions', async () => {
  const { state } = await shown({ ...base, status: 'green', ds: '1', dsVerified: '1' })
  assert.deepEqual([state.ds, state.dsV, state.dsR], ['1', '1', ''])
  const now = await shown({ ...base, status: 'green', ds: '2', dsSimulated: '2', dsVerified: '1', dsRobotTested: '1' })
  assert.deepEqual([now.state.dsV, now.state.dsR], ['2', '1'])
})

test('a result is stale only after more than 36 hours', () => {
  const { isStale } = widget(null)
  assert.equal(isStale(NOW - 36 * HOUR, NOW), false)
  assert.equal(isStale(NOW - 36 * HOUR - 1, NOW), true)
  assert.equal(isStale(NOW, NOW), false)
  assert.equal(isStale(0, NOW), false) // no check yet, which has its own state
})

test('a stale result never reads as all clear', async () => {
  const data = { ...base, status: 'green', checked_at: new Date(NOW - 36 * HOUR).toISOString() }
  for (const family of ['small', 'medium', 'large', 'extraLarge', 'extraWide']) {
    const fresh = await shown(data, family)
    assert.ok(fresh.text.includes('All clear') && !fresh.text.includes('Outdated'), family)
    const old = await shown(data, family, NOW + 1)
    assert.ok(!old.text.includes('All clear') && old.text.includes('Outdated'), family)
    assert.ok(!old.lock.includes('All clear') && old.lock.includes('No recent check'))
  }
})

test('the age counts from the check, not from when the widget copied it', async () => {
  const s = await shown({ ...base, status: 'green', at: new Date(NOW).toISOString(), checked_at: new Date(NOW - 40 * HOUR).toISOString() })
  assert.ok(s.text.includes('Outdated'))
})

test('it turns stale by itself', async () => {
  const { widget: w } = widget({ ...base, status: 'green', at: new Date(NOW).toISOString() })
  const ctx = { state: structuredClone(w.initialState), now: NOW }
  await w.load(ctx)
  const [next] = w.timeline(ctx)
  assert.ok(next.at > NOW + 36 * HOUR && next.at < NOW + 37 * HOUR)
  assert.equal(w.timeline({ ...ctx, now: next.at }).length, 0)
})
