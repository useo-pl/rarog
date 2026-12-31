/**
 * Whether a session can start on Google Vertex, for the capability `vertex` in the answers every app waits for
 * (`GET /api/version`, a pairing). The question reads the owner's settings file, whose disk may not answer for a long
 * time (a folder macOS asks the user about, a network disk), so the answer has a time limit.
 */

/** Far above the time of the read on a disk that answers. */
const ANSWER_LIMIT_MS = 150;

/**
 * `ready` ({@link createVertexReady} in `vertex-copy.ts`) with an answer within {@link ANSWER_LIMIT_MS}: a later one is
 * replaced by the last known, `false` before the first. Questions during one read share it, so a stuck disk holds one.
 */
export function boundedVertexReady(
  ready: () => Promise<boolean>, limitMs: number = ANSWER_LIMIT_MS,
): () => Promise<boolean> {
  let known = false;
  let reading: Promise<boolean> | null = null;
  return async () => {
    reading ??= ready().catch(() => false).then((answer) => {
      known = answer;
      reading = null;
      return answer;
    });
    let timer: ReturnType<typeof setTimeout> | undefined;
    const late = new Promise<boolean>((resolve) => { timer = setTimeout(() => { resolve(known); }, limitMs); });
    try {
      return await Promise.race([reading, late]);
    } finally {
      clearTimeout(timer);
    }
  };
}
