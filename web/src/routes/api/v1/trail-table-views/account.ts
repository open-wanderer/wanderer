// A tab can still show the previous account while the session refreshes.
// Check before reading even an empty list, which carries no owner information.
export function checkAccount(request: Request, userId: string) {
    const expected = request.headers.get("X-Expected-User");
    if (expected !== null && expected !== userId) {
        return Response.json({ message: "Account changed" }, { status: 412 });
    }
}
