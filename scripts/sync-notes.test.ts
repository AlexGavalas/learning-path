import { createClient } from '@libsql/client';

import { replaceNoteIndex } from './note-index';
import { syncNotes } from './sync-notes';

const client = createClient({ url: 'file::memory:' });
const oldFile = 'src/content/notes/old.mdx';
const otherFile = 'src/content/notes/other.mdx';
const newFile = 'src/content/notes/new.mdx';
const document = (title: string, line: string, published = true) => `---
title: ${title}
created: '2026-01-01'
updated: '2026-12-04'
published: ${published}
---
# Heading

- ${line}
`;
const git = {
    raw: vi.fn(),
    show: vi.fn(),
};
const entries = async () => {
    const { rows } = await client.execute(
        'SELECT title, line, filename FROM notes_fts ORDER BY filename, line',
    );

    return rows;
};

beforeAll(async () => {
    await client.execute(`CREATE VIRTUAL TABLE notes_fts USING fts5(
        title, line, filename, created, updated, tokenize="trigram"
    )`);
});

beforeEach(async () => {
    git.raw.mockReset();
    git.show.mockReset();
    await client.execute('DELETE FROM notes_fts');
    await replaceNoteIndex(client, oldFile, document('Old', 'Shared entry'));
    await replaceNoteIndex(
        client,
        otherFile,
        document('Other', 'Shared entry'),
    );
});

afterAll(() => {
    client.close();
});

describe('syncNotes', () => {
    it('replaces a complete file and its metadata without deleting shared lines elsewhere', async () => {
        git.raw
            .mockResolvedValueOnce(`${oldFile}\0`)
            .mockResolvedValueOnce(`${oldFile}\0${otherFile}\0`);
        git.show.mockResolvedValue(document('Renamed title', 'D2'));

        await syncNotes(client, git);
        await syncNotes(client, {
            raw: vi.fn().mockResolvedValue(`${oldFile}\0${otherFile}\0`),
            show: vi
                .fn()
                .mockImplementation(([reference]: string[]) =>
                    Promise.resolve(
                        reference.includes('/old.mdx')
                            ? document('Renamed title', 'D2')
                            : document('Other', 'Shared entry'),
                    ),
                ),
        });

        expect(await entries()).toEqual([
            { filename: 'old', line: 'D2', title: 'Renamed title' },
            { filename: 'other', line: 'Shared entry', title: 'Other' },
        ]);
        expect(git.show).toHaveBeenCalledWith([`HEAD:${oldFile}`]);
    });

    it('removes unpublished entries', async () => {
        git.raw
            .mockResolvedValueOnce(`${oldFile}\0`)
            .mockResolvedValueOnce(`${oldFile}\0`);
        git.show.mockResolvedValue(document('Old', 'Private', false));

        await syncNotes(client, git);

        expect(await entries()).toEqual([
            { filename: 'other', line: 'Shared entry', title: 'Other' },
        ]);
    });

    it('handles a rename as deletion of the old file and insertion of the new file', async () => {
        git.raw
            .mockResolvedValueOnce(`${oldFile}\0${newFile}\0`)
            .mockResolvedValueOnce(`${newFile}\0${otherFile}\0`);
        git.show.mockResolvedValue(document('New', 'New entry'));

        await syncNotes(client, git);

        expect(await entries()).toEqual([
            { filename: 'new', line: 'New entry', title: 'New' },
            { filename: 'other', line: 'Shared entry', title: 'Other' },
        ]);
        expect(git.raw).toHaveBeenCalledWith(
            expect.arrayContaining(['--no-renames', '-z']),
        );
        expect(git.show).toHaveBeenCalledTimes(1);
    });

    it('removes deleted files without trying to read them', async () => {
        git.raw
            .mockResolvedValueOnce(`${oldFile}\0`)
            .mockResolvedValueOnce(`${otherFile}\0`);

        await syncNotes(client, git);

        expect(await entries()).toEqual([
            { filename: 'other', line: 'Shared entry', title: 'Other' },
        ]);
        expect(git.show).not.toHaveBeenCalled();
    });

    it('rolls back the deletion when the replacement batch fails', async () => {
        await expect(
            replaceNoteIndex(
                {
                    batch: (statements, mode) =>
                        client.batch(
                            [
                                ...statements,
                                'INSERT INTO missing_table VALUES (1)',
                            ],
                            mode,
                        ),
                },
                oldFile,
                document('New', 'Replacement'),
            ),
        ).rejects.toThrow();

        expect(await entries()).toEqual([
            { filename: 'old', line: 'Shared entry', title: 'Old' },
            { filename: 'other', line: 'Shared entry', title: 'Other' },
        ]);
    });
});
