import { MEILI_URL, ORIGIN } from '$app/env/private'
import { PUBLIC_DISABLE_SIGNUP, PUBLIC_POCKETBASE_URL } from '$app/env/public'
import type { Settings } from '#lib/models/settings.ts'

import PocketBase, { ClientResponseError } from 'pocketbase'
import { isRouteProtected } from '#lib/util/authorization_util.ts'
import { error, redirect, type RequestEvent } from '@sveltejs/kit'
import { sequence, type Handle } from '@sveltejs/kit/hooks'
import { Meilisearch } from 'meilisearch'
import { locale } from 'svelte-i18n'
import type { Actor } from '#lib/models/activitypub/actor.ts'
import { normalizeLocale } from '#lib/i18n/locales.ts'
import { handleError } from '#lib/util/api_util.ts'
import { ACCOUNT_SUSPENDED_HEADER, SUSPENDED_LOGIN_PATH, isAccountSuspended } from '#lib/util/account_suspended.ts'
import { apiErrorsAsJson, isApiRequest } from '#lib/server/api_errors.ts'
import { wrapBlockAware } from '#lib/server/block_filter.ts'
import { clientAddress, settleOnAbort } from '#lib/server/http.ts'
import { limitRequestBodies } from '#lib/server/request_body.ts'

const SEARCH_TOKEN_VERSION = 1;
const SEARCH_TOKEN_TTL_MS = 60 * 60 * 24 * 1000;
const HEALTH_PATH = "/api/v1/health";
// Budget for all PocketBase calls the auth hook makes for one request. Without
// it a hung PocketBase holds the request for undici's 300 s headers timeout.
const AUTH_BACKEND_TIMEOUT_MS = 10_000;

// adapter-node no longer applies ORIGIN to event.url, which otherwise
// defaults to https behind a plain-http deployment.
function publicOrigin(url: URL): string {
  return ORIGIN ? new URL(ORIGIN).origin : url.origin
}

function csrf(allowedPaths: string[]): Handle {
  return async ({ event, resolve }) => {
    const { request, url } = event;
    const forbidden =
      isFormContentType(request) &&
      (request.method === "POST" ||
        request.method === "PUT" ||
        request.method === "PATCH" ||
        request.method === "DELETE") &&
      request.headers.get("origin") !== publicOrigin(url) &&
      !allowedPaths.some(p => url.pathname.startsWith(p));

    if (forbidden) {
      const message = `Cross-site ${request.method} form submissions are forbidden`;
      if (isApiRequest(url) || request.headers.get("accept") === "application/json") {
        return Response.json({ message }, { status: 403 });
      }
      return new Response(message, { status: 403 });
    }

    return resolve(event);
  };
}

function isContentType(request: Request, ...types: string[]) {
  const type = request.headers.get("content-type")?.split(";", 1)[0].trim() ?? "";
  return types.includes(type.toLowerCase());
}
function isFormContentType(request: Request) {
  return isContentType(
    request,
    "application/x-www-form-urlencoded",
    "multipart/form-data",
    "text/plain",
  );
}

// No response (network failure or timeout) or a 5xx: the backend said nothing
// about the request, so nothing can be concluded from it.
function isBackendFailure(e: unknown) {
  return e instanceof ClientResponseError && (e.status === 0 || e.status >= 500)
}

// Answers without calling resolve, so the request is never handled as
// authenticated and neither queued nor exported cookies reach the client.
function backendUnavailable(url: URL) {
  if (isApiRequest(url)) {
    return Response.json({ message: "backend_unavailable" }, { status: 503 })
  }
  throw error(503, "The server is temporarily unavailable")
}

const SESSION_COOKIES = ['pb_auth', 'meilisearch_token'];

