import { Pencil, Plus, ShieldAlert, Trash2, TriangleAlert } from 'lucide-react'
import { useState } from 'react'
import { useAuth } from '@/auth/AuthContext'
import { Badge } from '@/components/ui/Badge'
import { Button } from '@/components/ui/Button'
import { Card, CardHeader } from '@/components/ui/Card'
import { Input } from '@/components/ui/Input'
import { ReasonDialog } from '@/components/ui/ReasonDialog'
import { Skeleton } from '@/components/ui/Skeleton'
import { useToast } from '@/components/ui/Toast'
import { roleAtLeast } from '@/layout/nav'
import { messageOf } from '@/lib/errors'
import { formatJalaliDateTime, formatNumber, fromFa, toFa } from '@/lib/fa'
import {
  RELEASE_LIMITS, useReleaseAction, useReleases, validStoreUrl, type AppRelease, type ReleaseFields,
} from '@/lib/releases'
import { runeCount } from '@/lib/content'

type Dialog =
  | { kind: 'form'; release: AppRelease | null }
  | { kind: 'delete'; release: AppRelease }

export function Releases() {
  const { admin } = useAuth()
  const canEdit = admin ? roleAtLeast(admin.role, 'operator') : false
  const query = useReleases()
  const act = useReleaseAction()
  const { toast } = useToast()
  const [dialog, setDialog] = useState<Dialog | null>(null)

  const rows = query.data ?? []
  const latest = rows[0]
  // Players below this build are forced to update (the newest mandatory release).
  const minBuild = rows.find((r) => r.mandatory)?.build_number

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-xl font-semibold text-text">نسخه‌های برنامه</h1>
        <p className="text-xs text-muted">
          نسخهٔ منتشرشده در فروشگاه را اینجا ثبت کنید تا بازیکنان قدیمی‌تر از آن باخبر شوند. نسخهٔ اجباری، بازی را برای همهٔ نسخه‌های پایین‌تر قفل می‌کند؛
          توضیحات هر نسخه بعد از به‌روزرسانی به بازیکن نشان داده می‌شود.
        </p>
      </div>

      <Card>
        <CardHeader
          title={`فهرست نسخه‌ها${query.data ? ` (${formatNumber(rows.length)})` : ''}`}
          actions={
            canEdit && (
              <Button size="sm" onClick={() => setDialog({ kind: 'form', release: null })} disabled={!query.data}>
                <Plus className="size-4" aria-hidden />
                ثبت نسخهٔ جدید
              </Button>
            )
          }
        />

        {latest && (
          <div className="flex flex-wrap gap-x-6 gap-y-1 border-b border-border bg-raised px-5 py-3 text-sm text-muted">
            <span>آخرین نسخه: <b className="text-text">{toFa(latest.version_name)}</b> (بیلد {toFa(latest.build_number)})</span>
            <span>
              {minBuild === undefined
                ? 'هیچ نسخهٔ اجباری‌ای ثبت نشده است.'
                : <>پایین‌تر از بیلد <b className="text-text">{toFa(minBuild)}</b> مجبور به به‌روزرسانی هستند.</>}
            </span>
          </div>
        )}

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
          <p className="px-4 py-10 text-center text-sm text-muted">هنوز نسخه‌ای ثبت نشده است.</p>
        ) : (
          <ul className="divide-y divide-border">
            {rows.map((r) => (
              <li key={r.build_number} className="flex flex-wrap items-start gap-x-4 gap-y-2 px-5 py-4">
                <div className="min-w-0 flex-1 space-y-1">
                  <div className="flex flex-wrap items-center gap-2">
                    <span className="text-sm font-semibold text-text">نسخهٔ {toFa(r.version_name)}</span>
                    <span className="tabular text-xs text-muted">بیلد {toFa(r.build_number)}</span>
                    {r.mandatory && (
                      <Badge tone="pink">
                        <ShieldAlert className="me-1 size-3.5" aria-hidden />
                        اجباری
                      </Badge>
                    )}
                    {r.build_number === latest?.build_number && <Badge tone="green">آخرین</Badge>}
                  </div>
                  {r.changelog ? (
                    <p className="whitespace-pre-line text-sm text-muted">{r.changelog}</p>
                  ) : (
                    <p className="text-sm text-muted">بدون توضیحات.</p>
                  )}
                  <p className="text-xs text-muted">
                    {formatJalaliDateTime(r.created_at)}{r.created_by ? ` · ${r.created_by}` : ''}
                  </p>
                </div>
                {canEdit && (
                  <div className="flex shrink-0 gap-1">
                    <Button size="sm" variant="ghost" aria-label={`ویرایش بیلد ${toFa(r.build_number)}`} onClick={() => setDialog({ kind: 'form', release: r })}>
                      <Pencil className="size-4" aria-hidden />
                    </Button>
                    <Button size="sm" variant="ghost" aria-label={`حذف بیلد ${toFa(r.build_number)}`} onClick={() => setDialog({ kind: 'delete', release: r })}>
                      <Trash2 className="size-4" aria-hidden />
                    </Button>
                  </div>
                )}
              </li>
            ))}
          </ul>
        )}
      </Card>

      {dialog?.kind === 'form' && (
        <ReleaseDialog
          release={dialog.release}
          existing={rows.map((r) => r.build_number)}
          onClose={() => setDialog(null)}
          onSubmit={async (fields, reason) => {
            await act.mutateAsync({ type: dialog.release ? 'update' : 'create', ...fields, reason })
            toast({ title: dialog.release ? 'نسخه ذخیره شد.' : 'نسخه ثبت شد.' })
          }}
        />
      )}
      {dialog?.kind === 'delete' && (
        <ReasonDialog
          open
          onOpenChange={(o) => !o && setDialog(null)}
          title="حذف نسخه"
          description={`نسخهٔ ${toFa(dialog.release.version_name)} (بیلد ${toFa(dialog.release.build_number)}) از فهرست حذف می‌شود. اگر اجباری بود، قفل آن برداشته می‌شود.`}
          confirmLabel="حذف"
          danger
          requireText={String(dialog.release.build_number)}
          onSubmit={async (reason) => {
            await act.mutateAsync({ type: 'delete', build_number: dialog.release.build_number, reason })
            toast({ title: 'نسخه حذف شد.' })
          }}
        />
      )}
    </div>
  )
}

