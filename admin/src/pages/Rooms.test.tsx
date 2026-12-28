import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { render, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { formatSignedNumber } from '@/lib/fa'
import type { RoomMatchDetail, RoomMatchItem, RoomMatchPage, RoomsLive } from '@/lib/rooms'
import { RoomDetail } from './RoomDetail'
import { Rooms, roomParamsFromUrl } from './Rooms'

const A = '11111111-1111-1111-1111-111111111111'
const B = '22222222-2222-2222-2222-222222222222'
const C = '33333333-3333-3333-3333-333333333333'

const player = (id: string, username: string, seat: number, extra: Partial<RoomMatchItem['players'][number]> = {}) => ({
  user_id: id, username, seat, place: null, final_count: null, out_reason: '' as const, fee_paid: 20, payout: 0, paid_at: null,
  ...extra,
})

const FINISHED: RoomMatchItem = {
  id: '70000000-0000-4000-8000-000000000001', mode: 'race', visibility: 'private', status: 'finished', entry_fee: 20,
  host_id: A, host_name: 'ali', winner_id: A, winner_name: 'ali',
  started_at: '2026-12-10T10:00:00Z', ended_at: '2026-12-10T10:01:30Z', duration_sec: 90, chain_length: 2, pot: 60, paid_out: 48, bots: [],
  players: [
    player(A, 'ali', 0, { place: 1, final_count: 0, payout: 36, paid_at: '2026-12-10T10:01:30Z' }),
    player(B, 'sara', 1, { place: 2, final_count: 4, payout: 12, paid_at: '2026-12-10T10:01:30Z' }),
    player(C, 'reza', 2, { final_count: 7, out_reason: 'left', paid_at: '2026-12-10T10:01:30Z' }),
  ],
}
const ABANDONED: RoomMatchItem = {
  ...FINISHED, id: '70000000-0000-4000-8000-000000000002', mode: 'elimination', visibility: 'public', status: 'abandoned',
  winner_id: '', winner_name: '', ended_at: '2026-12-12T11:00:00Z', duration_sec: 3600, chain_length: 0, pot: 40, paid_out: 40,
  players: [
    player(A, 'ali', 0, { payout: 20 }),
    player(B, 'sara', 1, { payout: 20 }),
  ],
}
const PAGE: RoomMatchPage = { items: [FINISHED, ABANDONED], total: 2, page: 1, page_size: 25 }

const LIVE: RoomsLive = {
  generated_at: '2026-12-14T10:00:00Z', rooms: 2, waiting: 1, active: 1, finished: 0, players: 5, connected: 4,
  list: [
    { room_id: 'abc', visibility: 'public', mode: 'race', status: 'active', host_name: 'ali', players: 4, bots: 2, alive: 3, connected: 4,
      seats: 6, fee: 20, pot: 80, round: 3, created_at: '2026-12-14T09:00:00Z' },
    { room_id: '', visibility: 'private', mode: 'elimination', status: 'waiting', host_name: 'sara', players: 2, bots: 0, alive: 2, connected: 2,
      seats: 4, fee: 0, pot: 0, round: 0, created_at: '2026-12-14T09:30:00Z' },
  ],
}

// A person and two bots: a bot came first, so there is no winner_id.
const WITH_BOTS: RoomMatchItem = {
  ...FINISHED, id: '70000000-0000-4000-8000-000000000003', entry_fee: 0, winner_id: '', winner_name: '', pot: 0, paid_out: 0,
  players: [player(A, 'ali', 0, { place: 2, final_count: 5, fee_paid: 0 })],
  bots: [
    { id: 'bot:1', name: 'ربات ۱', level: 'hard', seat: 1, place: 1, final_count: 0, out_reason: '' },
    { id: 'bot:2', name: 'ربات ۲', level: 'easy', seat: 2, place: 3, final_count: 9, out_reason: 'timeout' },
  ],
}

const DETAIL: RoomMatchDetail = {
  ...FINISHED,
  settings: { mode: 'race', seats: 3, fee: 20, turn_sec: 15, drop_ms: 500, floor_sec: 5, target: 20, rules: { skip: 'ش', reverse: 'ق' } },
  chain: [
    { player_id: A, username: 'ali', word: 'کتاب' },
    { player_id: B, username: 'sara', word: 'بهار' },
  ],
}

function wrap(ui: React.ReactNode, url: string) {
  return render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <MemoryRouter initialEntries={[url]}>{ui}</MemoryRouter>
    </QueryClientProvider>,
  )
}

