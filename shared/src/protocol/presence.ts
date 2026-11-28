/**
 * Protocol contract, presence area: the presence beacon `POST /api/presence` and how long it holds
 * (`PRESENCE_TTL_MS`).
 *
 * Re-exported unchanged by `shared/src/protocol.ts`; code imports the names from there.
 */
import { z } from 'zod';

/**
 * Beacon obecności (`POST /api/presence`) — jedyny kanał, którym klient mówi serwerowi
 * „patrzę" albo „już nie patrzę".
 *
 * Istnieje, bo obecności NIE DA SIĘ wywnioskować z otwartego strumienia SSE: iOS usypia apkę
 * w tle, a gniazdo potrafi jeszcze chwilę wisieć. Serwer widziałby wtedy „klient jest" przy
 * zgaszonym ekranie i wysyłał powiadomienia dokładnie wtedy, gdy nie miał prawa — czyli
 * powtórzyłby błąd hooków, tylko z innego powodu.
 *
 * Klient odpowiada na heartbeat SSE, DOPÓKI jest widoczny, i zgłasza zmianę od razu przy
 * `visibilitychange`. Koszt: jedno małe żądanie na 25 s przy otwartej apce, ZERO w tle.
 */
/**
 * Po tylu ms bez potwierdzenia serwer przestaje uważać klienta za obecnego.
 *
 * Stała mieszka w protokole, bo jest KONTRAKTEM między dwiema stronami, a nie szczegółem
 * którejś z nich: serwer po niej wygasza obecność, a klient musi odświeżać się wyraźnie
 * CZĘŚCIEJ — jedno zgubione żądanie na kiepskim LTE nie ma prawa zamienić patrzącego
 * człowieka w nieobecnego i wypchnąć powiadomienia, którego nikt nie chciał.
 *
 * 40 s covers two presence beacons of the native app (every 20 s), so one lost request is tolerated.
 */
export const PRESENCE_TTL_MS = 40_000;

export const presenceBodySchema = z.object({
  /**
   * Identyfikator KARTY, nie użytkownika — losowany przy starcie skryptu i żyjący tyle, co
   * dokument. Serwer używa go wyłącznie do odróżnienia dwóch urządzeń (telefon i iPad mogą
   * patrzeć naraz) i nie wiąże go z niczym trwałym.
   */
  clientId: z.string().min(1).max(64),
  /** `document.visibilityState !== 'hidden'`. */
  visible: z.boolean(),
  /**
   * Sesja, której TRANSKRYPT jest otwarty. Brak = lista, ustawienia, terminal.
   *
   * Osobna informacja od `visible` i o czym innym: `visible` gasi push (patrzysz w Raroga
   * gdziekolwiek), a to pole gasi sygnał o sesji, na którą i tak patrzysz.
   */
  sessionId: z.string().min(1).max(128).optional(),
});
