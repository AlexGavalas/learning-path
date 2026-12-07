import 'dotenv/config';
import ora from 'ora';
import { simpleGit } from 'simple-git';

import { turso } from '~lib/turso';

import { logger } from './logger';
import { syncNotes } from './sync-notes';

const spinner = ora({
    isEnabled: !process.env.IS_LEFTHOOK,
});

spinner.start('Syncing notes to database ...');

syncNotes(turso, simpleGit())
    .then(() => {
        spinner.succeed('Synced notes to database');
    })
    .catch((error) => {
        spinner.fail('Failed to sync notes to database ...');
        logger.error(error);
        process.exitCode = 1;
    });
