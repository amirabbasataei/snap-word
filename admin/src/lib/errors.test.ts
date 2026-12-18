import { describe, expect, it } from 'vitest'
import { ApiError, errorMessageFor, messageOf } from './errors'

const CODES = [
  'invalid_credentials', 'rate_limited', 'csrf_required', 'admin_unauthorized',
  'insufficient_role', 'validation_error', 'internal_error',
  // A4 — users & economy
  'user_not_found', 'reason_required', 'invalid_amount', 'invalid_days', 'invalid_username',
  'username_taken', 'insufficient_coins', 'already_banned', 'not_banned',
  // A5 — content & catalogue
  'invalid_id', 'invalid_text', 'invalid_image', 'catalog_changed', 'invalid_date',
  'invalid_letter', 'date_not_editable', 'no_daily_challenge',
  // A6 — notifications
  'invalid_title', 'invalid_body', 'invalid_channels', 'invalid_route', 'invalid_audience', 'unknown_user',
  'fcm_not_configured', 'no_recipients', 'no_push_recipients', 'duplicate_recent',
  // Phase 30 — tournament
  'capacity_too_small', 'tournament_not_editable', 'player_not_in_tournament',
  // Phase 31 — group rooms
  'party_match_not_found',
]

describe('errorMessageFor', () => {
  it.each(CODES)('has a Persian message for %s', (code) => {
    const msg = errorMessageFor(code)
    expect(msg).toMatch(/[؀-ۿ]/)
    expect(msg).not.toBe(errorMessageFor('some_unknown_code'))
  })
  it('falls back for unknown or missing codes', () => {
    expect(errorMessageFor('whatever')).toBe(errorMessageFor(undefined))
  })
})

describe('messageOf', () => {
  it('uses the ApiError message and never leaks raw errors', () => {
    expect(messageOf(new ApiError(401, 'invalid_credentials'))).toBe(errorMessageFor('invalid_credentials'))
    expect(messageOf(new Error('boom: SQL syntax'))).toBe(errorMessageFor('unknown_error'))
  })
})
