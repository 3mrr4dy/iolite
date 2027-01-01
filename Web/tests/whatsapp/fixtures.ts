/** A made-up answer in the plugin's shape; `more` replaces whole parts of it. */
export const answer = (more: Record<string, unknown> = {}) => ({
  ok: true,
  version: 1,
  checked_at: '2026-12-31T10:00:00Z',
  window_hours: 24,
  configured: { assistant: true, owner_bridge: true },
  bridge: 'ready',
  outcomes: { total: 9, processing: 0, queued: 1, sent: 5, failed: 0, unknown: 3, last_change_at: '2026-12-31T09:58:00Z' },
  queue: { total: 4, waiting: 2, running: 1, retry_wait: 0, lease_expired: 1, fenced: 1, oldest_received_at: '2026-12-31T09:57:00Z' },
  ...more
})
export const plugins = [{ name: 'whatsapp-desk', has_api: true }]
