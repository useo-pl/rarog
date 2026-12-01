/**
 * Co jest PRACĄ w tle — jedno miejsce reguł.
 *
 * Manager (push „gotowe", restart sesji), ponowna kontrola pusha przed wysyłką i kafel Live
 * Activity pytają listę `backgroundTasks`, czy coś jeszcze pracuje, i każde pyta o co innego. Reguły RÓŻNIĄ
 * się między sobą i tak ma zostać: tu różnica ma nazwę, a zmiana którejkolwiek jest zmianą w tym
 * pliku. Wywołujący tylko pytają.
 *
 * - `done` push after a turn end → `tasksHoldingDonePush`: every task but a monitor and a subagent in standby that
 *   does not work in the session state (a number; the arming of the push and the check right before send ask it);
 * - owed `done` on silence without a turn → the same number above zero (the manager compares the list before and
 *   after a swap, and the state before and after a transition, and calls `NotifierLike.quiet` on the drop);
 * - turn of subagent work alone → `agentsWoken`: subagents in standby on the previous list and working on the new one
 *   (the manager adds them to the turn tally at every list swap);
 * - restart sesji na nowym CLI   → `tasksBlockRestart`:    każde zadanie poza monitorem, także czekające;
 * - zdanie odmowy restartu       → `onlyWaitingAgents`:    na liście stoją sami czekający subagenci;
 * - Live Activity "working" counter → `hasBackgroundWork`: a live task (`liveTask`) in the session state;
 * - zegar ciszy kafla (`isBusy`) → `hasOpenWorkflow`:      tylko otwarty przebieg workflow;
 * - lista przebiegów na kaflu    → `workflowsWithRun`:     workflow z odczytanym rozkładem.
 * - wait stage of a subagent on its own command → `ownCommandWaitOf` (the only reader of the clock; `merge.ts` sets
 *   the `ownCommandWait` field with it), thresholds `WAIT_LONG_MS` and `WAIT_STUCK_MS`, key of one wait `waitKey`.
 * - Live Activity counter "waiting" of a session after a turn → `stuckWait`: a wait at `stuck` on its list;
 * - edge of the stalled wait alarm → `stuckWaits`: a wait that reached `stuck` between two lists of the session
 *   (`conversation-lists.ts` asks at every list swap, `notify/stalled-wait.ts` delivers).
 *
 * A SUBAGENT IN STANDBY ON A KNOWN OWN COMMAND IS WORK. A subagent with `waitingSince` finished its turn and stands
 * because it waits on a background command it started itself ({@link waitsOnOwnCommand}); it has not finished, and
 * it moves on when the command ends. So it holds the `done` push and counts as tile work, at every wait stage: a wait
 * that never ends gets the stalled alarm at `stuck` (`stuckWaits`) instead of a `done`. In a session that ended
 * (`done`) or waits for a resume (`resumable`) it is a phantom ({@link phantomState}): the process that ran it is
 * gone and the list is never refreshed, so it is no work there. A subagent in standby without a known own command (it
 * waits on a monitor, a nested subagent or a command of unknown fate) is not work. One definition of standby stands in
 * {@link waitingAgent}, one of a standby that does not work in {@link restingStandby}. The restart blocks on either:
 * it kills the process with the agent and its commands.
 *
 * MONITOR NIE JEST PRACĄ. Monitor nie wykonuje pracy, tylko patrzy, a trwały nie ma terminu.
 * Nie wstrzymuje pusha „gotowe", nie liczy się do „pracuje" kafla
 * i nie blokuje restartu: restart traci najwyżej jego przyszłe zdarzenia, a agent może go uzbroić od
 * nowa. Blokada odbierałaby za to restart z apki, także po `cliUpdate`. Na liście zostaje i apka
 * go pokazuje. Definicja stoi w {@link watcher}; reguła dotyczy też monitorów ze starszych plików.
 *
 * Moduł jest CZYSTY. Apka ma własne lustro tych reguł w jednym pliku rdzenia
 * (`RarogCore/BackgroundTaskRules.swift`, te same nazwy funkcji) — opis obu stron:
 * `docs/background-tasks.md`.
 */
import type { BackgroundTask, OwnCommandWait, SessionState, WorkflowRun } from '@rarog/shared';

