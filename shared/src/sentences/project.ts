/**
 * Sentences of the `project` area: open projects and the refusals of closing a project (`POST /api/projects/close`).
 *
 * A code has the form `project.<name>` in kebab-case. Entry format, argument kinds and the rule "a published code does
 * not change its meaning, arguments or template": `index.ts`. A sentence of the server's own for the app is made only
 * by `say` with a code from this file.
 */
import type { SentenceArea } from './index.ts';

export const PROJECT_SENTENCES = {
  'project.closing': { en: 'This project is already closing.' },
  'project.herdr-unavailable': { en: "herdr is unavailable right now. Nothing was closed. Try again when it's back." },
  'project.launch-off': {
    en: 'Closing a project needs pane control in herdr (RAROG_HERDR_LAUNCH=1). Nothing was closed.',
  },
  'project.restarting': { en: "A session of this project is restarting. Nothing was closed. Try again when it's done." },
  'project.send-off': {
    en: 'Closing a project needs the write channel to herdr (RAROG_HERDR_SEND=1). Nothing was closed.',
  },
  'project.terms-not-ready': {
    en: "The project's terminals aren't ready yet. Nothing was closed. Try again in a moment.",
  },
} as const satisfies SentenceArea;
