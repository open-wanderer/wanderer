import { clientAddress, settleOnAbort } from '#lib/server/http.ts';
import type { RequestEvent } from '@sveltejs/kit';
import { z } from 'zod';

export const TrackParamsSchema = z.object({ id: z.string().regex(/^[a-z0-9]{15}$/) });
export const TrackQuerySchema = z.object({ share: z.string().min(1).max(256).optional() });

const forwardedRequestHeaders = ['If-None-Match', 'If-Modified-Since'];
// Only these backend headers reach the client. The files proxy copies every
// header, and after Node's fetch has decoded a body that leaves a stale
// Content-Encoding on it (RESEARCH Pitfall 2); the track is opaque gzip bytes.
const forwardedResponseHeaders = ['Content-Type', 'Content-Length', 'ETag', 'Last-Modified'];

const BACKEND_HEADERS_TIMEOUT_MS = 30_000;

// The same URL answers differently as the record's view rule, share token or
// track file change, so every response revalidates.
const revalidate = { 'Cache-Control': 'private, no-cache' };

export function trackBackendPath(kind: 'trail' | 'summit-log', id: string, share?: string): string {
  const path = `/${kind}/${id}/track`;
  return share ? `${path}?share=${encodeURIComponent(share)}` : path;
}

/**
 * Fetches a stored track from the internal Go backend with the caller's own
 * token and answers with the backend's gzip bytes unchanged.
 */
export async function proxyTrack(event: RequestEvent, backendPath: string): Promise<Response> {
  const headers: Record<string, string> = {
    Authorization: event.locals.pb.authStore.token ? `Bearer ${event.locals.pb.authStore.token}` : '',
  };
  for (const name of forwardedRequestHeaders) {
    const value = event.request.headers.get(name);
    if (value) {
      headers[name] = value;
    }
  }

  // PocketBase sees the visitor's address, as on every call through the SDK.
  const address = clientAddress(event);
  if (address) {
    headers['X-Forwarded-For'] = address;
  }

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), BACKEND_HEADERS_TIMEOUT_MS);
  let response: Response;
  try {
    response = await settleOnAbort(event.fetch(`${event.locals.pb.baseURL}${backendPath}`, {
      method: 'GET',
      headers,
      signal: controller.signal,
    }), controller.signal);
  } catch {
    if (controller.signal.aborted) {
      return Response.json({ message: 'track_backend_timeout' }, { status: 504, headers: revalidate });
    }
    return Response.json({ message: 'backend_unavailable' }, { status: 503, headers: revalidate });
  } finally {
    clearTimeout(timeout);
  }

  const responseHeaders: Record<string, string> = { ...revalidate };
  for (const name of forwardedResponseHeaders) {
    const value = response.headers.get(name);
    if (value) {
      responseHeaders[name] = value;
    }
  }
  if (response.status === 200 || response.status === 304) {
    responseHeaders['Content-Type'] = 'application/gzip';
  }

  return new Response(response.status === 304 ? null : response.body, {
    status: response.status,
    headers: responseHeaders,
  });
}
