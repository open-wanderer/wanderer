import { getContext, setContext } from "svelte";

const KEY = Symbol("profile-reveal");

/** Lets a profile tab tell the profile layout that its blocked content is currently shown. */
export type SetProfileRevealed = (revealed: boolean) => void;

export function provideProfileReveal(setter: SetProfileRevealed) {
    setContext(KEY, setter);
}

export function useProfileReveal(): SetProfileRevealed {
    return getContext<SetProfileRevealed | undefined>(KEY) ?? (() => {});
}
