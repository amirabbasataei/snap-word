import { RefreshCw, Search } from 'lucide-react'
import { useEffect, useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { Badge } from '@/components/ui/Badge'
import { Button } from '@/components/ui/Button'
import { Card, CardHeader } from '@/components/ui/Card'
import { DataTable, type Column } from '@/components/ui/DataTable'
import { Input } from '@/components/ui/Input'
import { Select } from '@/components/ui/Select'
import { messageOf } from '@/lib/errors'
import { formatJalaliDateTime, formatNumber, toFa } from '@/lib/fa'
import type { MatchRange } from '@/lib/matches'
import {
  ROOMS_LIVE_REFRESH_MS, ROOMS_PAGE_SIZE, useRoomMatches, useRoomsLive,
  type LiveRoom, type RoomListParams, type RoomMatchItem, type RoomMatchStatus, type RoomMode, type RoomVisibility,
} from '@/lib/rooms'
import { useRoomsStatus } from '@/lib/settings'
import { formatDuration } from './matches/parts'
import {
  LiveStatusBadge, MATCH_STATUS_LABEL, MatchStatusBadge, MODE_LABEL, RoomBotLine, RoomPlayerLine, VISIBILITY_LABEL, VisibilityBadge,
} from './rooms/parts'

const MODES: { value: RoomMode | 'all'; label: string }[] = [
  { value: 'all', label: 'همهٔ حالت‌ها' },
  ...(Object.entries(MODE_LABEL) as [RoomMode, string][]).map(([value, label]) => ({ value, label })),
]
const VISIBILITIES: { value: RoomVisibility | 'all'; label: string }[] = [
  { value: 'all', label: 'عمومی و خصوصی' },
  ...(Object.entries(VISIBILITY_LABEL) as [RoomVisibility, string][]).map(([value, label]) => ({ value, label })),
]
const STATUSES: { value: RoomMatchStatus | 'all'; label: string }[] = [
  { value: 'all', label: 'همهٔ وضعیت‌ها' },
  ...(Object.entries(MATCH_STATUS_LABEL) as [RoomMatchStatus, string][]).map(([value, label]) => ({ value, label })),
]
const RANGES: { value: MatchRange; label: string }[] = [
  { value: 'all', label: 'همهٔ زمان‌ها' },
  { value: 'today', label: 'امروز' },
  { value: '7d', label: '۷ روز اخیر' },
  { value: '30d', label: '۳۰ روز اخیر' },
]

/** Parses the URL into list params, falling back to the defaults for anything unknown. */
export function roomParamsFromUrl(sp: URLSearchParams): RoomListParams {
  const mode = sp.get('mode') as RoomMode | 'all' | null
  const visibility = sp.get('visibility') as RoomVisibility | 'all' | null
  const status = sp.get('status') as RoomMatchStatus | 'all' | null
  const range = sp.get('range') as MatchRange | null
  const page = Number(sp.get('page'))
  return {
    q: sp.get('q') ?? '',
    mode: mode && MODES.some((m) => m.value === mode) ? mode : 'all',
    visibility: visibility && VISIBILITIES.some((v) => v.value === visibility) ? visibility : 'all',
    status: status && STATUSES.some((s) => s.value === status) ? status : 'all',
    range: range && RANGES.some((r) => r.value === range) ? range : 'all',
    page: Number.isInteger(page) && page > 0 ? page : 1,
  }
}

export function Rooms() {
  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div>
          <h1 className="text-xl font-semibold text-text">اتاق‌ها</h1>
          <p className="text-xs text-muted">
            اتاق‌های گروهی (۳ تا ۶ نفره): آنچه همین الان روی سرور باز است و بازی‌هایی که شروع شده‌اند. اتاقی که هیچ‌وقت شروع نشود ذخیره نمی‌شود.
          </p>
        </div>
        <SwitchState />
      </div>
      <LiveSection />
      <MatchesSection />
    </div>
  )
}

function SwitchState() {
  const q = useRoomsStatus()
  if (!q.data) return null
  return (
    <Link to="/settings" className="inline-flex items-center gap-2 text-sm text-muted hover:text-text">
      <Badge tone={q.data.enabled ? 'green' : 'orange'}>{q.data.enabled ? 'اتاق‌ها باز است' : 'اتاق‌ها بسته است'}</Badge>
      تنظیمات
    </Link>
  )
}

