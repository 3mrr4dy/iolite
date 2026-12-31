// node --test Mobile/android/tests/project.test.mjs
// What can be checked without an Android SDK. The behaviour is in app/src/test, which needs one.
import assert from 'node:assert/strict'
import { readdirSync, readFileSync } from 'node:fs'
import { test } from 'node:test'

const main = new URL('../app/src/main/', import.meta.url)
const read = (path) => readFileSync(new URL(path, main), 'utf8')
const folder = 'java/dev/usualbot/mobile/'
const sources = Object.fromEntries(readdirSync(new URL(folder, main)).map((name) => [name, read(folder + name)]))
const java = Object.values(sources).join('\n')
const strings = new Map([...read('res/values/strings.xml').matchAll(/<string name="(\w+)"[^>]*>([^<]*)</g)].map(([, name, words]) => [name, words]))
const manifest = read('AndroidManifest.xml')

test('every string the app names exists, and none is left over', () => {
  const used = new Set([...java.matchAll(/R\.string\.(\w+)/g), ...manifest.matchAll(/@string\/(\w+)/g)].map(([, name]) => name))
  assert.deepEqual([...used].sort(), [...strings.keys()].sort())
})

test('nothing on screen has the old name', () => {
  assert.equal(strings.get('app_name'), 'iolite')
  for (const [name, words] of strings) assert.doesNotMatch(words, /usual/i, name)
})

test('an update still replaces the installed app and finds its data', () => {
  const build = readFileSync(new URL('../app/build.gradle', import.meta.url), 'utf8')
  assert.match(build, /getOrElse\('dev\.usualbot\.mobile'\)/)
  assert.ok(Number(build.match(/versionCode = (\d+)/)[1]) > 1)
  assert.match(sources['MainActivity.java'], /getSharedPreferences\("server"/)
  assert.match(sources['MainActivity.java'], /ADDRESS = "address"/)
})

test('only PairClient reads the sign-in code', () => {
  const readers = Object.keys(sources).filter((name) => /\.secret\b(?! == null)/.test(sources[name].replaceAll('this.secret', '')))
  assert.deepEqual(readers, ['PairClient.java'])
  assert.doesNotMatch(java, /\bLog\.|System\.(out|err)|printStackTrace|ClipboardManager|addJavascriptInterface/)
})

test('no plain http, no added authorities, no web debugging, no camera permission', () => {
  const network = read('res/xml/network.xml')
  assert.match(network, /cleartextTrafficPermitted="false"/)
  assert.doesNotMatch(network, /src="user"|cleartextTrafficPermitted="true"/)
  assert.doesNotMatch(java, /TrustManager|HostnameVerifier|handler\.proceed|setWebContentsDebuggingEnabled\((?!false)/)
  assert.match(manifest, /permission\.CAMERA" tools:node="remove"/)
})
