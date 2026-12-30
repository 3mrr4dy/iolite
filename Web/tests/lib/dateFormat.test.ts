/** Every message shown has its time, so its formatter is made once (src/lib/dateFormat.ts). */
import { afterEach, describe, expect, it } from 'vitest'
import { formatDate } from '@/lib/dateFormat'

const zone = process.env.TZ
afterEach(() => {
  if (zone === undefined) delete process.env.TZ
  else process.env.TZ = zone
})

describe('formatDate', () => {
  it('reads as toLocaleString does, across languages', () => {
    const date = new Date(2026, 9, 12, 16, 10)
    for (const locale of [undefined, 'en-US', 'ar-EG', 'de-DE', 'fa-IR']) {
      expect(formatDate(date, 'mediumShort', locale)).toBe(date.toLocaleString(locale, { dateStyle: 'medium', timeStyle: 'short' }))
      expect(formatDate(date, 'shortMonthYear', locale)).toBe(date.toLocaleDateString(locale, { month: 'short', year: 'numeric' }))
      expect(formatDate(date, 'time', locale)).toBe(date.toLocaleTimeString(locale, { hour: 'numeric', minute: '2-digit' }))
      expect(formatDate(date, 'weekday', locale)).toBe(date.toLocaleDateString(locale, { weekday: 'long' }))
      expect(formatDate(date, 'dayMonth', locale)).toBe(date.toLocaleDateString(locale, { day: 'numeric', month: 'short' }))
      expect(formatDate(date, 'yearDayTime', locale)).toBe(date.toLocaleString(locale, { year: 'numeric', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' }))
    }
  })

  it('makes one formatter for a chat of messages', () => {
    let made = 0
    const Original = Intl.DateTimeFormat
    Intl.DateTimeFormat = class extends Original {
      constructor(...options: ConstructorParameters<typeof Original>) {
        super(...options)
        made++
      }
    } as typeof Original
    try {
      for (let minute = 0; minute < 500; minute++) formatDate(new Date(2026, 9, 12, 8, minute), 'time', 'en-GB')
    } finally {
      Intl.DateTimeFormat = Original
    }
    expect(made).toBe(1)
  })

  it('follows this device to another time zone', () => {
    const date = new Date(Date.UTC(2026, 9, 12, 12, 0))
    process.env.TZ = 'UTC'
    expect(formatDate(date, 'time', 'en-US')).toBe('12:00 PM')
    process.env.TZ = 'Asia/Tokyo'
    expect(formatDate(date, 'time', 'en-US')).toBe('9:00 PM')
  })

  it('doesn’t throw on a date that isn’t one', () => {
    expect(formatDate(new Date(NaN), 'time', 'en-US')).toBe('Invalid Date')
  })
})
