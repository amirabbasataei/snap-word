import { useState } from 'react'
import { Badge, type Tone } from '@/components/ui/Badge'
import { Input } from '@/components/ui/Input'
import { JalaliDateTimeInput } from '@/components/ui/JalaliDateTimeInput'
import { ReasonDialog } from '@/components/ui/ReasonDialog'
import { formatJalaliDateTime, formatNumber, fromFa, toFa } from '@/lib/fa'
import {
  isoToIranLocal, iranLocalToIso, LEAGUE_DEFAULTS, LEAGUE_LIMITS,
  type LeagueEdition, type LeagueFields, type LeagueResult, type LeagueRoundKind, type LeagueState, type LeagueTier,
} from '@/lib/league'
import { runeCount } from '@/lib/content'

export const STATE_LABEL: Record<LeagueState, string> = {
  scheduled: 'ثبت‌نام',
  drawn: 'قرعه‌کشی شد',
  running: 'در حال برگزاری',
  finished: 'تمام‌شده',
  cancelled: 'لغو‌شده',
}
const STATE_TONE: Record<LeagueState, Tone> = {
  scheduled: 'blue', drawn: 'yellow', running: 'orange', finished: 'green', cancelled: 'neutral',
}

export function StateBadge({ state }: { state: LeagueState }) {
  return <Badge tone={STATE_TONE[state]}>{STATE_LABEL[state]}</Badge>
}

export const ROUND_LABEL: Record<LeagueRoundKind, string> = {
  round_of_16: 'یک‌هشتم نهایی',
  quarter_final: 'یک‌چهارم نهایی',
  semi_final: 'نیمه‌نهایی',
  final: 'فینال',
}

export const TIER_LABEL: Record<LeagueTier, string> = {
  champion: 'قهرمان',
  finalist: 'نایب‌قهرمان',
  semi_finalist: 'نیمه‌نهایی',
}

export const RESULT_LABEL: Record<LeagueResult, string> = {
  played: 'بازی شد',
  no_show: 'عدم حضور',
  forfeit: 'انصراف',
  timeout: 'پایان زمان دور',
}

export function dataPackage(gb: number): string {
  return `بستهٔ اینترنت ${formatNumber(gb)} گیگابایتی`
}

/** Fields as the dialog holds them: strings, so a half-typed number is not lost. */
interface Draft {
  title: string
  startsAt: string
  opensAt: string
  round: string
  noShow: string
  reminder: string
  draw: string
  champCoins: string
  champData: string
  finalistCoins: string
  semiCoins: string
  semiBadge: boolean
}

function draftOf(e: LeagueEdition | null): Draft {
  const n = (v: number) => String(v)
  return {
    title: e?.title ?? '',
    startsAt: isoToIranLocal(e?.starts_at),
    opensAt: isoToIranLocal(e?.registration_opens_at),
    round: n(e?.round_minutes ?? LEAGUE_DEFAULTS.round_minutes),
    noShow: n(e?.no_show_minutes ?? LEAGUE_DEFAULTS.no_show_minutes),
    reminder: n(e?.reminder_minutes_before ?? LEAGUE_DEFAULTS.reminder_minutes_before),
    draw: n(e?.draw_minutes_before ?? LEAGUE_DEFAULTS.draw_minutes_before),
    champCoins: n(e?.prize_champion_coins ?? LEAGUE_DEFAULTS.prize_champion_coins),
    champData: n(e?.prize_champion_data_gb ?? LEAGUE_DEFAULTS.prize_champion_data_gb),
    finalistCoins: n(e?.prize_finalist_coins ?? LEAGUE_DEFAULTS.prize_finalist_coins),
    semiCoins: n(e?.prize_semi_coins ?? LEAGUE_DEFAULTS.prize_semi_coins),
    semiBadge: e?.prize_semi_badge ?? LEAGUE_DEFAULTS.prize_semi_badge,
  }
}

