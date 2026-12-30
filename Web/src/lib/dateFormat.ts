/**
 * Dates in the reader's words, from formatters made once. `toLocaleTimeString` and the like make
 * a new one on each call, and WebKit's holds about 30 KB outside the JavaScript heap, where nothing
 * hurries its collection: one for each message shown came to hundreds of megabytes.
 */
export type DateStyle = 'time' | 'weekday' | 'dayMonth' | 'dayTime' | 'yearDayTime' | 'mediumShort' | 'shortMonthYear'

const time = { hour: 'numeric', minute: '2-digit' } as const
const styles: Record<DateStyle, Intl.DateTimeFormatOptions> = {
  time,
  mediumShort: { dateStyle: 'medium', timeStyle: 'short' },
  shortMonthYear: { month: 'short', year: 'numeric' },
  weekday: { weekday: 'long' },
  dayMonth: { day: 'numeric', month: 'short' },
  dayTime: { month: 'short', day: 'numeric', ...time },
  yearDayTime: { year: 'numeric', month: 'short', day: 'numeric', ...time }
}

const formatters = new Map<string, Intl.DateTimeFormat>()

/** `date` in `style`, in this device's time zone and, without `locale`, its language. */
export function formatDate(date: Date, style: DateStyle, locale?: string): string {
  // A date that isn't one reads as it always has, instead of throwing.
  if (Number.isNaN(date.getTime())) return date.toLocaleString(locale)
  const key = `${style} ${locale ?? globalThis.navigator?.language ?? ''}`
  let formatter = formatters.get(key)
  if (!formatter) {
    // The clock's own reading, formatted as UTC: a formatter keeps the zone it was made in, and a Mac can travel while the page is open.
    formatter = new Intl.DateTimeFormat(locale, { ...styles[style], timeZone: 'UTC' })
    formatters.set(key, formatter)
  }
  return formatter.format(Date.UTC(date.getFullYear(), date.getMonth(), date.getDate(), date.getHours(), date.getMinutes()))
}
