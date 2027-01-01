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

test('a build names one exact public host, or stops', () => {
  const build = readFileSync(new URL('../app/build.gradle', import.meta.url), 'utf8')
  const rule = (name) => new RegExp(`^(?:${build.match(new RegExp(`def ${name} = '(.*)'`))[1]})$`)
  const [host, hidden] = [rule('hostName'), rule('privateName')]
  const allowed = (name) => host.test(name) && !hidden.test(name)
  for (const name of ['iolite.example.com', 'a.co', 'a-b.example.co.uk', 'iolite.xn--mgbh0fb']) assert.ok(allowed(name), name)
  const refused = [
    ' iolite.example.com', 'iolite.example.com\n', 'Iolite.example.com', 'https://iolite.example.com', 'iolite.example.com/',
    'iolite.example.com:443', '*.example.com', 'iolite.example.com.', 'iolite..com', '-iolite.example.com', 'iolite-.example.com',
    'iolite', 'localhost', 'app.localhost', '100.101.102.103', '[::1]', 'bot.example.ts.net', 'ts.net', 'a.com,b.com', 'a.com b.com',
    'user@example.com', 'iolite_x.example.com', 'bücher.example.com', 'x".example.com', `${'a'.repeat(64)}.com`, `${'a.'.repeat(126)}com`
  ]
  for (const name of refused) assert.ok(!allowed(name), name)
  assert.match(build, /pairHost ==~ hostName\) \|\| pairHost ==~ privateName/)
})

test('neither a private login page nor a QR-only sign-out retains the previous chat', () => {
  const activity = sources['MainActivity.java']
  const method = (name) => activity.split('void ' + name + '(')[1].split('\n    }')[0]
  assert.match(method('loaded'), /if \(login\) forgetChat\(\)/)
  assert.match(method('signedOut'), /forgetChat\(\)/)
  assert.match(method('forgetChat'), /remove\(PATH\)\.apply\(\)/)
  assert.match(method('forgetChat'), /CookieManager\.getInstance\(\)\.flush\(\)/)
  assert.match(method('remember'), /if \(failed \|\| loading \|\| forgetHistory\) return;/)
})

test('code-only sign-out survives app restart, a canceled scan and network recovery', () => {
  const activity = sources['MainActivity.java']
  const body = (name) => activity.split('void ' + name + '(')[1].split('\n    }')[0]
  assert.match(body('signedOut'), /putBoolean\(NEEDS_SCAN, true\)/)
  assert.match(body('signedOut'), /closeServer\(/)
  assert.match(body('onCreate'), /getBoolean\(NEEDS_SCAN, false\).*showSignedOut\(\);\s*else openServer\(\)/)
  assert.match(body('closeSetup'), /web == null\) showSignedOut\(\)/)
  assert.match(body('onStart'), /if \(web == null\) return;/)
  assert.match(body('load'), /if \(web == null\) return;/)
  assert.match(body('fail'), /column\.button\(R\.string\.scan, this::scan\)/)
  assert.doesNotMatch(body('fail'), /codeOnly\(\) && !passing/)
})

test('stale pages are detached before sign-in cookies change and cannot finish the new load', () => {
  const activity = sources['MainActivity.java']
  const move = activity.split('void move(')[1].split('\n    }')[0]
  assert.match(move, /closeServer\(\)[^]*removeAllCookies/)
  assert.match(move, /putBoolean\(NEEDS_SCAN, true\)/)
  const page = sources['PageClient.java']
  for (const name of ['doUpdateVisitedHistory', 'onPageFinished', 'onReceivedHttpError', 'onRenderProcessGone']) {
    assert.match(page.split(' ' + name + '(')[1].split('\n    }')[0], /activity\.owns\(view\)/, name)
  }
})
