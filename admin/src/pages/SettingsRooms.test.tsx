import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { mount } from './content/testkit'
import { Settings } from './Settings'
import type { OtpStatus, RoomsStatus } from '@/lib/settings'

const OTP: OtpStatus = {
  sms_enabled: true, provider_configured: true, bypass_active: false, dev_code: '1111', updated_at: null, updated_by: '',
}
const CLOSED: RoomsStatus = { enabled: false, updated_at: null, updated_by: '' }
const OPEN: RoomsStatus = { enabled: true, updated_at: '2026-12-14T10:00:00Z', updated_by: 'amirabbas' }

function setup(role: 'viewer' | 'operator' | 'owner', initial: RoomsStatus = CLOSED, failPut = false) {
  let current = initial
  return mount(role, <Settings />, (url, init) => {
    if (url.endsWith('/settings/otp')) return Response.json({ data: OTP })
    if (!url.endsWith('/settings/rooms')) return undefined
    if (init?.method === 'PUT') {
      if (failPut) return Response.json({ error: { code: 'reason_required', message: 'x' } }, { status: 400 })
      const body = JSON.parse(String(init.body)) as { enabled: boolean }
      current = body.enabled ? OPEN : { enabled: false, updated_at: '2026-12-14T11:00:00Z', updated_by: 'amirabbas' }
    }
    return Response.json({ data: current })
  })
}

async function card() {
  return (await screen.findByRole('heading', { name: 'اتاق‌های گروهی' })).closest('section')!
}

afterEach(() => vi.unstubAllGlobals())

describe('Settings — group rooms switch', () => {
  it.each(['viewer', 'operator'] as const)('a %s sees the state and the text, but no button', async (role) => {
    setup(role)
    const c = await card()
    expect(await within(c).findByText('اتاق‌ها بسته است')).toBeInTheDocument()
    expect(within(c).queryByRole('button', { name: 'باز کردن اتاق‌ها' })).not.toBeInTheDocument()
    expect(within(c).queryByRole('button', { name: 'بستن اتاق‌ها' })).not.toBeInTheDocument()
    expect(within(c).getByText('فقط مالک می‌تواند اتاق‌ها را باز یا بسته کند.')).toBeInTheDocument()
    // What «off» does is written next to the switch.
    expect(c).toHaveTextContent('هیچ اتاق جدیدی ساخته نمی‌شود')
    expect(c).toHaveTextContent('اتاق‌هایی که هنوز منتظر بازیکن‌اند بسته می‌شوند')
    expect(c).toHaveTextContent('بازی‌هایی که شروع شده‌اند تا آخر ادامه پیدا می‌کنند')
  })

  it('says it has never been changed while it is on the default', async () => {
    setup('owner')
    expect(await within(await card()).findByText('تا حالا تغییر نکرده است (پیش‌فرض: بسته).')).toBeInTheDocument()
  })

  it('shows who changed it last and when', async () => {
    setup('viewer', OPEN)
    const c = await card()
    expect(await within(c).findByText('اتاق‌ها باز است')).toBeInTheDocument()
    expect(within(c).getByText(/آخرین تغییر:.*amirabbas/)).toBeInTheDocument()
  })

  it('an owner opens the rooms: a reason is required, then it PUTs and the card follows', async () => {
    const calls = setup('owner')
    await userEvent.click(await within(await card()).findByRole('button', { name: 'باز کردن اتاق‌ها' }))
    const dialog = await screen.findByRole('dialog')
    const confirm = within(dialog).getByRole('button', { name: 'باز کردن اتاق‌ها' })
    expect(confirm).toBeDisabled()
    await userEvent.type(within(dialog).getByLabelText(/دلیل/), 'ای')
    expect(confirm).toBeDisabled() // too short
    await userEvent.type(within(dialog).getByLabelText(/دلیل/), 'ن آزمایش')
    expect(calls.some((c) => c.init?.method === 'PUT')).toBe(false) // nothing before the confirmation
    await userEvent.click(confirm)

    await waitFor(() => expect(calls.some((c) => c.init?.method === 'PUT')).toBe(true))
    const put = calls.find((c) => c.init?.method === 'PUT' && c.url.endsWith('/settings/rooms'))!
    expect(put.body).toEqual({ enabled: true, reason: 'این آزمایش' })
    const c = await card()
    expect(await within(c).findByText('اتاق‌ها باز است')).toBeInTheDocument()
    expect(within(c).getByRole('button', { name: 'بستن اتاق‌ها' })).toBeInTheDocument()
    expect(within(c).getByText(/آخرین تغییر:.*amirabbas/)).toBeInTheDocument()
  })

  it('closing says what happens, needs a reason and PUTs enabled:false', async () => {
    const calls = setup('owner', OPEN)
    await userEvent.click(await within(await card()).findByRole('button', { name: 'بستن اتاق‌ها' }))
    const dialog = await screen.findByRole('dialog')
    expect(dialog).toHaveTextContent('بازی‌های در جریان تا آخر ادامه پیدا می‌کنند')
    const confirm = within(dialog).getByRole('button', { name: 'بستن اتاق‌ها' })
    expect(confirm).toBeDisabled()
    await userEvent.type(within(dialog).getByLabelText(/دلیل/), 'مشکل در سرور')
    await userEvent.click(confirm)

    await waitFor(() => expect(calls.find((c) => c.init?.method === 'PUT')?.body).toEqual({ enabled: false, reason: 'مشکل در سرور' }))
    expect(await within(await card()).findByText('اتاق‌ها بسته است')).toBeInTheDocument()
  })

  it('a refused change shows its message in the dialog and changes nothing', async () => {
    setup('owner', CLOSED, true)
    const c = await card() // while the dialog is open the page behind it is hidden from queries
    await userEvent.click(await within(c).findByRole('button', { name: 'باز کردن اتاق‌ها' }))
    const dialog = await screen.findByRole('dialog')
    await userEvent.type(within(dialog).getByLabelText(/دلیل/), 'آزمایش محلی')
    await userEvent.click(within(dialog).getByRole('button', { name: 'باز کردن اتاق‌ها' }))
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('دلیل را بنویسید')
    expect(within(c).getByText('اتاق‌ها بسته است')).toBeInTheDocument()
  })

  it('shows a retryable error when the state cannot be read', async () => {
    let calls = 0
    mount('owner', <Settings />, (url) => {
      if (url.endsWith('/settings/otp')) return Response.json({ data: OTP })
      if (!url.endsWith('/settings/rooms')) return undefined
      return ++calls === 1
        ? Response.json({ error: { code: 'internal_error', message: 'x' } }, { status: 500 })
        : Response.json({ data: OPEN })
    })
    const c = await card()
    const alert = await within(c).findByRole('alert')
    expect(alert).toHaveTextContent('خطای داخلی سرور')
    await userEvent.click(within(alert).getByRole('button', { name: /تلاش دوباره/ }))
    expect(await within(c).findByText('اتاق‌ها باز است')).toBeInTheDocument()
  })
})
