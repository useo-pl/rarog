/**
 * The control commands behind `POST /api/sessions/:id/model`: the text of `/model`, `/effort` and the ultracode switch
 * the manager types into a pane. A pure function without the manager.
 */
import type { EffortLevel } from '@rarog/shared';
import { ULTRACODE_COMMANDS } from '../herdr/commands/index.ts';

/**
 * Komendy sterujące dla `POST /api/sessions/:id/model`.
 *
 * Osobna, czysta funkcja, bo to jest JEDYNE miejsce w Rarogu, w którym powstaje tekst
 * `/model …` — i chcemy je mieć pod testem bez managera. Kolejność jest istotna: `/model`
 * przestawia model i otwiera dialog potwierdzenia, więc `/effort` musi iść PO nim (inaczej
 * trafiłby w otwarty dialog).
 *
 * `model: ''` znaczy „model domyślny konta" (pierwsza pozycja listy) i NIE jest komendą —
 * `/model` bez argumentu otwiera w CLI interaktywny wybór, czyli dialog, którego Rarog nie
 * umie obsłużyć. Puste wejście daje pustą listę i 400 u wołającego.
 *
 * Komenda ultracode idzie NA KOŃCU, z form rejestru (`ULTRACODE_COMMANDS`): od 2.1.284 wybór poziomu
 * ultracode nie wyłącza, ale CLI starsze robiło to przy `/effort <poziom>`, więc ostatnie słowo ma przełącznik.
 */
export function modelCommands(
  patch: { model?: string; effort?: EffortLevel | null; ultracode?: boolean },
): string[] {
  const commands: string[] = [];
  if (patch.model !== undefined && patch.model !== '') commands.push(`/model ${patch.model}`);
  // `effort: null` = „wróć do domyślnego": Rarog nie wysyła na to komendy. Docs (`model-config.md`,
  // „Set the effort level”): goły `/effort` otwiera suwak (dialog), a `/effort auto`
  // czyści zapisany poziom aktywnego modelu; czy Rarog ma je wysyłać, czeka na decyzję. Kasowanie
  // effortu zostaje przy zakładaniu nowej sesji.
  if (patch.effort !== undefined && patch.effort !== null) {
    commands.push(`/effort ${patch.effort}`);
  }
  if (patch.ultracode !== undefined) commands.push(patch.ultracode ? ULTRACODE_COMMANDS.on : ULTRACODE_COMMANDS.off);
  return commands;
}
