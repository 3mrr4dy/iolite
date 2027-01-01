// IOLITE_PAIR_HOST=<host or empty> node Mobile/android/scripts/verify-apk.mjs <apk>...
// Reads built APKs, without an Android SDK: each must be compiled for exactly that public host, or for
// none, and hold no signing key. One named *-unsigned.apk must really be unsigned.
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { basename } from 'node:path'
import { pathToFileURL } from 'node:url'
import { inflateRawSync } from 'node:zlib'

const BUILD_CONFIG = 'Ldev/usualbot/mobile/BuildConfig;'

/** Every file in a zip, by name. */
export function unzip(zip) {
  const end = zip.lastIndexOf(Buffer.from('PK\x05\x06', 'latin1'))
  if (end < 0) throw new Error('not an APK')
  const files = new Map()
  let at = zip.readUInt32LE(end + 16)
  for (let left = zip.readUInt16LE(end + 10); left > 0; left--) {
    if (zip.readUInt32LE(at) !== 0x02014b50) throw new Error('damaged APK')
    const [size, nameSize, extraSize, commentSize] = [zip.readUInt32LE(at + 20), zip.readUInt16LE(at + 28), zip.readUInt16LE(at + 30), zip.readUInt16LE(at + 32)]
    const header = zip.readUInt32LE(at + 42)
    const start = header + 30 + zip.readUInt16LE(header + 26) + zip.readUInt16LE(header + 28)
    const data = zip.subarray(start, start + size)
    const name = zip.toString('utf8', at + 46, at + 46 + nameSize)
    files.set(name, zip.readUInt16LE(at + 10) === 0 ? data : inflateRawSync(data))
    at += 46 + nameSize + extraSize + commentSize
  }
  return files
}

/**
 * The value a static String constant has in a compiled class, from the class's own initial values
 * (https://source.android.com/docs/core/runtime/dex-format). Undefined when it isn't in this file.
 */
export function stringConstant(dex, className, fieldName) {
  const u16 = (at) => dex.readUInt16LE(at)
  const u32 = (at) => dex.readUInt32LE(at)
  let at = 0
  const uleb = () => {
    let value = 0
    for (let shift = 0; ; shift += 7) {
      const byte = dex[at++]
      value |= (byte & 0x7f) << shift
      if (byte < 0x80) return value
    }
  }
  const string = (index) => {
    at = u32(u32(60) + index * 4)
    uleb()
    return dex.toString('utf8', at, dex.indexOf(0, at))
  }
  const type = (index) => string(u32(u32(68) + index * 4))

  for (let index = 0; index < u32(96); index++) {
    const definition = u32(100) + index * 32
    if (type(u32(definition)) !== className) continue
    const [members, values] = [u32(definition + 24), u32(definition + 28)]
    if (!members || !values) return undefined
    at = members
    const count = uleb()
    for (let skip = 0; skip < 3; skip++) uleb()
    const fields = []
    for (let field = 0, id = 0; field < count; field++) {
      fields.push((id += uleb()))
      uleb()
    }
    const wanted = fields.findIndex((id) => string(u32(u32(84) + id * 8 + 4)) === fieldName)
    at = values
    const given = uleb()
    if (wanted < 0 || wanted >= given) return undefined
    for (let value = 0; ; value++) {
      const head = dex[at++]
      const [kind, extra] = [head & 0x1f, head >> 5]
      if (kind === 0x1c || kind === 0x1d) throw new Error(`${className} has a constant this can't read`)
      // Null and booleans are in the head itself.
      const size = kind === 0x1e || kind === 0x1f ? 0 : extra + 1
      if (value === wanted) return kind === 0x17 ? string(dex.readUIntLE(at, size)) : undefined
      at += size
    }
  }
  return undefined
}

/** What's wrong with an APK. Never names the host, which may be private. */
export function problems(name, apk, host) {
  const files = unzip(apk)
  const found = []
  const built = [...files].filter(([file]) => /^classes\d*\.dex$/.test(file))
    .map(([, dex]) => stringConstant(dex, BUILD_CONFIG, 'PAIR_HOST')).filter((value) => value !== undefined)
  if (built.length !== 1) found.push('its public host can’t be read')
  else if (built[0] !== host) found.push(host ? 'it isn’t built for the host asked for' : 'it names a public host, and none was asked for')

  for (const [file, data] of files) {
    const key = /\.(jks|keystore|bks|p12|pfx|pem|key|pk8)$|(^|\/)(keystore|signing|local|gradle)\.properties$/i.test(file) ||
      (data.length > 4 && data.readUInt32BE(0) === 0xfeedfeed) ||
      /-----BEGIN [A-Z ]*PRIVATE KEY-----\s*[A-Za-z0-9+/]{40}/.test(data.toString('latin1'))
    if (key) found.push(`${file} looks like a signing key`)
  }
  const signed = apk.includes('APK Sig Block 42') || [...files.keys()].some((file) => /^META-INF\/[^/]+\.(RSA|DSA|EC|SF)$/i.test(file))
  if (name.endsWith('-unsigned.apk') && signed) found.push('it’s signed')
  return found
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const host = process.env.IOLITE_PAIR_HOST ?? ''
  const paths = process.argv.slice(2)
  if (!paths.length) throw new Error('Name the APKs to check.')
  for (const path of paths) {
    const apk = readFileSync(path)
    const found = problems(basename(path), apk, host)
    for (const problem of found) console.error(`${basename(path)}: ${problem}`)
    if (found.length) process.exitCode = 1
    else console.log(`${basename(path)}: ${host ? 'built for the host asked for' : 'no public host'}, no signing key\n  sha256 ${createHash('sha256').update(apk).digest('hex')}`)
  }
}
