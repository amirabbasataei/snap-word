import { format, parse } from 'date-fns-jalali'
import { faIR } from 'date-fns-jalali/locale/fa-IR'
import { useState } from 'react'
import { fromFa, toFa } from '@/lib/fa'
import { Input } from './Input'

interface Props {
  label: string
  /** Gregorian wall clock `YYYY-MM-DDTHH:mm` (what `<input type="datetime-local">` holds), or ''. */
  value: string
  /** Called with a complete valid value, or '' while the typed text is empty or incomplete. */
  onChange: (value: string) => void
  hint?: string
  error?: string
}

const GREGORIAN = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})/

/** `2026-11-16T21:00` → Jalali `۱۴۰۵/۰۸/۲۵` and `۲۱:۰۰`. */
function split(value: string): { date: string; time: string } {
  const m = GREGORIAN.exec(value)
  if (!m) return { date: '', time: '' }
  const d = new Date(+m[1], +m[2] - 1, +m[3])
  return { date: toFa(format(d, 'yyyy/MM/dd')), time: toFa(`${m[4]}:${m[5]}`) }
}

/** Jalali date text → Gregorian `YYYY-MM-DD`, or null when it is not a real Jalali date. */
function jalaliToGregorian(text: string): string | null {
  const t = fromFa(text).replace(/-/g, '/')
  if (!/^\d{4}\/\d{1,2}\/\d{1,2}$/.test(t)) return null
  const d = parse(t, 'yyyy/M/d', new Date(2000, 0, 1))
  if (Number.isNaN(d.getTime())) return null
  const p = (n: number) => String(n).padStart(2, '0')
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`
}

function parseTime(text: string): string | null {
  const m = /^(\d{1,2}):(\d{2})$/.exec(fromFa(text))
  if (!m || +m[1] > 23 || +m[2] > 59) return null
  return `${m[1].padStart(2, '0')}:${m[2]}`
}

/**
 * Date (Jalali, typed as ۱۴۰۵/۰۸/۲۵) and 24-hour time (۲۱:۰۰) in two fields.
 * The browser's own date picker follows the OS calendar, so it is not used.
 */
export function JalaliDateTimeInput({ label, value, onChange, hint, error }: Props) {
  const [text, setText] = useState(() => split(value))
  const day = jalaliToGregorian(text.date)
  const time = parseTime(text.time)

  function update(next: { date: string; time: string }) {
    setText(next)
    const d = jalaliToGregorian(next.date)
    const t = parseTime(next.time)
    onChange(d && t ? `${d}T${t}` : '')
  }

  const dateBad = text.date.trim() !== '' && !day
  const timeBad = text.time.trim() !== '' && !time
  const preview = day && time ? format(new Date(`${day}T${time}`), 'EEEE d MMMM yyyy، HH:mm', { locale: faIR }) : null

  return (
    <fieldset className="flex flex-col gap-1.5">
      <legend className="mb-1.5 text-sm font-medium text-text">{label}</legend>
      <div className="grid grid-cols-[1fr_7rem] gap-3">
        <Input
          aria-label={`${label} (تاریخ)`}
          dir="ltr"
          className="text-start"
          inputMode="numeric"
          autoComplete="off"
          placeholder="۱۴۰۵/۰۸/۲۵"
          value={text.date}
          onChange={(e) => update({ ...text, date: e.target.value })}
          error={dateBad ? 'تاریخ شمسی را مثل ۱۴۰۵/۰۸/۲۵ بنویسید.' : undefined}
        />
        <Input
          aria-label={`${label} (ساعت)`}
          dir="ltr"
          className="text-start"
          inputMode="numeric"
          autoComplete="off"
          placeholder="۲۱:۰۰"
          value={text.time}
          onChange={(e) => update({ ...text, time: e.target.value })}
          error={timeBad ? 'مثل ۲۱:۰۰' : undefined}
        />
      </div>
      {error ? (
        <p className="text-xs text-pink">{error}</p>
      ) : (
        <p className="text-xs text-muted">{preview ? toFa(preview) : hint}</p>
      )}
    </fieldset>
  )
}
