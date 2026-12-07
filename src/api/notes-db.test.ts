import { turso } from '~lib/turso';

import { searchNotes } from './notes-db';

vi.mock('~lib/turso', async () => {
    const { createClient } = await import('@libsql/client');

    return { turso: createClient({ url: 'file::memory:' }) };
});

beforeAll(async () => {
    await turso.execute(
        'CREATE VIRTUAL TABLE notes_fts USING fts5(title, line, tokenize="trigram")',
    );
    const lines = [
        '[D2](https://github.com/d2lang/d2) - Diagram scripting language',
        'He said "hello" today',
        '100% coverage',
        'snake_case',
        'a\\b',
        '🦊🐻 animals',
    ];

    await turso.batch(
        lines.map((line) => ({
            args: ['Tools', line],
            sql: 'INSERT INTO notes_fts (title, line) VALUES (?, ?)',
        })),
        'write',
    );
});

afterAll(() => {
    turso.close();
});

describe('searchNotes', () => {
    it.each(['d2', 'D2', ' d2 ', 'd2l', 'https://github.com/d2lang/d2'])(
        'finds the D2 entry for %s',
        async (query) => {
            expect(await searchNotes(query)).toEqual([
                expect.objectContaining({
                    line: '[D2](https://github.com/d2lang/d2) - Diagram scripting language',
                }),
            ]);
        },
    );

    it.each([
        ['%', '100% coverage'],
        ['_', 'snake_case'],
        ['\\', 'a\\b'],
        ['🦊🐻', '🦊🐻 animals'],
        ['"hello"', 'He said "hello" today'],
        ['"', 'He said "hello" today'],
    ])('treats %s literally', async (query, line) => {
        expect(await searchNotes(query)).toEqual([
            expect.objectContaining({ line }),
        ]);
    });

    it.each(['', '   ', 'd2" OR "diagram', 'diagram language'])(
        'returns no matches for %s',
        async (query) => {
            expect(await searchNotes(query)).toEqual([]);
        },
    );
});