// ── Live ──────────────────────────────────────────────────────────────────

function LiveSection() {
  const query = useRoomsLive()
  const s = query.data

  const columns: Column<LiveRoom>[] = [
    {
      key: 'room',
      header: 'اتاق',
      cell: (r) => (
        <div>
          <span className="block font-medium">{MODE_LABEL[r.mode] ?? r.mode}</span>
          <span className="mt-1 block"><VisibilityBadge visibility={r.visibility} /></span>
        </div>
      ),
    },
    { key: 'host', header: 'میزبان', cell: (r) => r.host_name || '—' },
    {
      key: 'players',
      header: 'بازیکنان',
      cell: (r) => (
        <span title={`${toFa(r.connected)} متصل`}>
          {formatNumber(r.status === 'waiting' ? r.players : r.alive)} از {formatNumber(r.seats)}
          {r.status !== 'waiting' && r.alive < r.players && (
            <span className="text-xs text-muted"> · {formatNumber(r.players - r.alive)} بیرون</span>
          )}
          {r.bots > 0 && <span className="text-xs text-muted"> · {formatNumber(r.bots)} ربات</span>}
        </span>
      ),
    },
    { key: 'status', header: 'وضعیت', cell: (r) => <LiveStatusBadge status={r.status} /> },
    { key: 'round', header: 'دور', className: 'hidden sm:table-cell', cell: (r) => (r.round > 0 ? formatNumber(r.round) : '—') },
    { key: 'fee', header: 'ورودی', className: 'hidden md:table-cell', cell: (r) => (r.fee > 0 ? `${formatNumber(r.fee)} سکه` : 'رایگان') },
    { key: 'pot', header: 'مجموع ورودی', className: 'hidden md:table-cell', cell: (r) => (r.pot > 0 ? `${formatNumber(r.pot)} سکه` : '—') },
    { key: 'created', header: 'ساخته‌شده', className: 'hidden lg:table-cell', cell: (r) => formatJalaliDateTime(r.created_at) },
  ]

  return (
    <Card>
      <CardHeader
        title="اتاق‌های زنده"
        actions={
          <>
            <span className="hidden text-xs text-muted sm:inline">
              {s ? `${formatJalaliDateTime(s.generated_at)} · ` : ''}تازه‌سازی خودکار هر {toFa(ROOMS_LIVE_REFRESH_MS / 1000)} ثانیه
            </span>
            <Button variant="secondary" size="sm" onClick={() => void query.refetch()} disabled={query.isFetching} aria-label="تازه‌سازی اتاق‌های زنده">
              <RefreshCw className={query.isFetching ? 'size-4 animate-spin' : 'size-4'} aria-hidden />
            </Button>
          </>
        }
      />
      {s && (
        <dl className="grid grid-cols-2 gap-3 border-b border-border p-4 text-sm sm:grid-cols-5">
          <Count label="اتاق باز" value={s.rooms} />
          <Count label="در انتظار بازیکن" value={s.waiting} />
          <Count label="در جریان" value={s.active} />
          <Count label="بازیکن در اتاق‌ها" value={s.players} />
          <Count label="اتصال باز" value={s.connected} />
        </dl>
      )}
      <DataTable
        columns={columns}
        rows={s?.list}
        rowKey={(r) => r.room_id || `${r.created_at}-${r.host_name}`}
        loading={query.isPending}
        error={query.isError && !s ? messageOf(query.error) : null}
        onRetry={() => void query.refetch()}
        emptyText="الان اتاقی باز نیست."
      />
    </Card>
  )
}

function Count({ label, value }: { label: string; value: number }) {
  return (
    <div>
      <dt className="text-xs text-muted">{label}</dt>
      <dd className="tabular text-lg font-semibold text-text">{formatNumber(value)}</dd>
    </div>
  )
}

// ── Finished and abandoned matches ────────────────────────────────────────

