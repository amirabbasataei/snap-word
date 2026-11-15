import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { api } from './api'
import { IRAN_OFFSET_MINUTES } from './fa'

export type LeagueState = 'scheduled' | 'drawn' | 'running' | 'finished' | 'cancelled'
export type LeagueTier = 'champion' | 'finalist' | 'semi_finalist'
export type LeagueRoundKind = 'round_of_16' | 'quarter_final' | 'semi_final' | 'final'

export interface LeagueEdition {
  id: string
  title: string
  state: LeagueState
  starts_at: string
  draw_at: string
  registration_opens_at?: string
  round_minutes: number
  no_show_minutes: number
  reminder_minutes_before: number
  draw_minutes_before: number
  prize_champion_coins: number
  prize_champion_toman: number
  prize_finalist_coins: number
  prize_semi_coins: number
  prize_semi_badge: boolean
  seated: number
  waiting: number
  champion_id?: string
  champion_username?: string
  champion_toman_pending: boolean
}

export interface LeaguePlayer {
  user_id: string
  username: string
  /** '' for a username-only account. */
  phone: string
  reminder: boolean
  /** 0 on the waiting list. */
  seat: number
  waiting_since?: string
  /** Only once the bracket exists. */
  status?: 'alive' | 'out' | 'champion'
}

export interface LeagueSide {
  user_id?: string
  username?: string
}

export type LeagueResult = 'played' | 'no_show' | 'forfeit' | 'timeout'

export interface LeagueMatch {
  idx: number
  a: LeagueSide
  b: LeagueSide
  winner_id?: string
  score_a?: number
  score_b?: number
  result?: LeagueResult
  decided_at?: string
  room_id: string
}

export interface LeagueRound {
  kind: LeagueRoundKind
  starts_at: string
  ends_at: string
  matches: LeagueMatch[]
}

export interface LeaguePrize {
  user_id: string
  username: string
  phone: string
  tier: LeagueTier
  coins: number
  charge_toman: number
  badge: boolean
  claimed: boolean
  toman_paid_at?: string
  toman_paid_by?: string
}

export interface LeagueDetail {
  edition: LeagueEdition
  players: LeaguePlayer[]
  waiting: LeaguePlayer[]
  rounds: LeagueRound[]
  prizes: LeaguePrize[]
}

/** The fields an admin sets (mirrors service.LeagueEditionInput). */
export interface LeagueFields {
  title: string
  /** RFC 3339. */
  starts_at: string
  registration_opens_at: string | null
  round_minutes: number
  no_show_minutes: number
  reminder_minutes_before: number
  draw_minutes_before: number
  prize_champion_coins: number
  prize_champion_toman: number
  prize_finalist_coins: number
  prize_semi_coins: number
  prize_semi_badge: boolean
}

/** Same limits as the server; the server stays the authority. */
export const LEAGUE_LIMITS = { title: 80, roundMin: 5, roundMax: 240 }

export const LEAGUE_DEFAULTS = {
  round_minutes: 30,
  no_show_minutes: 5,
  reminder_minutes_before: 10,
  draw_minutes_before: 5,
  prize_champion_coins: 1000,
  prize_champion_toman: 0,
  prize_finalist_coins: 500,
  prize_semi_coins: 200,
  prize_semi_badge: true,
}

/** An edition is editable (and cancellable) until it is finished or cancelled; only a scheduled one keeps its seats open. */
export const canEditLeague = (e: Pick<LeagueEdition, 'state'>): boolean => e.state === 'scheduled'
export const canCancelLeague = (e: Pick<LeagueEdition, 'state'>): boolean =>
  e.state === 'scheduled' || e.state === 'drawn' || e.state === 'running'

// `<input type="datetime-local">` holds a wall-clock string with no zone; the
// panel always means Iran time (fixed UTC+3:30), whatever the browser's zone is.

/** `2026-11-20T21:00` (Iran wall clock) → RFC 3339 instant. */
export function iranLocalToIso(local: string): string | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})/.exec(local)
  if (!m) return null
  const ms = Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5]) - IRAN_OFFSET_MINUTES * 60_000
  return Number.isNaN(ms) ? null : new Date(ms).toISOString()
}

/** RFC 3339 instant → `YYYY-MM-DDTHH:mm` on the Iran wall clock. */
export function isoToIranLocal(iso: string | null | undefined): string {
  if (!iso) return ''
  const t = Date.parse(iso)
  if (Number.isNaN(t)) return ''
  return new Date(t + IRAN_OFFSET_MINUTES * 60_000).toISOString().slice(0, 16)
}

const KEY = ['admin', 'league']

export function useLeagues() {
  return useQuery({
    queryKey: [...KEY, 'list'],
    queryFn: ({ signal }) => api<LeagueEdition[]>('/league/editions', { signal }),
  })
}

export function useLeague(id: string) {
  return useQuery({
    queryKey: [...KEY, 'detail', id],
    queryFn: ({ signal }) => api<LeagueDetail>(`/league/editions/${encodeURIComponent(id)}`, { signal }),
    // A running night changes by itself.
    refetchInterval: (q) => {
      const s = q.state.data?.edition.state
      return s === 'drawn' || s === 'running' ? 15_000 : false
    },
  })
}

export type LeagueAction =
  | { type: 'create'; fields: LeagueFields; reason: string }
  | { type: 'update'; id: string; fields: LeagueFields; reason: string }
  | { type: 'cancel'; id: string; reason: string }
  | { type: 'paid'; id: string; userId: string; reason: string }

function request(a: LeagueAction): Promise<unknown> {
  switch (a.type) {
    case 'create':
      return api('/league/editions', { method: 'POST', body: { ...a.fields, reason: a.reason } })
    case 'update':
      return api(`/league/editions/${a.id}`, { method: 'PUT', body: { ...a.fields, reason: a.reason } })
    case 'cancel':
      return api(`/league/editions/${a.id}/cancel`, { method: 'POST', body: { reason: a.reason } })
    case 'paid':
      return api(`/league/editions/${a.id}/prizes/${a.userId}/paid`, { method: 'POST', body: { reason: a.reason } })
  }
}

export function useLeagueAction() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: request,
    onSettled: () => void qc.invalidateQueries({ queryKey: KEY }),
  })
}