interface Stubs {
  live?: () => Response
  list?: () => Response
  detail?: () => Response
  rooms?: boolean
}
function stub(s: Stubs = {}) {
  const fetchMock = vi.fn(async (url: string) => {
    if (url.includes('/party/live')) return (s.live ?? (() => Response.json({ data: LIVE })))()
    if (url.includes('/party/matches/')) return (s.detail ?? (() => Response.json({ data: DETAIL })))()
    if (url.includes('/party/matches')) return (s.list ?? (() => Response.json({ data: PAGE })))()
    if (url.includes('/settings/rooms')) {
      return Response.json({ data: { enabled: s.rooms ?? true, updated_at: null, updated_by: '' } })
    }
    throw new Error(`unexpected ${url}`)
  })
  vi.stubGlobal('fetch', fetchMock)
  return fetchMock
}
const urls = (m: ReturnType<typeof stub>, part: string) =>
  m.mock.calls.map((c) => String((c as unknown[])[0])).filter((u) => u.includes(part))

afterEach(() => vi.unstubAllGlobals())

describe('roomParamsFromUrl', () => {
  it('defaults and rejects unknown values', () => {
    expect(roomParamsFromUrl(new URLSearchParams(''))).toEqual({ q: '', mode: 'all', visibility: 'all', status: 'all', range: 'all', page: 1 })
    expect(roomParamsFromUrl(new URLSearchParams('mode=x&visibility=y&status=pending&range=z&page=0&q=ali'))).toEqual({
      q: 'ali', mode: 'all', visibility: 'all', status: 'all', range: 'all', page: 1,
    })
    expect(roomParamsFromUrl(new URLSearchParams('mode=race&visibility=private&status=abandoned&range=7d&page=3'))).toMatchObject({
      mode: 'race', visibility: 'private', status: 'abandoned', range: '7d', page: 3,
    })
  })
})

describe('Rooms page — live rooms', () => {
  it('shows the counts and the list; a private room has no id and no code', async () => {
    stub()
    wrap(<Rooms />, '/rooms')

    const live = (await screen.findByRole('heading', { name: 'اتاق‌های زنده' })).closest('section')!
    expect(await within(live).findByText('ali')).toBeInTheDocument()
    expect(within(live).getByText('sara')).toBeInTheDocument()
    expect(within(live).getByText('در انتظار بازیکن', { selector: 'span' })).toBeInTheDocument()
    expect(within(live).getByText('رایگان')).toBeInTheDocument()
    expect(within(live).getByText('۳ از ۶')).toBeInTheDocument() // 3 still in of 6 seats
    expect(within(live).getAllByText(/ربات/)).toHaveLength(1) // only the room that has bots
    expect(within(live).getByText('· ۲ ربات')).toBeInTheDocument()
    expect(within(live).getByText('بازیکن در اتاق‌ها').nextSibling).toHaveTextContent('۵')
    expect(live.querySelectorAll('a')).toHaveLength(0) // nothing to click: no ids to follow
  })

  it('says so when no room is open', async () => {
    stub({ live: () => Response.json({ data: { ...LIVE, rooms: 0, waiting: 0, active: 0, players: 0, connected: 0, list: [] } }) })
    wrap(<Rooms />, '/rooms')
    expect(await screen.findByText('الان اتاقی باز نیست.')).toBeInTheDocument()
  })

  it('shows a retryable error without hiding the matches', async () => {
    let calls = 0
    stub({
      live: () => (++calls === 1 ? Response.json({ error: { code: 'internal_error', message: 'x' } }, { status: 500 }) : Response.json({ data: LIVE })),
    })
    wrap(<Rooms />, '/rooms')
    expect(await screen.findByRole('link', { name: 'reza' })).toBeInTheDocument() // the matches table loaded anyway
    const alert = await screen.findByRole('alert')
    expect(alert).toHaveTextContent('خطای داخلی سرور')
    await userEvent.click(within(alert).getByRole('button', { name: /تلاش دوباره/ }))
    expect(await screen.findByText('۳ از ۶')).toBeInTheDocument()
  })

  it('shows whether the switch is on', async () => {
    stub({ rooms: false })
    wrap(<Rooms />, '/rooms')
    expect(await screen.findByText('اتاق‌ها بسته است')).toBeInTheDocument()
  })
})

