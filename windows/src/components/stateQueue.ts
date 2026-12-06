/**
 * Monotonic single-slot deferred backend state queue.
 *
 * Prevents two P0 state-rollback bugs:
 * 1. An old snapshot deferred during Pinyin composition (then abandoned via Esc/blur)
 *    can NEVER overwrite a newer rendered state minutes later.
 * 2. A snapshot deferred while holding `pointerdown` on a tab/settings button can NEVER
 *    roll back the optimistic `click` transition on the next `setTimeout(..., 0)` tick.
 */

export interface SequencedState<T> {
  seq: number;
  state: T;
}

export class DeferredStateQueue<T> {
  private nextEventSeq = 0;
  private lastAppliedSeq = 0;
  private pending: SequencedState<T> | null = null;

  /** Assigns a strictly increasing sequence number to each backend `state-changed` event. */
  allocateSeq(): number {
    this.nextEventSeq += 1;
    return this.nextEventSeq;
  }

  /** Stashes a deferred backend snapshot if it is newer than the last applied state. */
  defer(seq: number, state: T): void {
    if (seq <= this.lastAppliedSeq) return;
    if (this.pending && seq < this.pending.seq) return;
    this.pending = { seq, state };
  }

  /** Marks `seq` as rendered and discards any pending snapshot at or before `seq`. */
  markApplied(seq: number): void {
    if (seq > this.lastAppliedSeq) {
      this.lastAppliedSeq = seq;
    }
    if (this.pending && this.pending.seq <= this.lastAppliedSeq) {
      this.pending = null;
    }
  }

  /**
   * Invalidates any pre-click deferred snapshot when an optimistic UI mutation
   * (tab switch, settings open/close, feedback clear) is dispatched along with an IPC call
   * that will push a fresh authoritative backend state.
   */
  invalidatePendingForOptimisticClick(): void {
    if (this.pending && this.pending.seq > this.lastAppliedSeq) {
      this.lastAppliedSeq = this.pending.seq;
    }
    this.pending = null;
  }

  /** Consumes and returns the pending snapshot only if it is still newer than `lastAppliedSeq`. */
  consumeIfFresh(): SequencedState<T> | null {
    const p = this.pending;
    this.pending = null;
    if (!p || p.seq <= this.lastAppliedSeq) {
      return null;
    }
    return p;
  }

  hasPending(): boolean {
    return this.pending !== null && this.pending.seq > this.lastAppliedSeq;
  }
}
