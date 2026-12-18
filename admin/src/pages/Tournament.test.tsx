import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { mount } from './content/testkit'
import { Tournament } from './Tournament'
import { TournamentDetail } from './TournamentDetail'
import { checkDraft } from './tournament/parts'
import { isoToIranLocal, iranLocalToIso, type TournamentDetail as Detail, type TournamentEdition } from '@/lib/tournament'

const E = (over: Partial<TournamentEdition> = {}): TournamentEdition => ({
  id: '11111111-1111-1111-1111-111111111111', title: 'تورنمنت جمعه', state: 'scheduled',
  starts_at: '2030-01-04T17:30:00Z', draw_at: '2030-01-04T17:25:00Z',
  capacity: 16, round_minutes: 30, no_show_minutes: 5, reminder_minutes_before: 10, draw_minutes_before: 5,
  prize_champion_coins: 1000, prize_champion_data_gb: 30, prize_finalist_coins: 500, prize_semi_coins: 200, prize_semi_badge: true,
  seated: 12, waiting: 2, champion_data_pending: false, ...over,
})

afterEach(() => vi.unstubAllGlobals())

describe('Iran wall clock helpers', () => {
  it('round-trips a datetime-local value through UTC+3:30', () => {
    expect(iranLocalToIso('2030-01-04T21:00')).toBe('2030-01-04T17:30:00.000Z')
    expect(isoToIranLocal('2030-01-04T17:30:00Z')).toBe('2030-01-04T21:00')
    expect(iranLocalToIso('')).toBeNull()
    expect(isoToIranLocal(undefined)).toBe('')
  })
})

describe('checkDraft', () => {
  const base = {
    title: 'x', startsAt: '2030-01-04T21:00', opensAt: '', capacity: '16', round: '30', noShow: '5', reminder: '10', draw: '5',
    champCoins: '1000', champData: '30', finalistCoins: '500', semiCoins: '200', semiBadge: true,
  }
  it('accepts Persian digits and mirrors the server limits', () => {
    expect(checkDraft({ ...base, round: '۳۰' }, true, 0).fields?.round_minutes).toBe(30)
    expect(checkDraft({ ...base, round: '4' }, true, 0).errors.round).toBeTruthy()
    expect(checkDraft({ ...base, noShow: '30' }, true, 0).errors.noShow).toBeTruthy()
    expect(checkDraft({ ...base, title: '  ' }, true, 0).fields).toBeUndefined()
    expect(checkDraft({ ...base, champData: '-5' }, true, 0).errors.champData).toBeTruthy()
    expect(checkDraft({ ...base, opensAt: '2030-01-04T21:00' }, true, 0).errors.opensAt).toBeTruthy()
  })
  it('takes only power-of-two capacities up to 256', () => {
    expect(checkDraft({ ...base, capacity: '256' }, true, 0).fields?.capacity).toBe(256)
    expect(checkDraft({ ...base, capacity: '100' }, true, 0).errors.capacity).toBeTruthy()
    expect(checkDraft({ ...base, capacity: '512' }, true, 0).errors.capacity).toBeTruthy()
  })
  it('a new tournament must start in the future, an edited one may not', () => {
    const later = Date.parse('2031-01-01T00:00:00Z')
    expect(checkDraft(base, true, later).errors.startsAt).toBeTruthy()
    expect(checkDraft(base, false, later).fields).toBeDefined()
  })
})