/** A whole non-negative number typed with Persian or Latin digits; NaN when it is anything else. */
function whole(s: string): number {
  const t = fromFa(s).trim()
  return /^\d{1,9}$/.test(t) ? Number(t) : NaN
}

/** Validates a draft; `fields` is set only when it is fine to send. */
export function checkDraft(d: Draft, creating: boolean, now = Date.now()): { fields?: LeagueFields; errors: Partial<Record<keyof Draft, string>> } {
  const errors: Partial<Record<keyof Draft, string>> = {}
  const title = d.title.trim()
  if (title === '' || runeCount(title) > LEAGUE_LIMITS.title) errors.title = `عنوان باید بین ۱ تا ${toFa(LEAGUE_LIMITS.title)} نویسه باشد.`
  const startsIso = iranLocalToIso(d.startsAt)
  if (!startsIso) errors.startsAt = 'زمان شروع را انتخاب کنید.'
  else if (creating && Date.parse(startsIso) <= now) errors.startsAt = 'زمان شروع باید در آینده باشد.'
  const opensIso = d.opensAt === '' ? null : iranLocalToIso(d.opensAt)
  if (d.opensAt !== '' && !opensIso) errors.opensAt = 'زمان نامعتبر است.'
  else if (opensIso && startsIso && Date.parse(opensIso) >= Date.parse(startsIso)) errors.opensAt = 'باز شدن ثبت‌نام باید قبل از شروع باشد.'

  const round = whole(d.round)
  const noShow = whole(d.noShow)
  const reminder = whole(d.reminder)
  const draw = whole(d.draw)
  if (!(round >= LEAGUE_LIMITS.roundMin && round <= LEAGUE_LIMITS.roundMax)) {
    errors.round = `بین ${toFa(LEAGUE_LIMITS.roundMin)} تا ${toFa(LEAGUE_LIMITS.roundMax)} دقیقه.`
  }
  if (!(noShow >= 1 && (Number.isNaN(round) || noShow < round))) errors.noShow = 'حداقل ۱ و کمتر از طول هر دور.'
  if (Number.isNaN(reminder)) errors.reminder = 'عددی صحیح و غیرمنفی.'
  if (Number.isNaN(draw)) errors.draw = 'عددی صحیح و غیرمنفی.'
  const champCoins = whole(d.champCoins)
  const champData = whole(d.champData)
  const finalistCoins = whole(d.finalistCoins)
  const semiCoins = whole(d.semiCoins)
  if (Number.isNaN(champCoins)) errors.champCoins = 'عددی صحیح و غیرمنفی.'
  if (Number.isNaN(champData)) errors.champData = 'عددی صحیح و غیرمنفی.'
  if (Number.isNaN(finalistCoins)) errors.finalistCoins = 'عددی صحیح و غیرمنفی.'
  if (Number.isNaN(semiCoins)) errors.semiCoins = 'عددی صحیح و غیرمنفی.'
  if (Object.keys(errors).length > 0 || !startsIso) return { errors }
  return {
    errors,
    fields: {
      title, starts_at: startsIso, registration_opens_at: opensIso,
      round_minutes: round, no_show_minutes: noShow, reminder_minutes_before: reminder, draw_minutes_before: draw,
      prize_champion_coins: champCoins, prize_champion_data_gb: champData,
      prize_finalist_coins: finalistCoins, prize_semi_coins: semiCoins, prize_semi_badge: d.semiBadge,
    },
  }
}

/** The night's clock as the server will run it, for the operator to eyeball. */
function Schedule({ startsAt, round, draw }: { startsAt: string; round: number; draw: number }) {
  const iso = iranLocalToIso(startsAt)
  if (!iso || Number.isNaN(round) || Number.isNaN(draw)) return null
  const t0 = Date.parse(iso)
  const rows: [string, number][] = [
    ['بستن ثبت‌نام و قرعه‌کشی', t0 - draw * 60_000],
    ...(['round_of_16', 'quarter_final', 'semi_final', 'final'] as const).map((k, i): [string, number] => [ROUND_LABEL[k], t0 + i * round * 60_000]),
  ]
  return (
    <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1 rounded-lg bg-raised px-3 py-2 text-xs text-muted">
      {rows.map(([label, t]) => (
        <div key={label} className="contents">
          <dt>{label}</dt>
          <dd className="tabular text-text">{formatJalaliDateTime(t)}</dd>
        </div>
      ))}
    </dl>
  )
}

