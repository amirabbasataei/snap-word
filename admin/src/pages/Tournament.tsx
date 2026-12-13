import { Plus, Users } from 'lucide-react'
import { useState } from 'react'
import { Link } from 'react-router-dom'
import { useAuth } from '@/auth/AuthContext'
import { Button } from '@/components/ui/Button'
import { Card, CardHeader } from '@/components/ui/Card'
import { Skeleton } from '@/components/ui/Skeleton'
import { useToast } from '@/components/ui/Toast'
import { roleAtLeast } from '@/layout/nav'
import { messageOf } from '@/lib/errors'
import { formatJalaliDateTime, formatNumber } from '@/lib/fa'
import { useTournamentAction, useTournaments } from '@/lib/tournament'
import { TournamentFormDialog, StateBadge, dataPackage } from './tournament/parts'

export function Tournament() {
  const { admin } = useAuth()
  const canEdit = admin ? roleAtLeast(admin.role, 'operator') : false
  const query = useTournaments()
  const act = useTournamentAction()
  const { toast } = useToast()
  const [creating, setCreating] = useState(false)
  const rows = query.data ?? []

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-xl font-semibold text-text">تورنمنت</h1>
        <p className="text-xs text-muted">
          جدول حذفی از ۴ تا ۲۵۶ نفر: ثبت‌نام، قرعه‌کشی، دورها و جایزه. بازیکنان همهٔ تورنمنت‌های باز و تمام‌شده را در برگهٔ «تورنمنت» می‌بینند؛ تورنمنت جدید را کمی زودتر از شروع بسازید.
        </p>
      </div>

      <Card>
        <CardHeader
          title={`دوره‌ها${query.data ? ` (${formatNumber(rows.length)})` : ''}`}
          actions={
            canEdit && (
              <Button size="sm" onClick={() => setCreating(true)} disabled={!query.data}>
                <Plus className="size-4" aria-hidden />
                تورنمنت جدید
              </Button>
            )
          }
        />
        {query.isPending ? (
          <div className="space-y-3 p-5" aria-busy>
            {Array.from({ length: 3 }, (_, i) => <Skeleton key={i} className="h-16 w-full" />)}
          </div>
        ) : query.isError ? (
          <div role="alert" className="flex flex-col items-center gap-3 px-4 py-10 text-center">
            <p className="text-sm text-pink">{messageOf(query.error)}</p>
            <Button variant="secondary" size="sm" onClick={() => void query.refetch()}>تلاش دوباره</Button>
          </div>
        ) : rows.length === 0 ? (
          <p className="px-4 py-10 text-center text-sm text-muted">هنوز تورنمنتی ساخته نشده است.</p>
        ) : (
          <ul className="divide-y divide-border">
            {rows.map((e) => (
              <li key={e.id}>
                <Link to={`/tournament/${e.id}`} className="flex flex-wrap items-center gap-x-4 gap-y-2 px-5 py-4 hover:bg-active">
                  <div className="min-w-0 flex-1 space-y-1">
                    <div className="flex flex-wrap items-center gap-2">
                      <span className="text-sm font-semibold text-text">{e.title}</span>
                      <StateBadge state={e.state} />
                    </div>
                    <p className="tabular text-xs text-muted">شروع: {formatJalaliDateTime(e.starts_at)}</p>
                  </div>
                  <div className="flex shrink-0 flex-wrap items-center gap-x-5 gap-y-1 text-xs text-muted">
                    <span className="inline-flex items-center gap-1.5">
                      <Users className="size-4" aria-hidden />
                      <span className="tabular text-text">{formatNumber(e.seated)} از {formatNumber(e.capacity)}</span>
                      {e.waiting > 0 && <span>· {formatNumber(e.waiting)} در انتظار</span>}
                    </span>
                    {e.champion_username && <span>قهرمان: <b className="text-text">{e.champion_username}</b></span>}
                    <span>جایزهٔ قهرمان: <b className="text-text">{formatNumber(e.prize_champion_coins)} سکه{e.prize_champion_data_gb > 0 ? ` + ${dataPackage(e.prize_champion_data_gb)}` : ''}</b></span>
                    {e.champion_data_pending && <span className="text-orange">بستهٔ اینترنت قهرمان باید ارسال شود</span>}
                  </div>
                </Link>
              </li>
            ))}
          </ul>
        )}
      </Card>

      {creating && (
        <TournamentFormDialog
          edition={null}
          onClose={() => setCreating(false)}
          onSubmit={async (fields, reason) => {
            await act.mutateAsync({ type: 'create', fields, reason })
            toast({ title: 'تورنمنت ساخته شد.' })
          }}
        />
      )}
    </div>
  )
}
