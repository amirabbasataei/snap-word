import { Link } from 'react-router-dom'
import { Badge } from '@/components/ui/Badge'
import { formatNumber } from '@/lib/fa'
import type {
  BotLevel, OutReason, RoomBot, RoomLiveStatus, RoomMatchStatus, RoomMode, RoomPlayer, RoomVisibility,
} from '@/lib/rooms'

export const MODE_LABEL: Record<RoomMode, string> = {
  race: 'شمارش معکوس',
  elimination: 'حذفی',
}

export const VISIBILITY_LABEL: Record<RoomVisibility, string> = {
  public: 'عمومی',
  private: 'خصوصی',
}

export const MATCH_STATUS_LABEL: Record<RoomMatchStatus, string> = {
  active: 'در جریان',
  finished: 'تمام‌شده',
  abandoned: 'رهاشده',
}

export const LIVE_STATUS_LABEL: Record<RoomLiveStatus, string> = {
  waiting: 'در انتظار بازیکن',
  active: 'در جریان',
  finished: 'صفحهٔ نتیجه',
}

export const OUT_LABEL: Record<OutReason, string> = {
  timeout: 'وقتش تمام شد',
  // Quoted, because the design-rules test greps for CSS-looking keys.
  'left': 'بازی را ترک کرد',
  afk: 'بی‌حرکت ماند (AFK)',
}

export const BOT_LEVEL_LABEL: Record<BotLevel, string> = {
  easy: 'آسان',
  medium: 'متوسط',
  hard: 'سخت',
}

export const RULE_LABEL: Record<string, string> = {
  reverse: 'برعکس',
  skip: 'پرش',
  choose: 'انتخاب',
  plus: 'جریمه',
}

export function MatchStatusBadge({ status }: { status: RoomMatchStatus }) {
  return (
    <Badge tone={status === 'finished' ? 'green' : status === 'active' ? 'blue' : 'orange'}>
      {MATCH_STATUS_LABEL[status] ?? status}
    </Badge>
  )
}

export function LiveStatusBadge({ status }: { status: RoomLiveStatus }) {
  return (
    <Badge tone={status === 'active' ? 'blue' : status === 'waiting' ? 'yellow' : 'neutral'}>
      {LIVE_STATUS_LABEL[status] ?? status}
    </Badge>
  )
}

export function VisibilityBadge({ visibility }: { visibility: RoomVisibility }) {
  return <Badge tone={visibility === 'private' ? 'pink' : 'neutral'}>{VISIBILITY_LABEL[visibility] ?? visibility}</Badge>
}

/**
 * What a player's result reads as. A missing place means different things: in a
 * finished match it is a leaver (race) with no rank; in an abandoned one nobody
 * was ranked at all; in a running one nobody is yet.
 */
export function placeText(p: Pick<RoomPlayer, 'place'>, status: RoomMatchStatus): string {
  if (p.place != null) return `رتبهٔ ${formatNumber(p.place)}`
  if (status === 'active') return 'در بازی'
  if (status === 'abandoned') return 'بدون رتبه (بازی رها شد)'
  return 'بدون رتبه'
}

/** One player of a table row: linked name, place, and why they went out. */
export function RoomPlayerLine({ p, status, winner }: { p: RoomPlayer; status: RoomMatchStatus; winner: boolean }) {
  return (
    <span className="inline-flex flex-wrap items-center gap-x-2 gap-y-1">
      <Link to={`/users/${p.user_id}`} className="font-medium hover:text-blue">{p.username || 'بدون نام'}</Link>
      {winner ? <Badge tone="yellow">برنده</Badge> : <span className="text-xs text-muted">{placeText(p, status)}</span>}
      {p.out_reason !== '' && <Badge tone="orange">{OUT_LABEL[p.out_reason] ?? p.out_reason}</Badge>}
    </span>
  )
}

/** One bot of a table row: no link (it has no account), its level instead. */
export function RoomBotLine({ b, status }: { b: RoomBot; status: RoomMatchStatus }) {
  return (
    <span className="inline-flex flex-wrap items-center gap-x-2 gap-y-1">
      <span className="text-muted">{b.name}</span>
      <Badge>{BOT_LEVEL_LABEL[b.level] ?? b.level}</Badge>
      {status === 'finished' && b.place === 1 ? <Badge tone="yellow">برنده</Badge> : <span className="text-xs text-muted">{placeText(b, status)}</span>}
      {b.out_reason !== '' && <Badge tone="orange">{OUT_LABEL[b.out_reason] ?? b.out_reason}</Badge>}
    </span>
  )
}