// Ends the session of a user whom the backend refuses as suspended. API
// requests get the coded refusal with the cookies deleted in the same answer;
// pages and data requests are redirected to the login page, which says why.
// A page redirect is thrown so that SvelteKit turns it into the right answer
// for data requests and adds the deleted cookies to it.
function endSuspendedSession(event: RequestEvent, pb: PocketBase, e: ClientResponseError, secure: boolean): Response {
  pb.authStore.clear()
  if (isApiRequest(event.url)) {
    const response = handleError(e)
    response.headers.set(ACCOUNT_SUSPENDED_HEADER, '1')
    for (const name of SESSION_COOKIES) {
      response.headers.append('set-cookie', `${name}=; Path=/; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; SameSite=Lax${secure ? '; Secure' : ''}`)
    }
    return response
  }
  for (const name of SESSION_COOKIES) {
    event.cookies.delete(name, { path: '/' })
  }
  throw redirect(302, SUSPENDED_LOGIN_PATH)
}

const auth: Handle = async ({ event, resolve }) => {
  const pb = new PocketBase(PUBLIC_POCKETBASE_URL)
  pb.beforeSend = (url, options) => {
    // Keep a plain object: the SDK reads headers by key after beforeSend
    // (e.g. to JSON-serialize the body), which a Headers instance breaks.
    const headers: Record<string, string> = {}
    for (const [key, value] of Object.entries(options.headers ?? {})) {
      if (key.toLowerCase() !== 'x-forwarded-for') headers[key] = value
    }
    const address = clientAddress(event)
    if (address) {
      headers['X-Forwarded-For'] = address
    }
    return { url, options: { ...options, headers } }
  }
  // event.request.url still carries the /__data.json suffix of client-side
  // navigations, which would hide the page path from the checks below.
  const { url } = event;

  // The health probe reports whether PocketBase is responding, so it must not
  // depend on the token checks and search-token fetch below: those can wait for
  // the full timeout or fail with a 500, and clients only treat 503 as offline.
  if (url.pathname === HEALTH_PATH) {
    event.locals.pb = pb
    return resolve(event)
  }

  // requestKey: null on the calls below is required: the SDK's auto-cancellation
  // replaces the signal of any request that has a key.
  const signal = AbortSignal.timeout(AUTH_BACKEND_TIMEOUT_MS);
  const backendFetch: typeof fetch = (input, init) => settleOnAbort(event.fetch(input, init), signal);

  // Handle API token based auth for API requests
  if (event.request.headers.has("Authorization") && url.pathname.startsWith("/api")) {
    const authHeader = event.request.headers.get("Authorization") as string;
    const apiToken = authHeader.replace("Bearer ", "");
    if (apiToken.startsWith("wanderer_key")) {
      try {
        const authData = await pb.send("/auth/token", {
          method: "POST",
          body: JSON.stringify({
            api_token: apiToken
          }),
          fetch: backendFetch,
          requestKey: null,
          signal,
        })
        pb.authStore.save(authData.token, authData.record)
      } catch (e) {
        // The key is valid but its owner is suspended: no cookie is involved.
        if (e instanceof ClientResponseError && isAccountSuspended(e)) {
          return handleError(e)
        }
        // Only a 401 rejects the token; a missing auth endpoint or a backend
        // failure is not a token rejection.
        if (e instanceof ClientResponseError && e.status === 401) {
          return Response.json({ message: "invalid_token" }, {
            status: 401,
            headers: { "WWW-Authenticate": 'Bearer error="invalid_token"' },
          })
        }
        if (isBackendFailure(e)) {
          return backendUnavailable(url)
        }
        throw error(500, "Failed to verify API token " + e)
      }

    }
  } else {
    // load the store data from the request cookie string
    pb.authStore.loadFromCookie(event.request.headers.get('cookie') || '')
  }


  const secure = publicOrigin(event.url).startsWith("https:")
  let meiliCookie = event.cookies.get('meilisearch_token');
  let meilisearchToken: string | undefined = undefined;
  const currentUserId = pb.authStore.record?.id || 'public';

  if (meiliCookie) {
    const [token, ownerId, version, expiresAtMs] = meiliCookie.split('|');

    if (ownerId === currentUserId && Number(version) === SEARCH_TOKEN_VERSION && Number(expiresAtMs) > Date.now() + 60_000) {
      meilisearchToken = token;
    } else {
      // Identity mismatch (e.g. just logged in/out), stale token version, or expired token
      event.cookies.delete('meilisearch_token', { path: '/' });
    }
  }

  if (!meilisearchToken) {
    try {
      const tokenResponse = await pb.send("/search/token", { method: "GET", fetch: backendFetch, requestKey: null, signal });
      meilisearchToken = tokenResponse.token
      const expiresAtMs = Date.now() + SEARCH_TOKEN_TTL_MS;
      event.cookies.set('meilisearch_token', `${meilisearchToken}|${currentUserId}|${SEARCH_TOKEN_VERSION}|${expiresAtMs}`, {
        path: '/',
        httpOnly: false,
        maxAge: SEARCH_TOKEN_TTL_MS / 1000,
        sameSite: 'lax',
        secure: secure
      });
    } catch (e) {
      if (isBackendFailure(e)) {
        return backendUnavailable(url)
      }
      if (e instanceof ClientResponseError && isAccountSuspended(e)) {
        return endSuspendedSession(event, pb, e, secure)
      }
      if (url.pathname.startsWith("/api")) {
        return handleError(e)
      }
      throw error(500, "Failed to invalidate meilisearch token: " + e)
    }

  }

  // validate the user existence and if the path is acceesible
  if (!pb.authStore.record && isRouteProtected(url)) {
    if (url.pathname.startsWith("/api")) {
      return Response.json({ message: "Unauthorized" }, { status: 401 })
    }
    throw redirect(302, '/login?r=' + url.pathname);
  } else if (pb.authStore.record && url.pathname === "/login") {
    throw redirect(302, '/');
  } else if (PUBLIC_DISABLE_SIGNUP === "true" && url.pathname === "/register") {
    throw redirect(302, '/');
  }

  try {
    // get an up-to-date auth store state by verifying and refreshing the loaded auth model (if any)
    if (pb.authStore.isValid) {
      await pb.collection('users').authRefresh({ requestKey: null, signal })
    }
  } catch (e) {
    // The cookie is client-supplied and still unverified, so any other outcome
    // must not continue as authenticated, nor log the user out.
    if (!(e instanceof ClientResponseError && (e.status === 401 || e.status === 403))) {
      return backendUnavailable(url)
    }
    if (isAccountSuspended(e)) {
      return endSuspendedSession(event, pb, e, secure)
    }
    pb.authStore.clear()
    event.cookies.delete('meilisearch_token', { path: '/' });
  }

  let settings: Settings | undefined;
  let actor: Actor | undefined;

  if (pb.authStore.record) {
    try {
      settings = await pb.collection('settings').getFirstListItem<Settings>(`user="${pb.authStore.record.id}"`, { requestKey: null, signal })
      actor = await pb.collection("activitypub_actors").getFirstListItem(`is_local=1&&user='${pb.authStore.record.id}'`, { requestKey: null, signal })
    } catch (e) {
      if (isBackendFailure(e)) {
        return backendUnavailable(url)
      }
      throw e
    }
  }
  const meiliHost = MEILI_URL;
  if (!meiliHost) {
    throw error(500, "Missing MEILI_URL");
  }
  const ms = new Meilisearch({ host: meiliHost, apiKey: meilisearchToken });

  event.locals.msUnfiltered = ms
  event.locals.ms = wrapBlockAware(ms, event)
  event.locals.pb = pb
  event.locals.user = pb.authStore.record
  if (event.locals.user) {
    event.locals.user.actor = actor?.id
  }
  event.locals.settings = settings

  const langHeader = event.request.headers.get('accept-language')?.split(',')[0]
  const lang = settings?.language ?? langHeader

  if (lang) {
    const normalizedLocale = normalizeLocale(lang)
    locale.set(normalizedLocale)
    if (pb.authStore.record) {
      pb.authStore.record!.language = normalizedLocale;
    }
  }

  const response = await resolve(event)

  // send back the default 'pb_auth' cookie to the client with the latest store state
  const pbCookie = pb.authStore.exportToCookie({ httpOnly: false, secure: secure, sameSite: "Lax" });
  if (pbCookie) {
    response.headers.append('set-cookie', pbCookie);
  }


  return response
}

const removeLinkFromHeaders: Handle =
  async ({ event, resolve }) => {
    const response = await resolve(event);
    response.headers.delete('link');
    return response;
  }


export const handle = sequence(apiErrorsAsJson, limitRequestBodies, csrf(['/api/v1']), auth, removeLinkFromHeaders)