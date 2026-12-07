import 'dotenv/config';
import fs from 'node:fs/promises';
import path from 'node:path';
import ora from 'ora';

import { turso } from '~lib/turso';

import { logger } from './logger';
import { replaceNoteIndex } from './note-index';

const NOTES_DIR = path.join(process.cwd(), 'src/content/notes');

const spinner = ora();

const indexDocs = async (): Promise<void> => {
    await turso.execute('DELETE FROM notes_fts');

    const notes = await fs.readdir(NOTES_DIR);

    const profiler = logger.startTimer();

    for (const filename of notes) {
        const fileContents = await fs.readFile(
            `${NOTES_DIR}/${filename}`,
            'utf-8',
        );

        spinner.text = `Indexing contents of ${filename} ...`;
        spinner.start();

        await replaceNoteIndex(turso, filename, fileContents);

        spinner.succeed(`Indexed contents of ${filename}`);
    }

    profiler.done({ message: 'Indexed all docs' });
};

indexDocs().catch((error) => {
    spinner.fail('Failed to index docs');
    logger.error(error);
});
