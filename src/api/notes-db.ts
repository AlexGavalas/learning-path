import { turso } from '~lib/turso';
import type { NoteDBEntry } from '~types/notes';

export const searchNotes = async (query: string): Promise<NoteDBEntry[]> => {
    const text = query.trim();

    if (!text) {
        return [];
    }

    const MIN_TRIGRAM_LENGTH = 3;
    const isShortQuery = Array.from(text).length < MIN_TRIGRAM_LENGTH;
    const pattern = isShortQuery
        ? `%${text.replace(/[\\%_]/gu, '\\$&')}%`
        : `"${text.replace(/"/gu, '""')}"`;

    const { rows } = await turso.execute({
        args: [pattern],
        sql: isShortQuery
            ? "SELECT * FROM notes_fts WHERE line LIKE ? ESCAPE '\\'"
            : 'SELECT * FROM notes_fts WHERE line MATCH ?',
    });

    return rows as unknown as NoteDBEntry[];
};