describe('Rooms page — matches', () => {
  it('lists matches with players and results, and links to the user and the detail', async () => {
    const fetchMock = stub()
    wrap(<Rooms />, '/rooms?mode=race&visibility=private&status=finished&range=7d&q=ali')

    expect(await screen.findByRole('link', { name: 'reza' })).toHaveAttribute('href', `/users/${C}`)
    // The winner is marked; a race leaver has no rank and says why; an abandoned match ranks nobody.
    expect(screen.getAllByText('برنده')).toHaveLength(1)
    expect(screen.getByText('رتبهٔ ۲')).toBeInTheDocument()
    expect(screen.getByText('بدون رتبه')).toBeInTheDocument()
    expect(screen.getByText('بازی را ترک کرد')).toBeInTheDocument()
    expect(screen.getAllByText('بدون رتبه (بازی رها شد)')).toHaveLength(2)
    expect(screen.getAllByRole('link', { name: /جزئیات بازی/ })[0]).toHaveAttribute('href', `/rooms/${FINISHED.id}`)

    const url = urls(fetchMock, '/party/matches?')[0]
    expect(url).toContain('mode=race')
    expect(url).toContain('visibility=private')
    expect(url).toContain('status=finished')
    expect(url).toContain('q=ali')
    expect(url).toContain('from=')
    expect(url).toContain('to=')
  })

  it('shows a retryable error', async () => {
    let calls = 0
    stub({ list: () => (++calls === 1 ? Response.json({ error: { code: 'internal_error', message: 'x' } }, { status: 500 }) : Response.json({ data: PAGE })) })
    wrap(<Rooms />, '/rooms')
    const retry = await screen.findAllByRole('button', { name: /تلاش دوباره/ })
    await userEvent.click(retry[retry.length - 1])
    expect(await screen.findByRole('link', { name: 'reza' })).toBeInTheDocument()
  })

  it('lists the bots beside the people, without a link, and marks a bot that won', async () => {
    stub({ list: () => Response.json({ data: { ...PAGE, items: [WITH_BOTS], total: 1 } }) })
    wrap(<Rooms />, '/rooms')
    const bot = (await screen.findByText('ربات ۱')).closest('li')!
    expect(bot).toHaveTextContent('سخت')
    expect(bot).toHaveTextContent('برنده')
    expect(bot.querySelector('a')).toBeNull()
    expect(screen.getAllByText('برنده')).toHaveLength(1)
    expect(screen.getByText('ربات ۲').closest('li')).toHaveTextContent('رتبهٔ ۳')
  })

  it('says so when nothing was ever played, and when a filter matches nothing', async () => {
    stub({ list: () => Response.json({ data: { items: [], total: 0, page: 1, page_size: 25 } }) })
    const { unmount } = wrap(<Rooms />, '/rooms')
    expect(await screen.findByText('هنوز بازی گروهی‌ای شروع نشده است.')).toBeInTheDocument()
    unmount()
    wrap(<Rooms />, '/rooms?q=zzz')
    expect(await screen.findByText('بازی‌ای با این مشخصات پیدا نشد.')).toBeInTheDocument()
  })
})

