import { IntlMessageFormat } from 'intl-messageformat';
import { describe, expect, it } from 'vitest';

// Crowdin's PRs are approved without a review, so this is what stands between
// a broken translation and a release.

type Messages = { [key: string]: string | Messages };

const locales = Object.fromEntries(
    Object.entries(
        import.meta.glob<Messages>('./locales/*.json', { eager: true, import: 'default' }),
    ).map(([path, messages]) => [path.replace(/^.*\/|\.json$/g, ''), flatten(messages)]),
);

function flatten(messages: Messages, prefix = ''): Record<string, string> {
    return Object.assign(
        {},
        ...Object.entries(messages).map(([key, value]) =>
            typeof value === 'string'
                ? { [prefix + key]: value }
                : flatten(value, `${prefix}${key}.`),
        ),
    );
}

type Node = {
    type: number;
    value?: string;
    options?: Record<string, { value: Node[] }>;
    children?: Node[];
};

/** Names of the variables a message uses. Throws when it cannot be parsed. */
function variables(message: string, locale: string): string[] {
    const names = new Set<string>();
    const visit = (nodes: Node[]) => {
        for (const node of nodes) {
            // 0 is plain text, 7 the # of a plural, 8 a tag.
            if (node.type >= 1 && node.type <= 6) names.add(node.value!);
            Object.values(node.options ?? {}).forEach((option) => visit(option.value));
            visit(node.children ?? []);
        }
    };
    visit(new IntlMessageFormat(message, locale).getAst() as Node[]);
    return [...names].sort();
}

const english = locales.en;

describe.each(Object.keys(locales))('%s translations', (locale) => {
    const messages = Object.entries(locales[locale]).filter(([, message]) => message !== '');

    it('only translate existing strings', () => {
        expect(messages.map(([key]) => key).filter((key) => !(key in english))).toEqual([]);
    });

    it('can be parsed and use the same variables as the English string', () => {
        const problems = messages.flatMap(([key, message]) => {
            try {
                const expected = variables(english[key] ?? '', 'en').join();
                const actual = variables(message, locale).join();
                return expected === actual ? [] : [`${key}: expected {${expected}}, got {${actual}}`];
            } catch (error) {
                return [`${key}: ${error}`];
            }
        });
        expect(problems).toEqual([]);
    });

    it('contain no HTML', () => {
        expect(messages.filter(([, message]) => /<[a-z!/]/i.test(message))).toEqual([]);
    });
});
