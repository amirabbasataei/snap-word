import { ArrowRight } from 'lucide-react'
import { Link, useParams } from 'react-router-dom'
import { Badge } from '@/components/ui/Badge'
import { Button } from '@/components/ui/Button'
import { Card, CardBody, CardHeader } from '@/components/ui/Card'
import { type Column, DataTable } from '@/components/ui/DataTable'
import { Skeleton } from '@/components/ui/Skeleton'
import { ApiError, messageOf } from '@/lib/errors'
import { formatJalaliDateTime, formatNumber, formatSignedNumber } from '@/lib/fa'
import { useRoomMatch, type RoomBot, type RoomMatchDetail, type RoomPlayer } from '@/lib/rooms'
import { formatDuration } from './matches/parts'
import { NotFound } from './NotFound'
import { BOT_LEVEL_LABEL, MODE_LABEL, MatchStatusBadge, OUT_LABEL, RULE_LABEL, VisibilityBadge, placeText } from './rooms/parts'

export function RoomDetail() {
  const { id = '' } = useParams()
  const query = useRoomMatch(id)

  if (query.isPending) {
    return (
      <div className="space-y-4" aria-busy>
        <BackLink />
        <Skeleton className="h-28 w-full" />
        <Skeleton className="h-48 w-full" />
      </div>
    )
  }
  if (query.isError) {
    if (query.error instanceof ApiError && query.error.status === 404) return <NotFound />
    return (
      <div className="space-y-4">
        <BackLink />
        <Card>
          <div role="alert" className="flex flex-col items-center gap-3 px-4 py-12 text-center">
            <p className="text-sm text-pink">{messageOf(query.error)}</p>
            <Button variant="secondary" size="sm" onClick={() => void query.refetch()}>تلاش دوباره</Button>
          </div>
        </Card>
      </div>
    )
  }
  return <Loaded match={query.data} />
}

function BackLink() {
  return (
    <Link to="/rooms" className="inline-flex items-center gap-1.5 text-sm text-muted hover:text-text">
      <ArrowRight className="size-4" aria-hidden />
      اتاق‌ها
    </Link>
  )
}

function Fact({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex items-baseline justify-between gap-4 border-b border-border py-2.5 last:border-0">
      <dt className="shrink-0 text-sm text-muted">{label}</dt>
      <dd className="tabular min-w-0 break-words text-end text-sm text-text">{children}</dd>
    </div>
  )
}

function UserLink({ id, name }: { id: string; name: string }) {
  if (id === '') return <>—</>
  return <Link to={`/users/${id}`} className="hover:text-blue">{name || 'بدون نام'}</Link>
}