export function LeagueFormDialog({
  edition, onClose, onSubmit,
}: {
  edition: LeagueEdition | null
  onClose: () => void
  onSubmit: (fields: LeagueFields, reason: string) => Promise<void>
}) {
  const creating = edition === null
  const [d, setD] = useState<Draft>(() => draftOf(edition))
  const set = <K extends keyof Draft>(k: K, v: Draft[K]) => setD((p) => ({ ...p, [k]: v }))
  const { fields, errors } = checkDraft(d, creating)

  const num = (k: keyof Draft, label: string, hint?: string) => (
    <Input
      label={label}
      dir="ltr"
      className="text-start"
      inputMode="numeric"
      autoComplete="off"
      value={d[k] as string}
      onChange={(e) => set(k, e.target.value as never)}
      error={errors[k]}
      hint={hint}
    />
  )

  return (
    <ReasonDialog
      open
      onOpenChange={(o) => !o && onClose()}
      title={creating ? 'لیگ جدید' : 'ویرایش لیگ'}
      description="همهٔ زمان‌ها به وقت ایران است. تا قبل از قرعه‌کشی می‌توانید همه‌چیز را عوض کنید."
      confirmLabel={creating ? 'ساخت لیگ' : 'ذخیره'}
      valid={fields !== undefined}
      onSubmit={(reason) => onSubmit(fields!, reason)}
    >
      <Input
        label="عنوان"
        value={d.title}
        onChange={(e) => set('title', e.target.value)}
        autoComplete="off"
        placeholder="لیگ حذفی جمعه‌شب"
        error={d.title !== '' ? errors.title : undefined}
      />
      <JalaliDateTimeInput
        label="شروع دور اول"
        value={d.startsAt}
        onChange={(v) => set('startsAt', v)}
        error={d.startsAt !== '' ? errors.startsAt : undefined}
      />
      <JalaliDateTimeInput
        label="باز شدن ثبت‌نام (اختیاری)"
        value={d.opensAt}
        onChange={(v) => set('opensAt', v)}
        error={errors.opensAt}
        hint="خالی = از همین الان دیده می‌شود و ثبت‌نام باز است."
      />
      <div className="grid grid-cols-2 gap-3">
        {num('round', 'طول هر دور (دقیقه)')}
        {num('noShow', 'مهلت حضور (دقیقه)', 'بعد از این مدت، حاضر برنده می‌شود.')}
        {num('draw', 'قرعه‌کشی (دقیقه قبل از شروع)')}
        {num('reminder', 'یادآوری (دقیقه قبل از هر دور)')}
      </div>
      <Schedule startsAt={d.startsAt} round={whole(d.round)} draw={whole(d.draw)} />
      <fieldset className="space-y-3 rounded-lg border border-border p-3">
        <legend className="px-1 text-sm font-medium text-text">جایزه‌ها</legend>
        <div className="grid grid-cols-2 gap-3">
          {num('champCoins', 'قهرمان (سکه)')}
          {num('champData', 'قهرمان (بستهٔ اینترنت، گیگابایت)', '۰ = بدون بسته. دستی ارسال می‌شود.')}
          {num('finalistCoins', 'نایب‌قهرمان (سکه)')}
          {num('semiCoins', 'هر نیمه‌نهایی (سکه)')}
        </div>
        <label className="flex cursor-pointer items-center gap-2 text-sm text-text">
          <input type="checkbox" checked={d.semiBadge} onChange={(e) => set('semiBadge', e.target.checked)} className="size-4" />
          نشان برای نیمه‌نهایی‌ها
        </label>
      </fieldset>
    </ReasonDialog>
  )
}
