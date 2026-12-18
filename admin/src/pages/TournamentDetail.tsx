import { ArrowRight, Ban, Check, Pencil, UserMinus } from 'lucide-react'
import { useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { useAuth } from '@/auth/AuthContext'
import { Badge } from '@/components/ui/Badge'
import { Button } from '@/components/ui/Button'
import { Card, CardBody, CardHeader } from '@/components/ui/Card'
import { ReasonDialog } from '@/components/ui/ReasonDialog'
import { Skeleton } from '@/components/ui/Skeleton'
import { useToast } from '@/components/ui/Toast'
import { roleAtLeast } from '@/layout/nav'
import { ApiError, messageOf } from '@/lib/errors'
import { formatJalaliDateTime, formatNumber, toFa } from '@/lib/fa'
import {
  canCancelTournament, canEditTournament, useTournament, useTournamentAction,
  type TournamentDetail as Detail, type TournamentMatch, type TournamentPlayer, type TournamentPrize,
} from '@/lib/tournament'
import { TournamentFormDialog, RESULT_LABEL, roundLabel, StateBadge, TIER_LABEL, dataPackage } from './tournament/parts'
import { NotFound } from './NotFound'

type Dialog =
  | { kind: 'edit' }
  | { kind: 'cancel' }
  | { kind: 'remove'; player: TournamentPlayer }
  | { kind: 'paid'; prize: TournamentPrize }

export function TournamentDetail() {
  const { id = '' } = useParams()
  const query = useTournament(id)

  if (query.isPending) {
    return (
      <div className="space-y-4" aria-busy>
        <BackLink />
        <Skeleton className="h-28 w-full" />
        <Skeleton className="h-64 w-full" />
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
  return <Loaded detail={query.data} />
}

function BackLink() {
  return (
    <Link to="/tournament" className="inline-flex items-center gap-1.5 text-sm text-muted hover:text-text">
      <ArrowRight className="size-4" aria-hidden />
      تورنمنت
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

function Loaded({ detail }: { detail: Detail }) {
  const { admin } = useAuth()
  const canAct = admin ? roleAtLeast(admin.role, 'operator') : false
  const act = useTournamentAction()
  const { toast } = useToast()
  const [dialog, setDialog] = useState<Dialog | null>(null)
  const e = detail.edition
  const onRemove = canAct && canEditTournament(e) ? (player: TournamentPlayer) => setDialog({ kind: 'remove', player }) : undefined

  return (
    <div className="space-y-6">
      <BackLink />
      <div className="flex flex-wrap items-center gap-3">
        <h1 className="text-xl font-semibold text-text">{e.title}</h1>
        <StateBadge state={e.state} />
        {canAct && (
          <div className="ms-auto flex gap-2">
            {canEditTournament(e) && (
              <Button size="sm" variant="secondary" onClick={() => setDialog({ kind: 'edit' })}>
                <Pencil className="size-4" aria-hidden />
                ویرایش
              </Button>
            )}
            {canCancelTournament(e) && (
              <Button size="sm" variant="danger" onClick={() => setDialog({ kind: 'cancel' })}>
                <Ban className="size-4" aria-hidden />
                لغو تورنمنت
              </Button>
            )}
          </div>
        )}
      </div>

      <div className="grid gap-6 lg:grid-cols-2">
        <Card>
          <CardHeader title="برنامه" />
          <CardBody>
            <dl>
              <Fact label="باز شدن ثبت‌نام">{e.registration_opens_at ? formatJalaliDateTime(e.registration_opens_at) : 'از همان لحظهٔ ساخت'}</Fact>
              <Fact label="قرعه‌کشی">{formatJalaliDateTime(e.draw_at)} ({formatNumber(e.draw_minutes_before)} دقیقه قبل از شروع)</Fact>
              <Fact label="شروع دور اول">{formatJalaliDateTime(e.starts_at)}</Fact>
              <Fact label="طول هر دور">{formatNumber(e.round_minutes)} دقیقه</Fact>
              <Fact label="مهلت حضور">{formatNumber(e.no_show_minutes)} دقیقه</Fact>
              <Fact label="یادآوری">{formatNumber(e.reminder_minutes_before)} دقیقه قبل از هر دور</Fact>
            </dl>
          </CardBody>
        </Card>
        <Card>
          <CardHeader title="جایزه‌ها" />
          <CardBody>
            <dl>
              <Fact label="قهرمان">
                {formatNumber(e.prize_champion_coins)} سکه{e.prize_champion_data_gb > 0 ? ` + ${dataPackage(e.prize_champion_data_gb)}` : ''}
              </Fact>
              <Fact label="نایب‌قهرمان">{formatNumber(e.prize_finalist_coins)} سکه</Fact>
              <Fact label="هر نیمه‌نهایی">
                {formatNumber(e.prize_semi_coins)} سکه{e.prize_semi_badge ? ' + نشان' : ''}
              </Fact>
              <Fact label="ثبت‌نام‌شده">{formatNumber(e.seated)} از {formatNumber(e.capacity)}{e.waiting > 0 ? ` · ${formatNumber(e.waiting)} در انتظار` : ''}</Fact>
            </dl>
          </CardBody>
        </Card>
      </div>

      {detail.prizes.length > 0 && (
        <Card>
          <CardHeader title="برندگان" />
          <ul className="divide-y divide-border">
            {detail.prizes.map((p) => (
              <PrizeRow key={p.user_id} prize={p} canAct={canAct} onPaid={() => setDialog({ kind: 'paid', prize: p })} />
            ))}
          </ul>
        </Card>
      )}

      {detail.rounds.length > 0 && (
        <Card>
          <CardHeader title="جدول" />
          <div className="divide-y divide-border">
            {detail.rounds.map((r) => (
              <section key={r.size} className="px-5 py-4">
                <h3 className="mb-3 flex flex-wrap items-baseline gap-x-3 text-sm font-semibold text-text">
                  {roundLabel(r.size)}
                  <span className="tabular text-xs font-normal text-muted">
                    {formatJalaliDateTime(r.starts_at)} تا {formatJalaliDateTime(r.ends_at)}
                  </span>
                </h3>
                <ul className="grid gap-2 md:grid-cols-2">
                  {r.matches.map((m) => <MatchRow key={m.idx} m={m} />)}
                </ul>
              </section>
            ))}
          </div>
        </Card>
      )}

      <PlayersCard title="بازیکنان" players={detail.players} empty="هنوز کسی ثبت‌نام نکرده است." onRemove={onRemove} />
      {detail.waiting.length > 0 && <PlayersCard title="لیست انتظار" players={detail.waiting} waiting onRemove={onRemove} />}

      {dialog?.kind === 'edit' && (
        <TournamentFormDialog
          edition={e}
          onClose={() => setDialog(null)}
          onSubmit={async (fields, reason) => {
            await act.mutateAsync({ type: 'update', id: e.id, fields, reason })
            toast({ title: 'تورنمنت ذخیره شد.' })
          }}
        />
      )}
      {dialog?.kind === 'cancel' && (
        <ReasonDialog
          open
          onOpenChange={(o) => !o && setDialog(null)}
          title="لغو تورنمنت"
          description={
            e.state === 'scheduled'
              ? 'ثبت‌نام‌شده‌ها خبردار می‌شوند و تورنمنت برگزار نمی‌شود.'
              : 'جدول همین‌جا می‌ماند و دورهای بعدی برگزار نمی‌شوند. این کار برگشت ندارد.'
          }
          confirmLabel="لغو تورنمنت"
          danger
          requireText={e.title}
          onSubmit={async (reason) => {
            await act.mutateAsync({ type: 'cancel', id: e.id, reason })
            toast({ title: 'تورنمنت لغو شد.' })
          }}
        />
      )}
      {dialog?.kind === 'remove' && (
        <ReasonDialog
          open
          onOpenChange={(o) => !o && setDialog(null)}
          title="حذف بازیکن از تورنمنت"
          description={
            `«${dialog.player.username || 'بدون نام'}» از ${dialog.player.seat > 0 ? 'تورنمنت' : 'لیست انتظار'} حذف می‌شود.`
            + (dialog.player.seat > 0 && detail.waiting.length > 0 ? ' نفر اول لیست انتظار جای او را می‌گیرد.' : '')
            + ' به او پیامی فرستاده نمی‌شود و تا قبل از قرعه‌کشی می‌تواند دوباره ثبت‌نام کند.'
          }
          confirmLabel="حذف بازیکن"
          danger
          onSubmit={async (reason) => {
            await act.mutateAsync({ type: 'remove', id: e.id, userId: dialog.player.user_id, reason })
            toast({ title: 'بازیکن حذف شد.' })
          }}
        />
      )}
      {dialog?.kind === 'paid' && (
        <ReasonDialog
          open
          onOpenChange={(o) => !o && setDialog(null)}
          title="ثبت ارسال بستهٔ اینترنت"
          description={`${dataPackage(dialog.prize.data_gb)} برای «${dialog.prize.username}»${dialog.prize.phone ? ` (${toFa(dialog.prize.phone)})` : ''} را دستی فعال کرده‌اید؟ این ثبت برگشت ندارد.`}
          confirmLabel="ارسال شد"
          onSubmit={async (reason) => {
            await act.mutateAsync({ type: 'paid', id: e.id, userId: dialog.prize.user_id, reason })
            toast({ title: 'ارسال ثبت شد.' })
          }}
        />
      )}
    </div>
  )
}

function PlayerLink({ id, name }: { id?: string; name?: string }) {
  if (!id) return <span className="text-muted">—</span>
  return <Link to={`/users/${id}`} className="text-blue hover:underline">{name || 'بدون نام'}</Link>
}

function PrizeRow({ prize: p, canAct, onPaid }: { prize: TournamentPrize; canAct: boolean; onPaid: () => void }) {
  return (
    <li className="flex flex-wrap items-center gap-x-4 gap-y-2 px-5 py-3.5">
      <Badge tone={p.tier === 'champion' ? 'yellow' : p.tier === 'finalist' ? 'blue' : 'neutral'}>{TIER_LABEL[p.tier]}</Badge>
      <PlayerLink id={p.user_id} name={p.username} />
      <span className="tabular text-xs text-muted">{formatNumber(p.coins)} سکه{p.badge ? ' + نشان' : ''}</span>
      <span className="text-xs text-muted">{p.claimed ? 'سکه گرفته شد' : 'سکه هنوز گرفته نشده'}</span>
      {p.data_gb > 0 && (
        <div className="ms-auto flex flex-wrap items-center gap-2 text-xs">
          <span className="tabular text-text" dir="ltr">{p.phone || ''}</span>
          {!p.phone && <span className="text-orange">بدون شماره</span>}
          <span className="text-muted">{dataPackage(p.data_gb)}</span>
          {p.data_paid_at ? (
            <Badge tone="green">
              <Check className="me-1 size-3.5" aria-hidden />
              ارسال شد · {formatJalaliDateTime(p.data_paid_at)}{p.data_paid_by ? ` · ${p.data_paid_by}` : ''}
            </Badge>
          ) : canAct ? (
            <Button size="sm" onClick={onPaid}>ثبت ارسال بسته</Button>
          ) : (
            <Badge tone="orange">ارسال نشده</Badge>
          )}
        </div>
      )}
    </li>
  )
}

function MatchRow({ m }: { m: TournamentMatch }) {
  const side = (s: TournamentMatch['a'], score?: number) => (
    <div className={`flex items-center justify-between gap-2 ${m.winner_id && s.user_id === m.winner_id ? 'font-semibold text-text' : 'text-muted'}`}>
      {s.user_id ? <PlayerLink id={s.user_id} name={s.username} /> : <span>منتظر برنده</span>}
      {score !== undefined && <span className="tabular">{formatNumber(score)}</span>}
    </div>
  )
  return (
    <li className="space-y-1 rounded-lg border border-border bg-raised px-3 py-2 text-sm">
      {side(m.a, m.score_a)}
      {side(m.b, m.score_b)}
      {m.result && (
        <p className="flex items-center justify-between text-xs text-muted">
          <span>{RESULT_LABEL[m.result]}</span>
          {m.result === 'played' && (
            <Link to={`/matches/${m.room_id}`} className="text-blue hover:underline">مسابقه</Link>
          )}
        </p>
      )}
    </li>
  )
}

const STATUS: Record<NonNullable<TournamentPlayer['status']>, { label: string; tone: 'green' | 'neutral' | 'yellow' }> = {
  alive: { label: 'در رقابت', tone: 'green' },
  out: { label: 'حذف‌شده', tone: 'neutral' },
  champion: { label: 'قهرمان', tone: 'yellow' },
}

function PlayersCard({ title, players, empty, waiting, onRemove }: {
  title: string
  players: TournamentPlayer[]
  empty?: string
  waiting?: boolean
  /** Set while players can still be removed (before the draw, operator and up). */
  onRemove?: (p: TournamentPlayer) => void
}) {
  return (
    <Card>
      <CardHeader title={`${title} (${formatNumber(players.length)})`} />
      {players.length === 0 ? (
        <p className="px-4 py-8 text-center text-sm text-muted">{empty}</p>
      ) : (
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead className="text-xs text-muted">
              <tr className="border-b border-border text-start">
                <th scope="col" className="px-5 py-2 text-start font-medium">{waiting ? 'نوبت' : 'جایگاه'}</th>
                <th scope="col" className="px-3 py-2 text-start font-medium">بازیکن</th>
                <th scope="col" className="px-3 py-2 text-start font-medium">موبایل</th>
                <th scope="col" className="px-3 py-2 text-start font-medium">{waiting ? 'از' : 'وضعیت'}</th>
                {onRemove && <th scope="col" className="px-3 py-2"><span className="sr-only">عملیات</span></th>}
              </tr>
            </thead>
            <tbody className="divide-y divide-border">
              {players.map((p, i) => (
                <tr key={p.user_id}>
                  <td className="tabular px-5 py-2 text-muted">{formatNumber(waiting ? i + 1 : p.seat)}</td>
                  <td className="px-3 py-2"><PlayerLink id={p.user_id} name={p.username} /></td>
                  <td className="tabular px-3 py-2 text-muted" dir="ltr">{p.phone ? toFa(p.phone) : <span dir="rtl">بدون شماره</span>}</td>
                  <td className="px-3 py-2">
                    {waiting ? (
                      <span className="tabular text-xs text-muted">{formatJalaliDateTime(p.waiting_since)}</span>
                    ) : p.status ? (
                      <Badge tone={STATUS[p.status].tone}>{STATUS[p.status].label}</Badge>
                    ) : (
                      <span className="text-xs text-muted">{p.reminder ? 'یادآوری روشن' : '—'}</span>
                    )}
                  </td>
                  {onRemove && (
                    <td className="px-3 py-2 text-end">
                      <Button size="sm" variant="secondary" aria-label={`حذف ${p.username || 'بازیکن'}`} onClick={() => onRemove(p)}>
                        <UserMinus className="size-4" aria-hidden />
                        حذف
                      </Button>
                    </td>
                  )}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </Card>
  )
}
