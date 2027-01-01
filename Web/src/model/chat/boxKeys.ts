/**
 * What a chat's message box is kept under in this browser: its draft, what it holds to send and its
 * files. A Bot's own chat has the Bot's ID, which is its profile's name; a session and the page that
 * starts one carry the profile's name in theirs. So renaming a Bot moves all three.
 */
const owner = 'default'
export const sessionPrefix = 'session:'
const startPrefix = 'workspace:new'

// Keep existing owner URLs and draft keys. Other profiles can have the same stored id.
const scope = (profile: string) => (profile === owner ? '' : '@' + encodeURIComponent(profile) + ':')
export const rowKey = (profile: string, storedId: string) => scope(profile) + storedId
export const sessionContact = (id: string) => sessionPrefix + id
/** The draft for a profile's next session. Never under a session's own ID, so none lists it. */
export const startDraftKey = (profile: string) => (profile === owner ? startPrefix : `${startPrefix}:${profile}`)

/** Where the box kept under `key` goes when the Bot `from` becomes `to`; `null` for one that isn't its. */
export function renamedBox(key: string, from: string, to: string): string | null {
  if (key === from) return to
  if (from === owner) return null
  if (key === startDraftKey(from)) return startDraftKey(to)
  const own = sessionPrefix + scope(from)
  return key.startsWith(own) ? sessionPrefix + scope(to) + key.slice(own.length) : null
}
