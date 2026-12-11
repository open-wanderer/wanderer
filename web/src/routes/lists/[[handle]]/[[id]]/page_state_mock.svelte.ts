// Reactive stand-ins for what the router hands the page: `$app/state` and the page data.
export const page = $state<{
    params: Record<string, string>;
    url: URL;
    data: { filter: unknown };
}>({
    params: {},
    url: new URL("https://wanderer.test/lists"),
    data: { filter: { q: "", author: "", shared: true, public: true, sort: "created", sortOrder: "+" } },
});

export const route = $state<{ data: any }>({ data: undefined });
