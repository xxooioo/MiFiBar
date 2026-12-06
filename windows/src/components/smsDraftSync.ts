import type { SmsCounterInfo } from "../types";

/**
 * Coordinates debounced SMS draft persistence with strict sequence + content guards
 * so an in-flight `updateSmsDraft` round-trip can NEVER clear `isDraftDirty` or roll back
 * newer characters typed while the IPC was in flight, and `sendSms` can `await flushNow()`
 * to guarantee Rust's persisted draft snapshot matches before sending.
 */
export interface SmsDraftSnapshot {
  recipient: string;
  body: string;
}

export class SmsDraftSyncController {
  private seq = 0;
  private inFlight: {
    seq: number;
    recipient: string;
    body: string;
    promise: Promise<void>;
  } | null = null;

  /** Called synchronously on every committed edit to recipient or body. */
  noteEdit(): number {
    this.seq += 1;
    return this.seq;
  }

  /** Called after a successful send or explicit draft reset to invalidate any in-flight sync. */
  invalidate(): number {
    this.seq += 1;
    this.inFlight = null;
    return this.seq;
  }

  currentSeq(): number {
    return this.seq;
  }

  /**
   * Flushes the latest dirty draft to the backend and resolves once the backend IPC completes.
   * Only invokes `onCleanSync` if neither `seq` nor live draft contents changed during the IPC.
   */
  flushNow(
    getLiveState: () => { isDirty: boolean; recipient: string; body: string },
    sendUpdate: (recipient: string, body: string) => Promise<SmsCounterInfo>,
    onCleanSync: (recipient: string, body: string, counter: SmsCounterInfo) => void,
  ): Promise<void> {
    const live = getLiveState();
    if (!live.isDirty) {
      return this.inFlight ? this.inFlight.promise : Promise.resolve();
    }

    const rcpt = live.recipient;
    const body = live.body;
    if (
      this.inFlight &&
      this.inFlight.seq === this.seq &&
      this.inFlight.recipient === rcpt &&
      this.inFlight.body === body
    ) {
      return this.inFlight.promise;
    }

    const reqSeq = ++this.seq;
    const promise = sendUpdate(rcpt, body)
      .then((counter) => {
        const latest = getLiveState();
        if (
          reqSeq !== this.seq ||
          latest.recipient !== rcpt ||
          latest.body !== body
        ) {
          return;
        }
        onCleanSync(rcpt, body, counter);
      })
      .catch(() => {
        // Leave `isDirty` intact on transient IPC errors so subsequent edits/send retry cleanly.
      })
      .finally(() => {
        if (this.inFlight && this.inFlight.seq === reqSeq) {
          this.inFlight = null;
        }
      });

    this.inFlight = { seq: reqSeq, recipient: rcpt, body, promise };
    return promise;
  }
}
