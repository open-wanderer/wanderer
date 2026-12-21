// jsdom has no ResizeObserver. Nothing changes size there either, so an
// observer that never reports is enough for components that create one.
globalThis.ResizeObserver ??= class {
    observe() {}
    unobserve() {}
    disconnect() {}
};
