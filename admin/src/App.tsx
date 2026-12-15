import { lazy, Suspense } from 'react'
import { Route, Routes } from 'react-router-dom'
import { RequireAuth } from '@/auth/RequireAuth'
import { AppLayout } from '@/layout/AppLayout'
import { PLACEHOLDERS } from '@/layout/nav'
import { Login } from '@/pages/Login'
import { NotFound } from '@/pages/NotFound'
import { Placeholder } from '@/pages/Placeholder'

// ECharts makes the dashboard the heaviest page; keep it out of the login bundle.
const Dashboard = lazy(() => import('@/pages/Dashboard').then((m) => ({ default: m.Dashboard })))

const Users = lazy(() => import('@/pages/Users').then((m) => ({ default: m.Users })))
const UserDetail = lazy(() => import('@/pages/UserDetail').then((m) => ({ default: m.UserDetail })))

const Messages = lazy(() => import('@/pages/Messages').then((m) => ({ default: m.Messages })))
const Matches = lazy(() => import('@/pages/Matches').then((m) => ({ default: m.Matches })))
const MatchDetail = lazy(() => import('@/pages/MatchDetail').then((m) => ({ default: m.MatchDetail })))

const Rooms = lazy(() => import('@/pages/Rooms').then((m) => ({ default: m.Rooms })))
const RoomDetail = lazy(() => import('@/pages/RoomDetail').then((m) => ({ default: m.RoomDetail })))

const Analytics = lazy(() => import('@/pages/Analytics').then((m) => ({ default: m.Analytics })))
const InstallTimeline = lazy(() => import('@/pages/InstallTimeline').then((m) => ({ default: m.InstallTimeline })))

const Settings = lazy(() => import('@/pages/Settings').then((m) => ({ default: m.Settings })))
const Taunts = lazy(() => import('@/pages/Taunts').then((m) => ({ default: m.Taunts })))
const Avatars = lazy(() => import('@/pages/Avatars').then((m) => ({ default: m.Avatars })))
const Daily = lazy(() => import('@/pages/Daily').then((m) => ({ default: m.Daily })))
const DailyDetail = lazy(() => import('@/pages/DailyDetail').then((m) => ({ default: m.DailyDetail })))
const Words = lazy(() => import('@/pages/Words').then((m) => ({ default: m.Words })))
const Notifications = lazy(() => import('@/pages/Notifications').then((m) => ({ default: m.Notifications })))
const Releases = lazy(() => import('@/pages/Releases').then((m) => ({ default: m.Releases })))
const Tournament = lazy(() => import('@/pages/Tournament').then((m) => ({ default: m.Tournament })))
const TournamentDetail = lazy(() => import('@/pages/TournamentDetail').then((m) => ({ default: m.TournamentDetail })))
const Leaderboards = lazy(() => import('@/pages/Leaderboards').then((m) => ({ default: m.Leaderboards })))

// Dev-only: `import.meta.env.DEV` is a build-time constant, so the gallery is dropped from prod bundles.
const Kit = import.meta.env.DEV ? lazy(() => import('@/pages/Kit').then((m) => ({ default: m.Kit }))) : null

export function App() {
  return (
    <Routes>
      <Route path="/login" element={<Login />} />
      <Route element={<RequireAuth />}>
        <Route element={<AppLayout />}>
          <Route index element={<Suspense fallback={null}><Dashboard /></Suspense>} />
          <Route path="/users" element={<Suspense fallback={null}><Users /></Suspense>} />
          <Route path="/users/:id" element={<Suspense fallback={null}><UserDetail /></Suspense>} />
          <Route path="/messages" element={<Suspense fallback={null}><Messages /></Suspense>} />
          <Route path="/matches" element={<Suspense fallback={null}><Matches /></Suspense>} />
          <Route path="/matches/:id" element={<Suspense fallback={null}><MatchDetail /></Suspense>} />
          <Route path="/rooms" element={<Suspense fallback={null}><Rooms /></Suspense>} />
          <Route path="/rooms/:id" element={<Suspense fallback={null}><RoomDetail /></Suspense>} />
          <Route path="/analytics" element={<Suspense fallback={null}><Analytics /></Suspense>} />
          <Route path="/analytics/installs/:id" element={<Suspense fallback={null}><InstallTimeline /></Suspense>} />
          <Route path="/settings" element={<Suspense fallback={null}><Settings /></Suspense>} />
          <Route path="/content/taunts" element={<Suspense fallback={null}><Taunts /></Suspense>} />
          <Route path="/content/avatars" element={<Suspense fallback={null}><Avatars /></Suspense>} />
          <Route path="/content/words" element={<Suspense fallback={null}><Words /></Suspense>} />
          <Route path="/content/daily" element={<Suspense fallback={null}><Daily /></Suspense>} />
          <Route path="/content/daily/:date" element={<Suspense fallback={null}><DailyDetail /></Suspense>} />
          <Route path="/content/leaderboards" element={<Suspense fallback={null}><Leaderboards /></Suspense>} />
          <Route path="/tournament" element={<Suspense fallback={null}><Tournament /></Suspense>} />
          <Route path="/tournament/:id" element={<Suspense fallback={null}><TournamentDetail /></Suspense>} />
          <Route path="/releases" element={<Suspense fallback={null}><Releases /></Suspense>} />
          <Route path="/notifications" element={<Suspense fallback={null}><Notifications /></Suspense>} />
          {PLACEHOLDERS.map((p) => (
            <Route key={p.to} path={p.to} element={<Placeholder title={p.title} stage={p.stage} icon={p.icon} />} />
          ))}
          {Kit && (
            <Route path="/kit" element={<Suspense fallback={null}><Kit /></Suspense>} />
          )}
          <Route path="*" element={<NotFound />} />
        </Route>
      </Route>
    </Routes>
  )
}
