import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { mount } from './content/testkit'
import { Releases } from './Releases'
import type { AppRelease } from '@/lib/releases'

const R = (build: number, name: string, mandatory = false): AppRelease => ({
  build_number: build, version_name: name, changelog: `تغییرات ${name}`, mandatory, store_url: '',
  created_by: 'ali', created_at: '2026-11-10T10:00:00Z', updated_at: '2026-11-10T10:00:00Z',
})

function setup(role: 'viewer' | 'operator' | 'owner') {
  let rows = [R(10, '1.0.5'), R(9, '1.0.4', true)]
  return mount(role, <Releases />, (url, init) => {
    if (!url.includes('/app-releases')) return undefined
    if (init?.method === 'POST') {
      rows = [R(11, '1.0.6', true), ...rows]
    }
    return Response.json({ data: rows })
  })
}

afterEach(() => vi.unstubAllGlobals())

describe('Releases', () => {
  it('lists releases and says who is forced to update', async () => {
    setup('viewer')
    expect(await screen.findByText('نسخهٔ ۱.۰.۵')).toBeInTheDocument()
    expect(screen.getByText('اجباری')).toBeInTheDocument()
    expect(screen.getByText('آخرین')).toBeInTheDocument()
    expect(screen.getByText(/پایین‌تر از بیلد/)).toHaveTextContent('۹')
    expect(screen.queryByRole('button', { name: 'ثبت نسخهٔ جدید' })).not.toBeInTheDocument()
  })

  it('an operator registers a mandatory release with a reason', async () => {
    const calls = setup('operator')
    await userEvent.click(await screen.findByRole('button', { name: 'ثبت نسخهٔ جدید' }))
    const dialog = await screen.findByRole('dialog')
    const submit = within(dialog).getByRole('button', { name: 'ثبت' })
    expect(submit).toBeDisabled()
    await userEvent.type(within(dialog).getByLabelText('شمارهٔ بیلد'), '11')
    await userEvent.type(within(dialog).getByLabelText('نام نسخه'), '1.0.6')
    await userEvent.type(within(dialog).getByLabelText('تغییرات این نسخه'), 'باگ‌ها درست شد')
    await userEvent.click(within(dialog).getByLabelText(/به‌روزرسانی اجباری/))
    expect(within(dialog).getByText(/همین الان در فروشگاه/)).toBeInTheDocument()
    await userEvent.type(within(dialog).getByLabelText(/دلیل/), 'منتشر شد')
    await userEvent.click(submit)

    await waitFor(() => expect(calls.some((c) => c.init?.method === 'POST')).toBe(true))
    expect(calls.find((c) => c.init?.method === 'POST')!.body).toEqual({
      build_number: 11, version_name: '1.0.6', changelog: 'باگ‌ها درست شد', mandatory: true, store_url: '', reason: 'منتشر شد',
    })
  })

  it('refuses a build that is already registered and a bad link', async () => {
    setup('operator')
    await userEvent.click(await screen.findByRole('button', { name: 'ثبت نسخهٔ جدید' }))
    const dialog = await screen.findByRole('dialog')
    await userEvent.type(within(dialog).getByLabelText('شمارهٔ بیلد'), '9')
    expect(within(dialog).getByText('این بیلد قبلاً ثبت شده است.')).toBeInTheDocument()
    await userEvent.type(within(dialog).getByLabelText(/لینک فروشگاه/), 'javascript:alert(1)')
    expect(within(dialog).getByText(/باید با http/)).toBeInTheDocument()
  })
})
