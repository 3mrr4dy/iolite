// node --test Mobile/android/tests/verify-apk.test.mjs
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { deflateRawSync } from 'node:zlib'
import { problems } from '../scripts/verify-apk.mjs'

const u16 = (value) => Buffer.from([value & 255, value >> 8])
const u32 = (value) => { const out = Buffer.alloc(4); out.writeUInt32LE(value); return out }

/** A BuildConfig of `DEBUG = false`, `OTHER` and `PAIR_HOST`, laid out as D8 would. */
function dex({ host = '', other = 'dev.usualbot.mobile', className = 'Ldev/usualbot/mobile/BuildConfig;' } = {}) {
  const strings = [className, 'Z', 'Ljava/lang/String;', 'DEBUG', 'OTHER', 'PAIR_HOST', other, host]
  const ids = 112, types = ids + strings.length * 4, fields = types + 12, classes = fields + 24
  let data = Buffer.alloc(0)
  const add = (bytes) => { const at = classes + 32 + data.length; data = Buffer.concat([data, bytes]); return at }
  const offsets = strings.map((text) => add(Buffer.concat([Buffer.from([text.length]), Buffer.from(text + '\0')])))
  const members = add(Buffer.from([3, 0, 0, 0, 0, 25, 1, 25, 1, 25]))
  const values = add(Buffer.from([3, 0x1f, 0x17, 6, 0x17, 7]))
  const header = Buffer.alloc(112)
  for (const [at, value] of [[56, strings.length], [60, ids], [64, 3], [68, types], [80, 3], [84, fields], [96, 1], [100, classes]]) header.writeUInt32LE(value, at)
  return Buffer.concat([
    header, ...offsets.map(u32), u32(0), u32(1), u32(2),
    ...[[1, 3], [2, 4], [2, 5]].flatMap(([type, name]) => [u16(0), u16(type), u32(name)]),
    ...[0, 17, 0, 0, 0, 0, members, values].map(u32), data
  ])
}

function apk(files, block = '') {
  const parts = [], central = []
  let at = 0
  for (const [name, content] of Object.entries(files)) {
    const data = deflateRawSync(Buffer.from(content))
    const shared = [u16(8), u32(0), u32(0), u32(data.length), u32(content.length), u16(name.length), u16(0)]
    const local = Buffer.concat([Buffer.from('PK\x03\x04'), u16(20), u16(0), ...shared, Buffer.from(name), data])
    central.push(Buffer.concat([Buffer.from('PK\x01\x02'), u16(20), u16(20), u16(0), ...shared, u16(0), u16(0), u16(0), u32(0), u32(at), Buffer.from(name)]))
    parts.push(local)
    at += local.length
  }
  const directory = Buffer.concat(central)
  return Buffer.concat([...parts, Buffer.from(block), directory, Buffer.from('PK\x05\x06'), u32(0), u16(central.length), u16(central.length), u32(directory.length), u32(at + block.length), u16(0)])
}

const host = 'iolite.example.com'
const release = 'app-release-unsigned.apk'

test('passes an APK built for the host asked for, or for none', () => {
  assert.deepEqual(problems(release, apk({ 'classes.dex': dex({ host }) }), host), [])
  assert.deepEqual(problems(release, apk({ 'classes.dex': dex() }), ''), [])
  const second = { 'classes.dex': dex({ host: 'evil.example', className: 'Lother/BuildConfig;' }), 'classes2.dex': dex({ host }) }
  assert.deepEqual(problems(release, apk(second), host), [])
})

test('refuses any other host, even when the right one is elsewhere in the APK', () => {
  for (const built of ['', 'other.example.com', `x.${host}`, `${host}.evil.example`]) {
    assert.match(problems(release, apk({ 'classes.dex': dex({ host: built, other: host }), 'assets/host': host }), host).join(), /isn’t built for/, built)
  }
  assert.match(problems(release, apk({ 'classes.dex': dex({ host }) }), '').join(), /names a public host/)
  assert.match(problems(release, apk({ 'classes.dex': dex({ host, className: 'Lother/BuildConfig;' }) }), host).join(), /can’t be read/)
  assert.doesNotMatch(problems(release, apk({ 'classes.dex': dex() }), host).join(), /example/)
})

test('refuses a signing key, and a signature on the unsigned APK', () => {
  const code = { 'classes.dex': dex() }
  const pem = `-----BEGIN PRIVATE KEY-----\n${'A'.repeat(64)}`
  for (const extra of [{ 'assets/release.jks': 'x' }, { 'keystore.properties': 'x' }, { 'assets/a.txt': pem }, { 'assets/a.bin': Buffer.from('feedfeed00000002', 'hex') }]) {
    assert.match(problems(release, apk({ ...code, ...extra }), '').join(), /signing key/)
  }
  // Code that only reads keys names their header.
  assert.deepEqual(problems(release, apk({ ...code, 'assets/a.txt': '-----BEGIN PRIVATE KEY-----' }), ''), [])
  for (const signed of [apk({ ...code, 'META-INF/CERT.RSA': 'x' }), apk(code, 'APK Sig Block 42')]) {
    assert.match(problems(release, signed, '').join(), /signed/)
    assert.deepEqual(problems('app-debug.apk', signed, ''), [])
  }
})
