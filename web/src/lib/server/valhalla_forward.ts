import { handleError } from "#lib/util/api_util.ts";
import type { RequestEvent } from "@sveltejs/kit";

export type ValhallaEndpoint = "route" | "height" | "navigate" | "trace-route";

/**
 * Forwards the JSON body unchanged to db and answers db's JSON. db validates the body and
 * bounds each Valhalla request, so there is no timeout here: a shorter bound would report a
 * failure for a request db still completes.
 */
export async function forwardValhalla(
  event: RequestEvent,
  endpoint: ValhallaEndpoint,
): Promise<Response> {
  if (!event.locals.user) {
    return Response.json({ message: "Unauthorized" }, { status: 401 });
  }

  try {
    const body = await event.request.json();
    const result = await event.locals.pb.send<unknown>(`/valhalla/${endpoint}`, {
      method: "POST",
      body,
      fetch: event.fetch,
    });

    return Response.json(result);
  } catch (e) {
    return handleError(e);
  }
}