describe('Tournament list', () => {
  const list = [E(), E({ id: '22222222-2222-2222-2222-222222222222', title: 'تورنمنت قبلی', state: 'finished', champion_username: 'علی', champion_data_pending: true })]

  it('lists editions; a viewer cannot create', async () => {
    mount('viewer', <Tournament />, (url) => (url.includes('/admin/tournaments') ? Response.json({ data: list }) : undefined))
    expect(await screen.findByText('تورنمنت جمعه')).toBeInTheDocument()
    expect(screen.getAllByText('۱۲ از ۱۶')).toHaveLength(2)
    expect(screen.getByText('بستهٔ اینترنت قهرمان باید ارسال شود')).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'تورنمنت جدید' })).not.toBeInTheDocument()
  })

  it('an operator creates a tournament with a reason, times sent as UTC', async () => {
    const calls = mount('operator', <Tournament />, (url, init) => {
      if (init?.method === 'POST') return Response.json({ data: E() })
      return url.includes('/admin/tournaments') ? Response.json({ data: [] }) : undefined
    })
    await userEvent.click(await screen.findByRole('button', { name: 'تورنمنت جدید' }))
    const dialog = await screen.findByRole('dialog')
    const submit = within(dialog).getByRole('button', { name: 'ساخت تورنمنت' })
    expect(submit).toBeDisabled()
    await userEvent.type(within(dialog).getByLabelText('عنوان'), 'تورنمنت جمعه')
    // Jalali 1477/10/15 = 2099-01-04
    await userEvent.type(within(dialog).getByLabelText('شروع دور اول (تاریخ)'), '۱۴۷۷/۱۰/۱۵')
    await userEvent.type(within(dialog).getByLabelText('شروع دور اول (ساعت)'), '21:00')
    expect(within(dialog).getAllByText(/۱۴۷۷/).length).toBeGreaterThan(0)
    await userEvent.type(within(dialog).getByLabelText(/دلیل/), 'دورهٔ جدید')
    await waitFor(() => expect(submit).toBeEnabled())
    await userEvent.click(submit)
    await waitFor(() => expect(calls.some((c) => c.init?.method === 'POST')).toBe(true))
    expect(calls.find((c) => c.init?.method === 'POST')!.body).toMatchObject({
      title: 'تورنمنت جمعه', starts_at: '2099-01-04T17:30:00.000Z', registration_opens_at: null, round_minutes: 30,
      no_show_minutes: 5, prize_champion_coins: 1000, prize_semi_badge: true, reason: 'دورهٔ جدید',
    })
  })
})

describe('Tournament detail', () => {
  const finished: Detail = {
    edition: E({ state: 'finished', champion_id: 'u1', champion_username: 'ali', champion_data_pending: true }),
    players: [
      { user_id: 'u1', username: 'ali', phone: '09121111111', reminder: true, seat: 1, status: 'champion' },
      { user_id: 'u2', username: 'reza', phone: '', reminder: false, seat: 2, status: 'out' },
    ],
    waiting: [{ user_id: 'u3', username: 'sara', phone: '09123333333', reminder: false, seat: 0, waiting_since: '2030-01-03T10:00:00Z' }],
    rounds: [
      {
        size: 2, starts_at: '2030-01-04T19:00:00Z', ends_at: '2030-01-04T19:30:00Z',
        matches: [{ idx: 0, a: { user_id: 'u1', username: 'ali' }, b: { user_id: 'u2', username: 'reza' }, winner_id: 'u1', score_a: 300, score_b: 200, result: 'played', room_id: 'r1' }],
      },
    ],
    prizes: [
      { user_id: 'u1', username: 'ali', phone: '09121111111', tier: 'champion', coins: 1000, data_gb: 30, badge: true, claimed: true },
    ],
  }
  const url = `/tournaments/${finished.edition.id}`

  function setup(role: 'viewer' | 'operator') {
    return mount(role, <TournamentDetail />, (u, init) => {
      if (init?.method === 'POST') return Response.json({ data: {} })
      return u.includes('/admin/tournaments/') ? Response.json({ data: finished }) : undefined
    }, { path: '/tournament/:id', entry: `/tournament/${finished.edition.id}` })
  }

  it('shows the bracket, players and the waiting list', async () => {
    setup('viewer')
    expect(await screen.findByText('فینال')).toBeInTheDocument()
    expect(screen.getAllByText('ali').length).toBeGreaterThan(0)
    expect(screen.getAllByText('قهرمان').length).toBeGreaterThan(1) // prize badge and player status
    expect(screen.getByText('حذف‌شده')).toBeInTheDocument()
    expect(screen.getByText('sara')).toBeInTheDocument()
    expect(screen.getAllByText('بدون شماره').length).toBeGreaterThan(0)
    expect(screen.queryByRole('button', { name: 'ثبت ارسال بسته' })).not.toBeInTheDocument()
    expect(screen.getByText('ارسال نشده')).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: /لغو تورنمنت/ })).not.toBeInTheDocument()
  })

  it('an operator records the champion data package with a reason', async () => {
    const calls = setup('operator')
    await userEvent.click(await screen.findByRole('button', { name: 'ثبت ارسال بسته' }))
    const dialog = await screen.findByRole('dialog')
    await userEvent.type(within(dialog).getByLabelText(/دلیل/), 'بسته ارسال شد')
    await userEvent.click(within(dialog).getByRole('button', { name: 'ارسال شد' }))
    await waitFor(() => expect(calls.some((c) => c.init?.method === 'POST')).toBe(true))
    const post = calls.find((c) => c.init?.method === 'POST')!
    expect(post.url).toContain(`${url}/prizes/u1/paid`)
    expect(post.body).toEqual({ reason: 'بسته ارسال شد' })
    // a finished tournament can be neither edited nor cancelled
    expect(screen.queryByRole('button', { name: 'ویرایش' })).not.toBeInTheDocument()
    expect(screen.queryByRole('button', { name: /لغو تورنمنت/ })).not.toBeInTheDocument()
  })

  it('a scheduled tournament can be edited and cancelled by an operator', async () => {
    mount('operator', <TournamentDetail />, () => Response.json({
      data: { edition: E(), players: [], waiting: [], rounds: [], prizes: [] } satisfies Detail,
    }), { path: '/tournament/:id', entry: '/tournament/x' })
    expect(await screen.findByRole('button', { name: 'ویرایش' })).toBeInTheDocument()
    expect(screen.getByRole('button', { name: /لغو تورنمنت/ })).toBeInTheDocument()
    expect(screen.getByText('هنوز کسی ثبت‌نام نکرده است.')).toBeInTheDocument()
  })
})

