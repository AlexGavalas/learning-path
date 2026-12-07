import type { Client, InStatement } from '@libsql/client';
import matter from 'gray-matter';
import path from 'node:path';

import type { NoteFrontmatter } from '~types/notes';

import { formatMarkdownLine, toISOString } from './helpers';

export const replaceNoteIndex = async (
    client: Pick<Client, 'batch'>,
    file: string,
    fileContents: string | null,
): Promise<void> => {
    const filename = path.basename(file, '.mdx');
    const statements: InStatement[] = [
        {
            args: [filename],
            sql: 'DELETE FROM notes_fts WHERE filename = ?',
        },
    ];

    if (fileContents !== null) {
        const { content, data } = matter(fileContents) as unknown as {
            content: string;
            data: NoteFrontmatter;
        };

        if (data.published !== false) {
            const created = toISOString(data.created);
            const updated = toISOString(data.updated);
            const lines = content
                .split('\n')
                .filter(Boolean)
                .filter((line) => line !== '---' && !/^#+\s/u.test(line))
                .map(formatMarkdownLine);

            statements.push(
                ...lines.map((line) => ({
                    args: [data.title, line, filename, created, updated],
                    sql: 'INSERT INTO notes_fts (title, line, filename, created, updated) VALUES (?, ?, ?, ?, ?)',
                })),
            );
        }
    }

    // A write batch commits the replacement atomically, including removals.
    await client.batch(statements, 'write');
};
