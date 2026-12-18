import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { api } from './api'
import { IRAN_OFFSET_MINUTES } from './fa'

export type TournamentState = 'scheduled' | 'drawn' | 'running' | 'finished' | 'cancelled'
export type TournamentTier = 'champion' | 'finalist' | 'semi_finalist'
/** The draw sizes the server accepts (a single-elimination bracket needs a power of two). */
export const TOURNAMENT_CAPACITIES = [4, 8, 16, 32, 64, 128, 256] as const

export interface TournamentEdition {
  id: string
  title: string
  state: TournamentState
  starts_at: string
  draw_at: string
  registration_opens_at?: string
  capacity: number
  round_minutes: number
  no_show_minutes: number
  reminder_minutes_before: number
  draw_minutes_before: number
  prize_champion_coins: number
  prize_champion_data_gb: number
  prize_finalist_coins: number
  prize_semi_coins: number
  prize_semi_badge: boolean
  seated: number
  waiting: number
  champion_id?: string
  champion_username?: string
  champion_data_pending: boolean
}

export interface TournamentPlayer {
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

export interface TournamentSide {
  user_id?: string
  username?: string
}

export type TournamentResult = 'played' | 'no_show' | 'forfeit' | 'timeout'

export interface TournamentMatch {
  idx: number
  a: TournamentSide
  b: TournamentSide
  winner_id?: string
  score_a?: number
  score_b?: number
  result?: TournamentResult
  decided_at?: string
  room_id: string
}

export interface TournamentRound {
  /** Players still in at this round: 16, 8, 4, 2 … */
  size: number
  starts_at: string
  ends_at: string
  matches: TournamentMatch[]
}

export interface TournamentPrize {
  user_id: string
  username: string
  phone: string
  tier: TournamentTier
  coins: number
  data_gb: number
  badge: boolean
  claimed: boolean
  data_paid_at?: string
  data_paid_by?: string
}

export interface TournamentDetail {
  edition: TournamentEdition
  players: TournamentPlayer[]
  waiting: TournamentPlayer[]
  rounds: TournamentRound[]
  prizes: TournamentPrize[]
}

/** The fields an admin sets (mirrors service.TournamentEditionInput). */
export interface TournamentFields {
  title: string
  /** RFC 3339. */
  starts_at: string
  registration_opens_at: string | null
  capacity: number
  round_minutes: number
  no_show_minutes: number
  reminder_minutes_before: number
  draw_minutes_before: number
  prize_champion_coins: number
  prize_champion_data_gb: number
  prize_finalist_coins: number
  prize_semi_coins: number
  prize_semi_badge: boolean
}

/** Same limits as the server; the server stays the authority. */
export const TOURNAMENT_LIMITS = { title: 80, roundMin: 5, roundMax: 240 }

export const TOURNAMENT_DEFAULTS = {
  capacity: 16,
  round_minutes: 30,
  no_show_minutes: 5,
  reminder_minutes_before: 10,
  draw_minutes_before: 5,
  prize_champion_coins: 1000,
  prize_champion_data_gb: 30,
  prize_finalist_coins: 500,
  prize_semi_coins: 200,
  prize_semi_badge: true,
}

/** An edition is editable (and cancellable) until it is finished or cancelled; only a scheduled one keeps its seats open. */
export const canEditTournament = (e: Pick<TournamentEdition, 'state'>): boolean => e.state === 'scheduled'
export const canCancelTournament = (e: Pick<TournamentEdition, 'state'>): boolean =>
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

const KEY = ['admin', 'tournament']

export function useTournaments() {
  return useQuery({
    queryKey: [...KEY, 'list'],
    queryFn: ({ signal }) => api<TournamentEdition[]>('/tournaments', { signal }),
  })
}

export function useTournament(id: string) {
  return useQuery({
    queryKey: [...KEY, 'detail', id],
    queryFn: ({ signal }) => api<TournamentDetail>(`/tournaments/${encodeURIComponent(id)}`, { signal }),
    // A running night changes by itself.
    refetchInterval: (q) => {
      const s = q.state.data?.edition.state
      return s === 'drawn' || s === 'running' ? 15_000 : false
    },
  })
}

export type TournamentAction =
  | { type: 'create'; fields: TournamentFields; reason: string }
  | { type: 'update'; id: string; fields: TournamentFields; reason: string }
  | { type: 'cancel'; id: string; reason: string }
  | { type: 'remove'; id: string; userId: string; reason: string }
  | { type: 'paid'; id: string; userId: string; reason: string }

function request(a: TournamentAction): Promise<unknown> {
  switch (a.type) {
    case 'create':
      return api('/tournaments', { method: 'POST', body: { ...a.fields, reason: a.reason } })
    case 'update':
      return api(`/tournaments/${a.id}`, { method: 'PUT', body: { ...a.fields, reason: a.reason } })
    case 'cancel':
      return api(`/tournaments/${a.id}/cancel`, { method: 'POST', body: { reason: a.reason } })
    case 'remove':
      return api(`/tournaments/${a.id}/players/${a.userId}/remove`, { method: 'POST', body: { reason: a.reason } })
    case 'paid':
      return api(`/tournaments/${a.id}/prizes/${a.userId}/paid`, { method: 'POST', body: { reason: a.reason } })
  }
}

export function useTournamentAction() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: request,
    onSettled: () => void qc.invalidateQueries({ queryKey: KEY }),
  })
}
