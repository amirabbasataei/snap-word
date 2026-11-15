import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { api } from './api'

export interface AppRelease {
  build_number: number
  version_name: string
  changelog: string
  mandatory: boolean
  store_url: string
  created_by: string
  created_at: string
  updated_at: string
}

/** Same limits as the server (service.MaxReleaseChangelogLen …) — the server stays the authority. */
export const RELEASE_LIMITS = { versionName: 20, changelog: 2000, storeUrl: 300, maxBuild: 10_000_000 }
const STORE_URL_RE = /^(https?|bazaar|myket|market):\/\/\S+$/i

export function validStoreUrl(url: string): boolean {
  const u = url.trim()
  return u === '' || (u.length <= RELEASE_LIMITS.storeUrl && STORE_URL_RE.test(u))
}

const KEY = ['admin', 'app-releases']

export function useReleases() {
  return useQuery({
    queryKey: KEY,
    queryFn: ({ signal }) => api<AppRelease[]>('/app-releases', { signal }),
  })
}

export type ReleaseFields = Pick<AppRelease, 'build_number' | 'version_name' | 'changelog' | 'mandatory' | 'store_url'>

export type ReleaseAction =
  | ({ type: 'create'; reason: string } & ReleaseFields)
  | ({ type: 'update'; reason: string } & ReleaseFields)
  | { type: 'delete'; build_number: number; reason: string }

function request(a: ReleaseAction): Promise<unknown> {
  switch (a.type) {
    case 'create':
      return api('/app-releases', {
        method: 'POST',
        body: {
          build_number: a.build_number, version_name: a.version_name, changelog: a.changelog,
          mandatory: a.mandatory, store_url: a.store_url, reason: a.reason,
        },
      })
    case 'update':
      return api(`/app-releases/${a.build_number}`, {
        method: 'PUT',
        body: { version_name: a.version_name, changelog: a.changelog, mandatory: a.mandatory, store_url: a.store_url, reason: a.reason },
      })
    case 'delete':
      return api(`/app-releases/${a.build_number}`, { method: 'DELETE', body: { reason: a.reason } })
  }
}

export function useReleaseAction() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: request,
    onSettled: () => void qc.invalidateQueries({ queryKey: KEY }),
  })
}
