import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { BrowserRouter } from 'react-router'
import { desktop, installDesktop } from '@/desktop'
import { App } from '@/App'
import { dropPairingFragment } from '@/lib/pairingFragment'
import { watchChatPreferences } from '@/features/settings/chatPreferences'
// Running routines reach the sidebar only if this loads before a gateway starts.
import '@/model/profile/ProfileFeatures'
import { apply as applyAppearance } from '@/theme/appearance'
// The installable app and Web Push: the service worker, and the browser's install prompt, which comes early.
import { registerServiceWorker } from '@/features/notifications/pwa'
import './styles.css'
import '@/theme/arabicFont'

dropPairingFragment()
applyAppearance()
const stopPreferences = watchChatPreferences()
if (import.meta.hot) import.meta.hot.dispose(stopPreferences)
if (desktop) installDesktop()
else {
  const visibility = () => document.documentElement.toggleAttribute('data-page-hidden', document.hidden)
  visibility()
  document.addEventListener('visibilitychange', visibility)
  if (import.meta.hot) import.meta.hot.dispose(() => document.removeEventListener('visibilitychange', visibility))
  registerServiceWorker()
}

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <BrowserRouter>
      <App />
    </BrowserRouter>
  </StrictMode>
)