/** Lista z sesji: brak pola znaczy „nic nie leci", dokładnie jak pusta lista. */
type Tasks = readonly BackgroundTask[] | undefined;

/** From this age of a wait on an own command (`waitingSince` to now) the stage is `long`. */
export const WAIT_LONG_MS = 30 * 60_000;

/** From this age of a wait on an own command the stage is `stuck`. */
export const WAIT_STUCK_MS = 60 * 60_000;

/**
 * Subagent w POSTOJU: rodzaj `agent` z polem `waitingSince`. Skończył turę i czeka na własne
 * zadanie w tle — nie pracuje i nie skończył.
 *
 * Lista, którą dostają wywołujący, jest już po nakładkach z pliku subagenta (`merge.ts`): agent,
 * który sam ruszył, nie ma tu `waitingSince`. Pole przy zadaniu innego rodzaju nic nie znaczy
 * (kontrakt nadaje je tylko agentom) i takiego zadania czekającym nie robi.
 */
function waitingAgent(task: BackgroundTask): boolean {
  return task.kind === 'agent' && task.waitingSince !== undefined;
}

/** Monitor: zadanie, które patrzy, a nie pracuje. Rodzaj wystarcza, bez względu na kształt startu. */
function watcher(task: BackgroundTask): boolean {
  return task.kind === 'monitor';
}

/**
 * Push „gotowe": ile zadań wstrzymuje powiadomienie o końcu tury.
 *
 * Counts every listed task EXCEPT a monitor ({@link watcher}) and a subagent in standby that does not work in the
 * session `state` ({@link restingStandby}), without asking about the layout. A number above zero silences the `done`
 * class: `Stop` means "the main agent finished answering", not "the session finished its work". Two places ask it and
 * both get the same: the arming (`doneOrSilence` in `notify/policy.ts`, at the turn end) and the check before send
 * (`decide` there); a subagent that moved, or whose own command reached the list, in between cancels the armed push.
 *
 * A subagent in standby on its own command holds, at every wait stage: a command that never ends gets the stalled
 * alarm at `stuck`, not a `done`. It stops holding when the session ends or waits for a resume: its list is never
 * refreshed then, and a result it held goes out (the state change calls `quiet`, `sessions/conversation-lists.ts`).
 * Other tasks keep holding in those states. A monitor never holds: a durable one stands until the CLI process ends.
 *
 * The same number holds the owed `done`. The manager asks it before and after every list swap and every state change:
 * a drop from above zero to zero is background silence without a turn end, and the scheduler arms the owed result
 * then (`Notifier.quiet` in `notify/index.ts`); without it the result waited for a next turn end that may never come.
 */
export function tasksHoldingDonePush(state: SessionState, tasks: Tasks): number {
  return (tasks ?? []).reduce((count, task) => (restingStandby(state, task) || watcher(task) ? count : count + 1), 0);
}

/**
 * A subagent in standby ({@link waitingAgent}) that does not work in the session `state`: it has no known own
 * command, or the session ended or waits for a resume ({@link phantomState}) and the agent is a phantom.
 */
function restingStandby(state: SessionState, task: BackgroundTask): boolean {
  return waitingAgent(task) && (!waitsOnOwnCommand(task) || phantomState(state));
}

/**
 * One task: a subagent in standby ({@link waitingAgent}) with a known open own command (`ownTasks` not empty).
 */
function waitsOnOwnCommand(task: BackgroundTask): boolean {
  return waitingAgent(task) && (task.ownTasks?.length ?? 0) > 0;
}

/**
 * The wait stage of one task (`BackgroundTask.ownCommandWait`) at `nowMs`, or `undefined` when the task does not wait
 * on a known own command ({@link waitsOnOwnCommand}).
 *
 * The age runs from `waitingSince`, not from the start of the command or the agent: a command meant to run long (a dev
 * server started before the standby) must not count, and a new standby starts a new wait. This is the only rule that
 * reads the clock; `merge.ts` calls it on every emission, so the list goes out again on the first tick past a
 * threshold. An unreadable `waitingSince` or a clock behind it gives `short`: no proof of a long wait.
 */
export function ownCommandWaitOf(task: BackgroundTask, nowMs: number): OwnCommandWait | undefined {
  if (!waitsOnOwnCommand(task)) return undefined;
  const age = nowMs - Date.parse(task.waitingSince ?? '');
  if (age >= WAIT_STUCK_MS) return 'stuck';
  if (age >= WAIT_LONG_MS) return 'long';
  return 'short';
}

