import { keepPreviousData, useQuery } from '@tanstack/react-query'
import { api } from './api'
import { iranDay, type MatchRange } from './matches'

// Group rooms «اتاق» (Phase 31). The API calls them `party`.

export const ROOMS_PAGE_SIZE = 25
/** The live list is re-read this often while the page is open. */
export const ROOMS_LIVE_REFRESH_MS = 10_000

export type RoomMode = 'race' | 'elimination'
export type RoomVisibility = 'public' | 'private'
/** What a stored match can be: no «waiting» (a room that never started is not stored). */
export type RoomMatchStatus = 'active' | 'finished' | 'abandoned'
/** What a room in memory can be. */
export type RoomLiveStatus = 'waiting' | 'active' | 'finished'
export type OutReason = 'timeout' | 'left' | 'afk'

export interface RoomListParams {
  q: string
  mode: RoomMode | 'all'
  visibility: RoomVisibility | 'all'
  status: RoomMatchStatus | 'all'
  range: MatchRange
  page: number
}

export interface RoomPlayer {
  user_id: string
  username: string
  seat: number
  /** null = no rank: a race leaver, or anybody in a match that did not finish. */
  place: number | null
  /** Race only: what was left to go. */
  final_count: number | null
  out_reason: OutReason | ''
  fee_paid: number
  /** The prize, or the fee given back when the match was abandoned. */
  payout: number
  paid_at: string | null
}

export type BotLevel = 'easy' | 'medium' | 'hard'

/** A bot the host seated: no account and no coins, but it takes a place. */
export interface RoomBot {
  id: string
  name: string
  level: BotLevel
  seat: number
  place: number | null
  final_count: number | null
  out_reason: OutReason | ''
}

export interface RoomMatchItem {
  id: string
  mode: RoomMode
  visibility: RoomVisibility
  status: RoomMatchStatus
  entry_fee: number
  host_id: string
  host_name: string
  /** Empty = no winner: abandoned, still running, or a bot came first. */
  winner_id: string
  winner_name: string
  started_at: string
  ended_at: string | null
  duration_sec: number | null
  chain_length: number
  /** Fee × the people who started; bots pay nothing. */
  pot: number
  paid_out: number
  players: RoomPlayer[]
  bots: RoomBot[]
}

export interface RoomMatchPage {
  items: RoomMatchItem[]
  total: number
  page: number
  page_size: number
}

export interface RoomSettings {
  mode: RoomMode
  seats: number
  fee: number
  turn_sec: number
  drop_ms: number
  floor_sec: number
  target: number
  /** rule → its letter; only the rules that were on. */
  rules: Record<string, string>
}

export interface RoomWord {
  player_id: string
  username: string
  word: string
}

export interface RoomMatchDetail extends RoomMatchItem {
  settings: RoomSettings
  chain: RoomWord[]
}

export interface LiveRoom {
  /** Empty for a private room: nothing here can get anyone in. */
  room_id: string
  visibility: RoomVisibility
  mode: RoomMode
  status: RoomLiveStatus
  host_name: string
  /** People seated while waiting; people who started once a game exists. */
  players: number
  /** Bots beside them. */
  bots: number
  /** People still in the game. */
  alive: number
  connected: number
  seats: number
  fee: number
  pot: number
  /** 0 until the game starts. */
  round: number
  created_at: string
}

export interface RoomsLive {
  generated_at: string
  rooms: number
  waiting: number
  active: number
  finished: number
  players: number
  connected: number
  list: LiveRoom[]
}

function listQuery(p: RoomListParams): string {
  const qs = new URLSearchParams()
  if (p.q) qs.set('q', p.q)
  if (p.mode !== 'all') qs.set('mode', p.mode)
  if (p.visibility !== 'all') qs.set('visibility', p.visibility)
  if (p.status !== 'all') qs.set('status', p.status)
  if (p.range !== 'all') {
    qs.set('from', iranDay(p.range === 'today' ? 0 : p.range === '7d' ? 6 : 29))
    qs.set('to', iranDay(0))
  }
  qs.set('page', String(p.page))
  qs.set('page_size', String(ROOMS_PAGE_SIZE))
  return qs.toString()
}

export function useRoomsLive() {
  return useQuery({
    queryKey: ['admin', 'rooms', 'live'],
    queryFn: ({ signal }) => api<RoomsLive>('/party/live', { signal }),
    refetchInterval: ROOMS_LIVE_REFRESH_MS,
  })
}

export function useRoomMatches(params: RoomListParams) {
  return useQuery({
    queryKey: ['admin', 'rooms', 'list', params],
    queryFn: ({ signal }) => api<RoomMatchPage>(`/party/matches?${listQuery(params)}`, { signal }),
    placeholderData: keepPreviousData,
  })
}

export function useRoomMatch(id: string) {
  return useQuery({
    queryKey: ['admin', 'rooms', 'detail', id],
    queryFn: ({ signal }) => api<RoomMatchDetail>(`/party/matches/${encodeURIComponent(id)}`, { signal }),
  })
}
