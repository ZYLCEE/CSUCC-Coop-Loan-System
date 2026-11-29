import { getSupabaseClient } from "./supabase";

export async function documentsRequest<T>(query = "", init: RequestInit = {}): Promise<T> {
  const { data } = await getSupabaseClient().auth.getSession();
  if (!data.session) throw new Error("Your session expired. Sign in again.");
  const headers = new Headers(init.headers);
  headers.set("Authorization", "Bearer " + data.session.access_token);
  if (init.body && !(init.body instanceof FormData)) headers.set("Content-Type", "application/json");
  const response = await fetch("/api/admin/documents" + (query ? "?" + query : ""), { ...init, headers, cache: "no-store" });
  const result = await response.json();
  if (!response.ok) throw new Error(result.error ?? "The document request could not be completed.");
  return result as T;
}

export async function documentsFileRequest(query: string, signal: AbortSignal): Promise<{ blob: Blob; contentType: string }> {
  const { data } = await getSupabaseClient().auth.getSession();
  if (!data.session) throw new Error("Your session expired. Sign in again.");
  const response = await fetch("/api/admin/documents?operation=content&" + query, {
    headers: { Authorization: "Bearer " + data.session.access_token },
    cache: "no-store",
    signal,
  });
  if (!response.ok) {
    const result = await response.json().catch(() => null);
    throw new Error(result?.error ?? "The document could not be loaded for automatic checking.");
  }
  return { blob: await response.blob(), contentType: response.headers.get("content-type") ?? "" };
}