function Loaded({ match: m }: { match: RoomMatchDetail }) {
  const abandoned = m.status === 'abandoned'
  const running = m.status === 'active'
  const race = m.mode === 'race'
  const rules = Object.entries(m.settings.rules ?? {})
  const winningBot = m.status === 'finished' ? m.bots.find((b) => b.place === 1) : undefined
  const names = new Map(m.players.map((p) => [p.user_id, p.username]))

  const columns: Column<RoomPlayer>[] = [
    {
      key: 'place',
      header: 'رتبه',
      cell: (p) => (p.place != null ? <b>{placeText(p, m.status)}</b> : <span className="text-muted">{placeText(p, m.status)}</span>),
    },
    { key: 'player', header: 'بازیکن', cell: (p) => <UserLink id={p.user_id} name={p.username} /> },
    { key: 'seat', header: 'صندلی', className: 'hidden sm:table-cell', cell: (p) => formatNumber(p.seat + 1) },
    {
      key: 'out',
      header: 'خروج',
      cell: (p) => (p.out_reason !== '' ? <Badge tone="orange">{OUT_LABEL[p.out_reason] ?? p.out_reason}</Badge> : '—'),
    },
    ...(race
      ? [{ key: 'count', header: 'باقی‌مانده تا صفر', className: 'hidden md:table-cell', cell: (p: RoomPlayer) => (p.final_count != null ? formatNumber(p.final_count) : '—') }]
      : []),
    { key: 'fee', header: 'ورودی پرداختی', cell: (p) => `${formatNumber(p.fee_paid)} سکه` },
    {
      key: 'payout',
      header: abandoned ? 'ورودی برگشتی' : 'دریافتی',
      cell: (p) => (running ? '—' : `${formatNumber(p.payout)} سکه`),
    },
    {
      key: 'net',
      header: 'خالص',
      className: 'hidden sm:table-cell',
      cell: (p) => (running ? '—' : <span className={p.payout - p.fee_paid < 0 ? 'text-pink' : p.payout - p.fee_paid > 0 ? 'text-green' : 'text-muted'}>{formatSignedNumber(p.payout - p.fee_paid)}</span>),
    },
  ]

  const botColumns: Column<RoomBot>[] = [
    {
      key: 'place',
      header: 'رتبه',
      cell: (b) => (b.place != null ? <b>{placeText(b, m.status)}</b> : <span className="text-muted">{placeText(b, m.status)}</span>),
    },
    { key: 'bot', header: 'ربات', cell: (b) => b.name },
    { key: 'level', header: 'سطح', cell: (b) => <Badge>{BOT_LEVEL_LABEL[b.level] ?? b.level}</Badge> },
    { key: 'seat', header: 'صندلی', className: 'hidden sm:table-cell', cell: (b) => formatNumber(b.seat + 1) },
    {
      key: 'out',
      header: 'خروج',
      cell: (b) => (b.out_reason !== '' ? <Badge tone="orange">{OUT_LABEL[b.out_reason] ?? b.out_reason}</Badge> : '—'),
    },
    ...(race
      ? [{ key: 'count', header: 'باقی‌مانده تا صفر', className: 'hidden md:table-cell', cell: (b: RoomBot) => (b.final_count != null ? formatNumber(b.final_count) : '—') }]
      : []),
  ]

  return (
    <div className="space-y-6">
      <BackLink />
      <div className="flex flex-wrap items-center gap-3">
        <h1 className="text-xl font-semibold text-text">اتاق {MODE_LABEL[m.mode] ?? m.mode}</h1>
        <MatchStatusBadge status={m.status} />
        <VisibilityBadge visibility={m.visibility} />
      </div>

      {abandoned && (
        <p role="note" className="rounded-lg border border-orange px-3 py-2 text-sm text-orange">
          این بازی وسط راه رها شد (سرور دوباره بالا آمد). رتبه‌ای ثبت نشده و ورودی همهٔ بازیکنان برگردانده شده است.
        </p>
      )}
      {running && (
        <p role="note" className="rounded-lg border border-border px-3 py-2 text-sm text-muted">
          بازی هنوز در جریان است. رتبه‌ها و جایزه‌ها بعد از پایان ثبت می‌شوند.
        </p>
      )}

      <Card>
        <CardHeader title="بازیکنان" />
        <DataTable columns={columns} rows={m.players} rowKey={(p) => p.user_id} emptyText="بازیکنی ثبت نشده است." />
      </Card>

      {m.bots.length > 0 && (
        <Card>
          <CardHeader title="ربات‌ها" />
          <p className="border-b border-border px-4 py-3 text-xs text-muted">
            میزبان جاهای خالی را با ربات پر کرده است. ربات ورودی نمی‌دهد و جایزه نمی‌گیرد؛ جایزه بین بهترین بازیکنان تقسیم می‌شود.
          </p>
          <DataTable columns={botColumns} rows={m.bots} rowKey={(b) => b.id} emptyText="رباتی ثبت نشده است." />
        </Card>
      )}

      <div className="grid gap-4 lg:grid-cols-2">
        <Card>
          <CardHeader title="مشخصات" />
          <CardBody>
            <dl>
              <Fact label="شروع">{formatJalaliDateTime(m.started_at)}</Fact>
              <Fact label="پایان">{m.ended_at ? formatJalaliDateTime(m.ended_at) : '—'}</Fact>
              <Fact label="مدت">{formatDuration(m.duration_sec)}</Fact>
              <Fact label="میزبان"><UserLink id={m.host_id} name={m.host_name} /></Fact>
              <Fact label="برنده">{m.winner_id !== '' ? <UserLink id={m.winner_id} name={m.winner_name} /> : (winningBot?.name ?? '—')}</Fact>
              <Fact label="ورودی هر نفر">{m.entry_fee > 0 ? `${formatNumber(m.entry_fee)} سکه` : 'رایگان'}</Fact>
              <Fact label="مجموع ورودی‌ها">{formatNumber(m.pot)} سکه</Fact>
              <Fact label={abandoned ? 'برگردانده‌شده' : 'پرداخت‌شده'}>{running ? '—' : `${formatNumber(m.paid_out)} سکه`}</Fact>
              <Fact label="تعداد کلمه">{formatNumber(m.chain_length)}</Fact>
              <Fact label="شناسه"><span dir="ltr" className="inline-block text-xs text-muted">{m.id}</span></Fact>
            </dl>
          </CardBody>
        </Card>
        <Card>
          <CardHeader title="تنظیمات اتاق" />
          <CardBody>
            <dl>
              <Fact label="حالت">{MODE_LABEL[m.settings.mode] ?? m.settings.mode}</Fact>
              <Fact label="جای نشستن">{formatNumber(m.settings.seats)}</Fact>
              <Fact label="زمان هر نوبت">{formatNumber(m.settings.turn_sec)} ثانیه</Fact>
              <Fact label="کاهش زمان در هر دور">{formatNumber(m.settings.drop_ms)} هزارم ثانیه</Fact>
              <Fact label="کمترین زمان نوبت">{formatNumber(m.settings.floor_sec)} ثانیه</Fact>
              {race && <Fact label="شمارش اولیه">{formatNumber(m.settings.target)}</Fact>}
              <Fact label="قانون‌های حرف">
                {rules.length === 0 ? (
                  'بدون قانون'
                ) : (
                  <span className="flex flex-wrap justify-end gap-1.5">
                    {rules.map(([rule, letter]) => (
                      <Badge key={rule}>{RULE_LABEL[rule] ?? rule}: {letter}</Badge>
                    ))}
                  </span>
                )}
              </Fact>
            </dl>
          </CardBody>
        </Card>
      </div>

      <Card>
        <CardHeader title="زنجیر کلمه‌ها" />
        <CardBody>
          {m.chain.length === 0 ? (
            <p className="text-sm text-muted">زنجیری ذخیره نشده است (بازی پیش از اولین کلمه تمام شد، رها شد یا هنوز در جریان است).</p>
          ) : (
            <ol className="flex flex-wrap gap-2" aria-label="زنجیر کلمه‌ها">
              {m.chain.map((w, i) => (
                <li key={`${i}-${w.word}`} className="inline-flex items-center gap-1.5 rounded-lg border border-border bg-raised px-2.5 py-1 text-sm text-text">
                  <span className="tabular text-xs text-muted">{formatNumber(i + 1)}</span>
                  {w.word}
                  <span className="text-xs text-muted">{w.username || names.get(w.player_id) || ''}</span>
                </li>
              ))}
            </ol>
          )}
        </CardBody>
      </Card>
    </div>
  )
}