describe('RoomDetail page', () => {
  function open(id: string) {
    return wrap(<Routes><Route path="/rooms/:id" element={<RoomDetail />} /></Routes>, `/rooms/${id}`)
  }

  it('shows players by place with fee and payout, the settings and the chain', async () => {
    stub()
    open(DETAIL.id)

    const table = (await screen.findByRole('heading', { name: 'بازیکنان' })).closest('section')!
    const rows = within(table).getAllByRole('row').slice(1)
    expect(rows).toHaveLength(3)
    expect(rows[0]).toHaveTextContent('رتبهٔ ۱')
    expect(rows[0]).toHaveTextContent('ali')
    expect(rows[0]).toHaveTextContent('۳۶ سکه')
    expect(rows[0]).toHaveTextContent('+۱۶')
    expect(rows[2]).toHaveTextContent('بدون رتبه')
    expect(rows[2]).toHaveTextContent('بازی را ترک کرد')
    expect(rows[2]).toHaveTextContent(formatSignedNumber(-20))
    expect(within(rows[0]).getByRole('link', { name: 'ali' })).toHaveAttribute('href', `/users/${A}`)

    const chain = screen.getByRole('list', { name: 'زنجیر کلمه‌ها' })
    expect(chain.querySelectorAll('li')).toHaveLength(2)
    expect(chain).toHaveTextContent('کتاب')
    expect(chain).toHaveTextContent('sara')
    expect(screen.getByText('برعکس: ق')).toBeInTheDocument()
    expect(screen.getByText('پرش: ش')).toBeInTheDocument()
    expect(screen.queryByText(/رها شد \(سرور/)).not.toBeInTheDocument()
  })

  it('shows the bots in their own table and names a bot that won', async () => {
    stub({ detail: () => Response.json({ data: { ...DETAIL, ...WITH_BOTS, chain: [{ player_id: 'bot:1', username: 'ربات ۱', word: 'کتاب' }] } }) })
    open(WITH_BOTS.id)
    const table = (await screen.findByRole('heading', { name: 'ربات‌ها' })).closest('section')!
    const rows = within(table).getAllByRole('row').slice(1)
    expect(rows).toHaveLength(2)
    expect(rows[0]).toHaveTextContent('رتبهٔ ۱')
    expect(rows[0]).toHaveTextContent('سخت')
    expect(rows[1]).toHaveTextContent('آسان')
    expect(rows[1]).toHaveTextContent('وقتش تمام شد')
    expect(table.querySelectorAll('a')).toHaveLength(0)
    expect(screen.getByText('برنده').nextSibling).toHaveTextContent('ربات ۱')
    expect(screen.getByRole('list', { name: 'زنجیر کلمه‌ها' })).toHaveTextContent('ربات ۱')
  })

  it('a match without bots has no bots table', async () => {
    stub()
    open(DETAIL.id)
    expect(await screen.findByRole('heading', { name: 'بازیکنان' })).toBeInTheDocument()
    expect(screen.queryByRole('heading', { name: 'ربات‌ها' })).not.toBeInTheDocument()
  })

  it('an abandoned match reads clearly: nobody ranked, fees given back', async () => {
    const abandoned: RoomMatchDetail = {
      ...ABANDONED, chain: [],
      settings: { mode: 'elimination', seats: 4, fee: 20, turn_sec: 15, drop_ms: 0, floor_sec: 5, target: 0, rules: {} },
    }
    stub({ detail: () => Response.json({ data: abandoned }) })
    open(abandoned.id)
    expect(await screen.findByRole('note')).toHaveTextContent('رها شد')
    expect(screen.getByRole('columnheader', { name: 'ورودی برگشتی' })).toBeInTheDocument()
    expect(screen.getAllByText('بدون رتبه (بازی رها شد)')).toHaveLength(2)
    expect(screen.getByText('زنجیری ذخیره نشده است', { exact: false })).toBeInTheDocument()
    expect(screen.getByText('بدون قانون')).toBeInTheDocument()
    expect(screen.queryByRole('columnheader', { name: /باقی‌مانده تا صفر/ })).not.toBeInTheDocument() // race only
  })

  it('a running match has no result yet', async () => {
    const running: RoomMatchDetail = { ...DETAIL, status: 'active', ended_at: null, duration_sec: null, winner_id: '', winner_name: '', chain: [],
      players: DETAIL.players.map((p) => ({ ...p, place: null, out_reason: '' as const, payout: 0, paid_at: null })) }
    stub({ detail: () => Response.json({ data: running }) })
    open(running.id)
    expect(await screen.findByRole('note')).toHaveTextContent('هنوز در جریان است')
    expect(screen.getAllByText('در بازی')).toHaveLength(3)
  })

  it('shows not-found for an unknown id', async () => {
    stub({ detail: () => Response.json({ error: { code: 'party_match_not_found', message: 'x' } }, { status: 404 }) })
    open('99999999-0000-4000-8000-000000000009')
    expect(await screen.findByText('۴۰۴')).toBeInTheDocument()
  })

  it('shows a retryable error for a server failure', async () => {
    let calls = 0
    stub({ detail: () => (++calls === 1 ? Response.json({ error: { code: 'internal_error', message: 'x' } }, { status: 500 }) : Response.json({ data: DETAIL })) })
    open(DETAIL.id)
    await userEvent.click(await screen.findByRole('button', { name: /تلاش دوباره/ }))
    await waitFor(() => expect(screen.getByRole('list', { name: 'زنجیر کلمه‌ها' })).toBeInTheDocument())
  })
})