function MatchesSection() {
  const [sp, setSp] = useSearchParams()
  const params = roomParamsFromUrl(sp)
  const [text, setText] = useState(params.q)
  useEffect(() => setText(params.q), [params.q])

  // Debounce typing into the URL; a new search always returns to page 1.
  useEffect(() => {
    if (text.trim() === params.q) return
    const t = setTimeout(() => update({ q: text.trim(), page: 1 }), 350)
    return () => clearTimeout(t)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [text])

  function update(patch: Partial<RoomListParams>) {
    const next = { ...params, ...patch }
    const qs = new URLSearchParams()
    if (next.q) qs.set('q', next.q)
    if (next.mode !== 'all') qs.set('mode', next.mode)
    if (next.visibility !== 'all') qs.set('visibility', next.visibility)
    if (next.status !== 'all') qs.set('status', next.status)
    if (next.range !== 'all') qs.set('range', next.range)
    if (next.page > 1) qs.set('page', String(next.page))
    setSp(qs, { replace: true })
  }

  const query = useRoomMatches(params)
  const filtered = params.q !== '' || params.mode !== 'all' || params.visibility !== 'all' || params.status !== 'all' || params.range !== 'all'

  const columns: Column<RoomMatchItem>[] = [
    {
      key: 'at',
      header: 'زمان',
      cell: (m) => (
        <Link to={`/rooms/${m.id}`} className="tabular block hover:text-blue" aria-label={`جزئیات بازی ${formatJalaliDateTime(m.started_at)}`}>
          {formatJalaliDateTime(m.started_at)}
        </Link>
      ),
    },
    {
      key: 'mode',
      header: 'حالت',
      cell: (m) => (
        <div>
          <span className="block">{MODE_LABEL[m.mode] ?? m.mode}</span>
          <span className="mt-1 flex flex-wrap gap-1">
            <VisibilityBadge visibility={m.visibility} />
            <span className="sm:hidden"><MatchStatusBadge status={m.status} /></span>
          </span>
        </div>
      ),
    },
    {
      key: 'players',
      header: 'بازیکنان',
      cell: (m) => (
        <ul className="space-y-1">
          {m.players.map((p) => (
            <li key={p.user_id}>
              <RoomPlayerLine p={p} status={m.status} winner={m.status === 'finished' && p.place === 1} />
            </li>
          ))}
          {m.bots.map((b) => (
            <li key={b.id}><RoomBotLine b={b} status={m.status} /></li>
          ))}
        </ul>
      ),
    },
    { key: 'status', header: 'وضعیت', className: 'hidden sm:table-cell', cell: (m) => <MatchStatusBadge status={m.status} /> },
    { key: 'fee', header: 'ورودی', className: 'hidden md:table-cell', cell: (m) => (m.entry_fee > 0 ? `${formatNumber(m.entry_fee)} سکه` : 'رایگان') },
    { key: 'chain', header: 'کلمه', className: 'hidden md:table-cell', cell: (m) => (m.chain_length > 0 ? formatNumber(m.chain_length) : '—') },
    { key: 'duration', header: 'مدت', className: 'hidden lg:table-cell', cell: (m) => formatDuration(m.duration_sec) },
  ]

  return (
    <Card>
      <CardHeader title="بازی‌ها" />
      <div className="flex flex-wrap items-end gap-3 border-b border-border p-4">
        <div className="min-w-56 flex-1">
          <Input
            aria-label="جستجوی بازی اتاق"
            placeholder="نام بازیکن، شناسهٔ کاربر یا بازی…"
            value={text}
            onChange={(e) => setText(e.target.value)}
            startAdornment={<Search className="size-4" aria-hidden />}
            autoComplete="off"
          />
        </div>
        <Select label="حالت" value={params.mode} onValueChange={(v) => update({ mode: v as RoomMode | 'all', page: 1 })} options={MODES} />
        <Select label="نمایش" value={params.visibility} onValueChange={(v) => update({ visibility: v as RoomVisibility | 'all', page: 1 })} options={VISIBILITIES} />
        <Select label="وضعیت" value={params.status} onValueChange={(v) => update({ status: v as RoomMatchStatus | 'all', page: 1 })} options={STATUSES} />
        <Select label="بازه" value={params.range} onValueChange={(v) => update({ range: v as MatchRange, page: 1 })} options={RANGES} />
      </div>
      <DataTable
        columns={columns}
        rows={query.data?.items}
        rowKey={(m) => m.id}
        loading={query.isPending}
        error={query.isError ? messageOf(query.error) : null}
        onRetry={() => void query.refetch()}
        emptyText={filtered ? 'بازی‌ای با این مشخصات پیدا نشد.' : 'هنوز بازی گروهی‌ای شروع نشده است.'}
        page={params.page}
        pageSize={ROOMS_PAGE_SIZE}
        total={query.data?.total}
        onPageChange={(page) => update({ page })}
      />
    </Card>
  )
}
