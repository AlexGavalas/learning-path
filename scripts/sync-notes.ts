import type { Client } from '@libsql/client';
import type { SimpleGit } from 'simple-git';

import { replaceNoteIndex } from './note-index';

export const syncNotes = async (
    client: Pick<Client, 'batch'>,
    git: Pick<SimpleGit, 'raw' | 'show'>,
): Promise<void> => {
    // Disable rename detection so renames remove the old filename as well.
    const changedFiles = await git.raw([
        'diff',
        '--name-only',
        '-z',
        '--no-renames',
        'HEAD~',
        'HEAD',
        '--',
        'src/content/notes',
    ]);

    const existingFiles = await git.raw([
        'ls-tree',
        '-r',
        '--name-only',
        '-z',
        'HEAD',
        '--',
        'src/content/notes',
    ]);

    const currentFiles = new Set(existingFiles.split('\0'));

    for (const file of changedFiles.split('\0').filter(Boolean)) {
        if (!file.endsWith('.mdx')) {
            continue;
        }

        // Read the committed snapshot so uncommitted edits cannot leak into sync.
        const contents = currentFiles.has(file)
            ? await git.show([`HEAD:${file}`])
            : null;

        await replaceNoteIndex(client, file, contents);
    }
};
