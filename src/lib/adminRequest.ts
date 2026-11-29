import { getSupabaseClient } from './supabase';

type CacheEntry = { expiresAt: number; value: unknown };
const responseCache = new Map<string, CacheEntry>();
const pendingRequests = new Map<string, Promise<unknown>>();
const cacheVersions = new Map<string, number>();
const dynamicResourceTtl = 10_000;
const resourceTtl: Record<string, number> = { general: 60_000 };
let observedUserId: string | null | undefined;
let authCacheListenerReady = false;

function clone<T>(value: T): T {
  return typeof structuredClone === 'function' ? structuredClone(value) : value;
}

function clearCacheForUser(userId?: string) {
  const keys = new Set([...responseCache.keys(), ...pendingRequests.keys()]);
  for (const key of keys) {
    if (!userId || key.startsWith(`${userId}:`)) {
      cacheVersions.set(key, (cacheVersions.get(key) ?? 0) + 1);
      responseCache.delete(key);
      pendingRequests.delete(key);
    }
  }
}

/** Client-memory cache only. API responses stay Cache-Control: no-store. */
export function invalidateAdminRequestCache(resource?: string) {
  if (!observedUserId) return;
  if (resource) {
    const key = `${observedUserId}:${resource}`;
    cacheVersions.set(key, (cacheVersions.get(key) ?? 0) + 1);
    responseCache.delete(key);
    pendingRequests.delete(key);
  } else clearCacheForUser(observedUserId);
}

export async function adminRequest(resource: string, init: RequestInit = {}) {
  const client = getSupabaseClient();
  if (!authCacheListenerReady) {
    client.auth.onAuthStateChange((event, session) => {
      const nextUserId = session?.user.id ?? null;
      if (event === 'SIGNED_OUT' || event === 'SIGNED_IN' || event === 'USER_UPDATED' || (observedUserId && observedUserId !== nextUserId)) clearCacheForUser();
      observedUserId = nextUserId;
    });
    authCacheListenerReady = true;
  }
  const { data } = await client.auth.getSession();
  if (!data.session) throw new Error('Sign in again to continue.');
  const userId = data.session.user.id;
  if (observedUserId !== userId) {
    clearCacheForUser();
    observedUserId = userId;
  }
  const headers = new Headers(init.headers);
  headers.set('Authorization', `Bearer ${data.session.access_token}`);
  if (init.body && !(init.body instanceof FormData)) headers.set('Content-Type', 'application/json');
  const method = (init.method ?? 'GET').toUpperCase();
  const cacheKey = `${userId}:${resource}`;
  const canCache = method === 'GET' && init.cache !== 'no-store' && ['active', 'loans', 'members', 'payments', 'general'].includes(resource);

  if (!canCache) {
    const response = await fetch(`/api/admin/resources?resource=${encodeURIComponent(resource)}`, { ...init, headers, cache: 'no-store' });
    const result = await response.json();
    if (!response.ok) throw new Error(result.error ?? 'Request failed.');
    if (method !== 'GET') invalidateAdminRequestCache();
    return result;
  }

  const cached = responseCache.get(cacheKey);
  if (cached && cached.expiresAt > Date.now()) return clone(cached.value);
  if (cached) responseCache.delete(cacheKey);
  const pending = pendingRequests.get(cacheKey);
  if (pending) return clone(await pending);

  const requestVersion = cacheVersions.get(cacheKey) ?? 0;
  const request = (async () => {
    const response = await fetch(`/api/admin/resources?resource=${encodeURIComponent(resource)}`, { ...init, headers, cache: 'no-store' });
    const result = await response.json();
    if (!response.ok) throw new Error(result.error ?? 'Request failed.');
    if ((cacheVersions.get(cacheKey) ?? 0) === requestVersion) {
      responseCache.set(cacheKey, { value: clone(result), expiresAt: Date.now() + (resourceTtl[resource] ?? dynamicResourceTtl) });
    }
    return result;
  })();
  pendingRequests.set(cacheKey, request);
  try { return clone(await request); }
  finally { if (pendingRequests.get(cacheKey) === request) pendingRequests.delete(cacheKey); }
}