function ReleaseDialog({
  release, existing, onClose, onSubmit,
}: {
  release: AppRelease | null
  existing: number[]
  onClose: () => void
  onSubmit: (fields: ReleaseFields, reason: string) => Promise<void>
}) {
  const editing = release !== null
  const [build, setBuild] = useState(release ? String(release.build_number) : '')
  const [name, setName] = useState(release?.version_name ?? '')
  const [changelog, setChangelog] = useState(release?.changelog ?? '')
  const [mandatory, setMandatory] = useState(release?.mandatory ?? false)
  const [storeUrl, setStoreUrl] = useState(release?.store_url ?? '')

  const buildNum = Number(fromFa(build))
  const buildOk = Number.isInteger(buildNum) && buildNum >= 1 && buildNum <= RELEASE_LIMITS.maxBuild
  const taken = !editing && buildOk && existing.includes(buildNum)
  const nameN = runeCount(name.trim())
  const notesN = runeCount(changelog.trim())
  const urlOk = validStoreUrl(storeUrl)

  return (
    <ReasonDialog
      open
      onOpenChange={(o) => !o && onClose()}
      title={editing ? `ویرایش بیلد ${toFa(release.build_number)}` : 'ثبت نسخهٔ جدید'}
      description="فقط وقتی ثبت کنید که نسخه واقعاً در فروشگاه منتشر شده باشد."
      confirmLabel={editing ? 'ذخیره' : 'ثبت'}
      valid={buildOk && !taken && nameOk(nameN) && notesN <= RELEASE_LIMITS.changelog && urlOk}
      onSubmit={(reason) =>
        onSubmit(
          { build_number: buildNum, version_name: name.trim(), changelog: changelog.trim(), mandatory, store_url: storeUrl.trim() },
          reason,
        )
      }
    >
      <Input
        label="شمارهٔ بیلد"
        dir="ltr"
        className="text-start"
        inputMode="numeric"
        value={build}
        onChange={(e) => setBuild(e.target.value)}
        disabled={editing}
        autoComplete="off"
        placeholder="9"
        hint="عدد بعد از + در نسخهٔ pubspec (مثلاً ۱٫۰٫۴+۹ ← ۹)."
        error={build && !buildOk ? 'عددی صحیح و مثبت وارد کنید.' : taken ? 'این بیلد قبلاً ثبت شده است.' : undefined}
      />
      <Input
        label="نام نسخه"
        dir="ltr"
        className="text-start"
        value={name}
        onChange={(e) => setName(e.target.value)}
        autoComplete="off"
        placeholder="1.0.4"
        error={nameN > RELEASE_LIMITS.versionName ? 'نام نسخه بلندتر از حد مجاز است.' : undefined}
      />
      <div className="flex flex-col gap-1.5">
        <label htmlFor="release-changelog" className="text-sm font-medium text-text">تغییرات این نسخه</label>
        <textarea
          id="release-changelog"
          value={changelog}
          onChange={(e) => setChangelog(e.target.value)}
          rows={6}
          className="w-full resize-y rounded-lg border border-border bg-raised p-3 text-sm text-text placeholder:text-muted focus:border-blue focus:outline-none"
          placeholder={'هر خط یک تغییر؛ به زبان محاوره و کوتاه.\nمثلاً: چالش روزانه سه‌حالته شد'}
          aria-describedby="release-changelog-hint"
        />
        <p id="release-changelog-hint" className={notesN > RELEASE_LIMITS.changelog ? 'text-xs text-pink' : 'text-xs text-muted'}>
          به بازیکن بعد از به‌روزرسانی (و داخل پنجرهٔ به‌روزرسانی) نشان داده می‌شود. {formatNumber(notesN)} از {formatNumber(RELEASE_LIMITS.changelog)} نویسه
        </p>
      </div>
      <Input
        label="لینک فروشگاه (اختیاری)"
        dir="ltr"
        className="text-start"
        value={storeUrl}
        onChange={(e) => setStoreUrl(e.target.value)}
        autoComplete="off"
        placeholder="https://cafebazaar.ir/app/com.ataei.zanjir"
        hint="خالی = صفحهٔ کافه‌بازار برنامه."
        error={!urlOk ? 'لینک باید با http، https، bazaar، myket یا market شروع شود.' : undefined}
      />
      <label className="flex cursor-pointer items-start gap-2 text-sm text-text">
        <input type="checkbox" checked={mandatory} onChange={(e) => setMandatory(e.target.checked)} className="mt-1 size-4" />
        <span>
          به‌روزرسانی اجباری
          <span className="block text-xs text-muted">بازیکنانِ پایین‌تر از این بیلد تا به‌روزرسانی نتوانند بازی کنند.</span>
        </span>
      </label>
      {mandatory && (
        <p className="flex items-start gap-2 rounded-lg border border-orange px-3 py-2 text-sm text-orange">
          <TriangleAlert className="mt-0.5 size-4 shrink-0" aria-hidden />
          مطمئن شوید نسخه همین الان در فروشگاه قابل دانلود است؛ وگرنه بازیکنان قفل می‌شوند و جایی برای به‌روزرسانی ندارند.
        </p>
      )}
    </ReasonDialog>
  )
}

function nameOk(n: number): boolean {
  return n >= 1 && n <= RELEASE_LIMITS.versionName
}