describe('removing a player', () => {
  const detail = (state: TournamentEdition['state']): Detail => ({
    edition: E({ state }),
    players: [{ user_id: 'u1', username: 'ali', phone: '09121111111', reminder: false, seat: 1 }],
    waiting: [{ user_id: 'u3', username: 'sara', phone: '', reminder: false, seat: 0, waiting_since: '2030-01-03T10:00:00Z' }],
    rounds: [], prizes: [],
  })
  const open = (role: 'viewer' | 'operator', state: TournamentEdition['state']) =>
    mount(role, <TournamentDetail />, (_u, init) => Response.json({ data: init?.method === 'POST' ? {} : detail(state) }),
      { path: '/tournament/:id', entry: `/tournament/${E().id}` })

  it('an operator removes a seated player with a reason', async () => {
    const calls = open('operator', 'scheduled')
    expect(await screen.findByRole('button', { name: 'حذف sara' })).toBeInTheDocument()
    await userEvent.click(screen.getByRole('button', { name: 'حذف ali' }))
    const dialog = await screen.findByRole('dialog')
    expect(within(dialog).getByText(/نفر اول لیست انتظار/)).toBeInTheDocument()
    const submit = within(dialog).getByRole('button', { name: 'حذف بازیکن' })
    expect(submit).toBeDisabled()
    await userEvent.type(within(dialog).getByLabelText(/دلیل/), 'حساب فیک')
    await userEvent.click(submit)
    await waitFor(() => expect(calls.some((c) => c.init?.method === 'POST')).toBe(true))
    const post = calls.find((c) => c.init?.method === 'POST')!
    expect(post.url).toContain(`/tournaments/${E().id}/players/u1/remove`)
    expect(post.body).toEqual({ reason: 'حساب فیک' })
  })

  it.each([['viewer', 'scheduled'], ['operator', 'drawn']] as const)('is not offered to a %s on a %s tournament', async (role, state) => {
    open(role, state)
    expect((await screen.findAllByText('ali')).length).toBeGreaterThan(0)
    expect(screen.queryByRole('button', { name: /^حذف/ })).not.toBeInTheDocument()
  })
})

describe('Jalali date input', () => {
  it('rejects a Jalali date that does not exist and keeps the form invalid', async () => {
    mount('operator', <Tournament />, (url) => (url.includes('/admin/tournaments') ? Response.json({ data: [] }) : undefined))
    await userEvent.click(await screen.findByRole('button', { name: 'تورنمنت جدید' }))
    const dialog = await screen.findByRole('dialog')
    await userEvent.type(within(dialog).getByLabelText('شروع دور اول (تاریخ)'), '1405/13/40')
    expect(within(dialog).getByText(/تاریخ شمسی را مثل/)).toBeInTheDocument()
  })
})
