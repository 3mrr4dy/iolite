import { describe, expect, it } from 'vitest'
import { MediaCache } from '@/features/thread/mediaCache'

const blob = (size: number) => new Blob([new Uint8Array(size)])

describe('chat media cache', () => {
  it('does not keep a video larger than the entire budget or evict its neighbors', () => {
    const cache = new MediaCache(8)
    const small = blob(4)
    cache.keep('photo', small)
    cache.keep('video', blob(9))
    expect(cache.get('video')).toBeUndefined()
    expect(cache.get('photo')).toBe(small)
  })

  it('counts a concurrent fetch of the same key once, then evicts the oldest', () => {
    const cache = new MediaCache(8)
    cache.keep('photo', blob(4))
    cache.keep('photo', blob(4))
    cache.keep('memo', blob(4))
    expect(cache.get('photo')).toBeDefined()
    cache.keep('last', blob(4))
    expect(cache.get('photo')).toBeUndefined()
    expect(cache.get('memo')).toBeDefined()
    cache.delete('memo')
    cache.keep('new', blob(4))
    expect(cache.get('last')).toBeDefined()
  })
})
