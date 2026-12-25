#!/usr/bin/env bash
set -Eeuo pipefail

timed() { /usr/bin/time -p "$@"; }
PROJECT_DIR="$(timed realpath "$(dirname "${BASH_SOURCE[0]}")")"
: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR to an output directory}"
CAPTURE_DIR="$(timed realpath -m "$CAPTURE_DIR")"
if [[ "$CAPTURE_DIR" == "$PROJECT_DIR" || "$CAPTURE_DIR" == "$PROJECT_DIR/"* ]]; then
  echo "CAPTURE_DIR must be outside the project source: $CAPTURE_DIR" >&2
  exit 1
fi
timed mkdir -p "$CAPTURE_DIR"
export PROJECT_DIR CAPTURE_DIR CAPTURE_URL
timed node --input-type=module <<'NODE'
import { createRequire } from 'node:module'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { performance } from 'node:perf_hooks'

const output = process.env.CAPTURE_DIR
const url = process.env.CAPTURE_URL
const runtime = join(process.env.HOME, '.local/share/omgithub-playwright')
const require = createRequire(join(runtime, 'package.json'))
const { chromium } = require('playwright')
const config = JSON.parse(readFileSync(join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json'), 'utf8'))
if (process.platform === 'linux') process.env.DISPLAY ||= ':' + readFileSync(join(runtime, 'display'), 'utf8').trim()
let parsed
try { parsed = new URL(url) } catch { throw new Error(`Invalid CAPTURE_URL: ${url}`) }
if (!['http:', 'https:'].includes(parsed.protocol)) throw new Error('CAPTURE_URL must use HTTP or HTTPS.')

async function measured(label, operation) {
  const start = performance.now()
  try { return await operation() }
  finally { console.log(`${label}: real ${((performance.now() - start) / 1000).toFixed(2)}s`) }
}
function infra(error) {
  return Object.assign(new Error(error?.message || String(error)), { exitCode: 75 })
}
let browser
let exitCode = 0
try {
  browser = await measured('browser launch', () => chromium.launch({ ...config.browser.launchOptions, timeout: 30000 }).catch(error => { throw infra(error) }))
  for (const [name, width, height] of [['desktop', 1440, 900], ['mobile', 390, 844]]) {
    const page = await measured(`${name} page creation`, () => browser.newPage({ viewport: { width, height } }).catch(error => { throw infra(error) }))
    page.setDefaultTimeout(15000)
    const renderErrors = []
    page.on('pageerror', error => renderErrors.push(error.message))
    page.on('response', response => {
      try {
        if (response.status() >= 400 && new URL(response.url()).origin === parsed.origin) renderErrors.push(`HTTP ${response.status()} for ${response.url()}`)
      } catch {}
    })
    const response = await measured(`${name} navigation`, () => page.goto(url, { waitUntil: 'domcontentloaded', timeout: 45000 }).catch(error => { throw infra(error) }))
    if (!response?.ok()) {
      const status = response?.status()
      throw Object.assign(new Error(`Preview navigation returned HTTP ${status ?? 'no response'}`), {
        exitCode: !status || [408, 429, 500, 502, 503, 504].includes(status) ? 75 : 1
      })
    }
    await measured(`${name} render check`, async () => {
      try {
        await page.locator('.app-shell').waitFor({ state: 'visible', timeout: 12000 })
        await page.locator('h1').first().waitFor({ state: 'visible', timeout: 12000 })
        await page.waitForFunction(() => document.readyState !== 'loading', null, { timeout: 5000 })
        await page.waitForTimeout(700)
      } catch (error) {
        throw new Error(`Rendered app content is missing in ${name} view: ${error.message}`)
      }
      if (renderErrors.length) throw new Error(`Rendering errors in ${name} view: ${renderErrors.join('; ')}`)
    })
    await measured(`${name} screenshot`, () => page.screenshot({ path: join(output, `final-${name}.png`), fullPage: false, timeout: 30000 }).catch(error => {
      if (!browser.isConnected() || error.name === 'TimeoutError') throw infra(error)
      throw error
    }))
    await measured(`${name} page close`, () => page.close().catch(error => { throw infra(error) }))
  }
} catch (error) {
  console.error(error)
  exitCode = error.exitCode || 1
} finally {
  if (browser) {
    try { await measured('browser close', () => browser.close()) }
    catch (error) { console.error(error); if (!exitCode) exitCode = 75 }
  }
}
process.exitCode = exitCode
NODE