/**
 * Opaque key of one wait: the agent and the start of its standby. Present only on a task that carries
 * `ownCommandWait`, so it names the same wait across emissions while the stage grows, and a wake followed by a new
 * standby gives a new key. Callers compare keys and never read the two fields themselves.
 */
export function waitKey(task: BackgroundTask): string | undefined {
  if (task.ownCommandWait === undefined || !waitingAgent(task)) return undefined;
  return JSON.stringify([task.id, task.waitingSince]);
}

/** One wait on the edge of the alarm: its key, its agent and the agent's description (never the command). */
export interface StuckWait {
  readonly key: string;
  readonly agentId: string;
  readonly description?: string;
}

/** The waits of one list swap, for the stalled wait alarm. */
export interface StuckWaits {
  /** Waits on the edge, in list order. */
  readonly newly: readonly StuckWait[];
  /** Keys at `stuck` now. */
  readonly stuckKeys: readonly string[];
  /** Every wait on the new list, any stage. */
  readonly waitKeys: readonly string[];
}

/** A session that ended (`done`) or waits for a resume: an agent still on its list is a phantom for the rules. */
function phantomState(state: SessionState): boolean {
  return state === 'done' || state === 'resumable';
}

/**
 * Live Activity counter "waiting": a session after a turn (`waiting-input`) whose list has a wait at `stuck`. Such a
 * session counts as waiting, not as finished or working, and is not the tap target (`aggregateState` in
 * `notify/live-activity-state.ts`). Other states keep their own counter: a decision already waits, a turn works, and
 * `done` or `resumable` has a phantom agent. The stage is read from the field only (`ownCommandWaitOf` set it).
 */
export function stuckWait(state: SessionState, tasks: Tasks): boolean {
  return state === 'waiting-input' && (tasks ?? []).some((task) => task.ownCommandWait === 'stuck');
}

/**
 * The edge of the stalled wait alarm between two lists of one session: a wait whose key was below `stuck` on `before`
 * and is `stuck` on `after`. `short` → `stuck` is an edge (a sleeping Mac can skip `long`); a key absent from
 * `before`, or without a stage there (first list after a Rarog restart or a driver swap, an agent before its file was
 * read), is not, so a restart never repeats the alarm. Any session state gives the edge except a phantom one (`done`,
 * `resumable`), which also has nothing at `stuck`; its waits keep their keys in `waitKeys`.
 */
export function stuckWaits(state: SessionState, before: Tasks, after: Tasks): StuckWaits {
  const below = new Set((before ?? []).flatMap((task) => {
    const key = waitKey(task);
    return key !== undefined && task.ownCommandWait !== 'stuck' ? [key] : [];
  }));
  const waitKeys: string[] = [];
  const stuckKeys: string[] = [];
  const newly: StuckWait[] = [];
  for (const task of after ?? []) {
    const key = waitKey(task);
    if (key === undefined) continue;
    waitKeys.push(key);
    if (task.ownCommandWait !== 'stuck' || phantomState(state)) continue;
    stuckKeys.push(key);
    if (below.has(key)) {
      newly.push({ key, agentId: task.id, ...(task.description === undefined ? {} : { description: task.description }) });
    }
  }
  return { newly, stuckKeys, waitKeys };
}

/**
 * Subagents that woke between two lists of a session: in standby ({@link waitingAgent}) on the list `before`, on the
 * list `after` under the same id without `waitingSince` (the wake overlay of `merge.ts`). A subagent works in the
 * main pane, so herdr reports that pane as working although the main agent got no input; the manager counts these
 * wakes into the turn tally, and a turn with no input but a wake has no result (`noResultTurn` in
 * `notify/policy.ts`). Not a wake: an agent new on the list, one that came back from dormancy (it was off the list),
 * and one that woke and stood again between two lists (a new `waitingSince`).
 */
export function agentsWoken(before: Tasks, after: Tasks): number {
  const waiting = new Set((before ?? []).filter(waitingAgent).map((task) => task.id));
  return (after ?? []).filter((task) => task.kind === 'agent' && !waitingAgent(task) && waiting.has(task.id)).length;
}

