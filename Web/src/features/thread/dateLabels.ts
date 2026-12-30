/**
 * Port of UsualUI/Thread/DateLabels.swift's `DateLabels`.
 *
 * The dates between messages, as in Grok and Messages: one above the first message, and again
 * after a new day starts or an hour passes without a word.
 */
import { formatDate } from '@/lib/dateFormat'
import type { TranscriptItem } from '@/model/chat/transcriptItem'

export const quietGap = 3600 * 1000

function sameDay(lhs: Date, rhs: Date): boolean {
  return lhs.getFullYear() === rhs.getFullYear() && lhs.getMonth() === rhs.getMonth() && lhs.getDate() === rhs.getDate()
}

function startOfDay(date: Date): Date {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate())
}

/**
 * The label to show above each item that gets one, by item ID. Items with no date are passed over,
 * so an old cache without dates shows none.
 */
export function dateLabels(items: readonly Pick<TranscriptItem, 'id' | 'date'>[], now = new Date(), locale?: string): Map<number, string> {
  const labels = new Map<number, string>()
  // Numbers, not a `Date` for each message: this runs over the whole chat each time it renders.
  let previous: number | null = null
  /** The day `previous` is in, `[dayStart, dayEnd)`. */
  let dayStart = 0
  let dayEnd = 0
  for (const item of items) {
    if (item.date === null) continue
    const isSameDay = previous !== null && item.date >= dayStart && item.date < dayEnd
    // Same conversation, still going.
    if (!(isSameDay && item.date - previous! < quietGap)) labels.set(item.id, dateText(new Date(item.date), now, locale))
    if (!isSameDay) {
      const date = new Date(item.date)
      dayStart = startOfDay(date).getTime()
      dayEnd = new Date(date.getFullYear(), date.getMonth(), date.getDate() + 1).getTime()
    }
    previous = item.date
  }
  return labels
}

/** The time alone, for a message you point at. */
export function timeOf(date: Date | number, locale?: string): string {
  return formatDate(new Date(date), 'time', locale)
}

/** "Today 12:27 PM", "Yesterday 9:05 AM", "Monday 4:10 PM", "Oct 12, 4:10 PM", or with the year once it's another year's. */
export function dateText(date: Date, now = new Date(), locale?: string): string {
  const time = timeOf(date, locale)
  if (sameDay(date, now)) return `Today ${time}`
  const yesterday = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1)
  if (sameDay(date, yesterday)) return `Yesterday ${time}`
  const days = Math.round((startOfDay(now).getTime() - startOfDay(date).getTime()) / 86_400_000)
  if (days > 0 && days < 7) return `${formatDate(date, 'weekday', locale)} ${time}`
  if (date.getFullYear() === now.getFullYear()) return formatDate(date, 'dayTime', locale)
  return formatDate(date, 'yearDayTime', locale)
}