/**
 * Restart sesji na nowym Claude Code: czy lista go blokuje.
 *
 * Każde zadanie na liście poza monitorem ({@link watcher}) blokuje, TAKŻE subagent w postoju
 * (ostrożność Raroga). Zmierzone na CLI
 * 2.1.296 (fixture `tasks/measured/resume-cli-2.1.296.jsonl`): po `/exit` z „Exit and stop tasks”
 * i `claude --resume` komenda subagenta kończy się meldunkiem `killed`, a subagent nie wraca. Docs
 * agent-view („The supervisor process”) mówią, że pod supervisorem komendy i subagenci w tle
 * przechodzą do następnego procesu; restartu panelu herdr bez „stop tasks” nie mierzyliśmy.
 */
export function tasksBlockRestart(tasks: Tasks): boolean {
  return (tasks ?? []).some((task) => !watcher(task));
}

/**
 * Restart sesji: na liście stoją SAMI czekający subagenci (i jest co najmniej jeden).
 *
 * Tylko do wyboru zdania odmowy: „W tle działa zadanie" byłoby wtedy nieprawdą, bo nic nie
 * działa — subagent stoi i czeka. Blokady nie zmienia ({@link tasksBlockRestart}).
 */
export function onlyWaitingAgents(tasks: Tasks): boolean {
  const list = tasks ?? [];
  return list.length > 0 && list.every(waitingAgent);
}

/**
 * Zadanie w tle, które jeszcze MIELI — dla licznika „pracuje" (lustro „pracuje w tle" listy).
 *
 * A task outside a workflow (a command, a subagent) works while it is listed, with two exceptions: a subagent in
 * standby that does not work in the session `state` ({@link restingStandby}: no known own command, or a phantom of a
 * session in `done` or `resumable`) and a monitor ({@link watcher}), which only watches. A workflow run with a layout
 * whose agents all finished does not work either (the same rule as {@link hasOpenWorkflow}): a task without a closing
 * entry in the jsonl (a killed CLI) would hang as working.
 */
function liveTask(state: SessionState, task: BackgroundTask): boolean {
  if (restingStandby(state, task) || watcher(task)) return false;
  return task.kind !== 'workflow' || openWorkflow(task);
}

/** Otwarte zadanie workflow: bez rozkładu („nie wiem"), bez agentów (start) albo z agentem w locie. */
function openWorkflow(task: BackgroundTask): boolean {
  if (task.kind !== 'workflow') return false;
  const run = task.run;
  return run === undefined || run.agents.length === 0 || run.agents.some((agent) => !agent.done);
}

/**
 * Live Activity "working" counter: a task on the list still works in the session `state` ({@link liveTask}). A session
 * after a turn whose tasks are all subagents in standby without a known own command or monitors does not count as
 * working; with an unread result it counts as finished. A subagent in standby on its own command counts as work,
 * except for the phantom agent of a session in `done` or `resumable`. Exception: a session after a turn with a wait
 * at `stuck` ({@link stuckWait}) counts as waiting, neither as working nor as finished; the caller asks that first.
 */
export function hasBackgroundWork(state: SessionState, tasks: Tasks): boolean {
  return (tasks ?? []).some((task) => liveTask(state, task));
}

/**
 * Kafel Live Activity, zegar ciszy: na liście jest OTWARTY przebieg workflow ({@link openWorkflow}).
 *
 * Ostrzej niż {@link hasBackgroundWork}, i celowo: serwer deweloperski albo monitor puszczony
 * w tle mieli bez końca, a kafel ma zejść po ciszy bez decyzji, tury i workflow.
 */
export function hasOpenWorkflow(tasks: Tasks): boolean {
  return (tasks ?? []).some(openWorkflow);
}

/**
 * Kafel Live Activity, lista przebiegów: zadania workflow z ODCZYTANYM rozkładem, w kolejności
 * listy. Przebieg bez rozkładu nie ma czego pokazać (liczy się tylko do zegara ciszy), a przebieg,
 * którego wszyscy agenci skończyli, stoi na kaflu, dopóki zadanie jest na liście.
 */
export function workflowsWithRun(tasks: Tasks): { task: BackgroundTask; run: WorkflowRun }[] {
  return (tasks ?? []).flatMap((task) =>
    (task.kind === 'workflow' && task.run !== undefined ? [{ task, run: task.run }] : []));
}
