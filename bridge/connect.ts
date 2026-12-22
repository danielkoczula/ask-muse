// Getting through to Muse's machine, which the server suspends when idle.
export type Code = 'usage' | 'unavailable' | 'approval' | 'limit' | 'timeout' | 'failure';
export class Failure extends Error {
  readonly code: Code;
  constructor(code: Code, message: string) { super(message); this.code = code; }
}

export interface ConnectOptions<C> {
  /** One attempt. Calls `seen` with the machine's state and a way to ask the server to wake it (gives the HTTP status). */
  connect(seen: (state: string | undefined, wakeVM: () => Promise<number>) => void): Promise<C>;
  status(error: unknown): number;
  until: number;
  /** The caller can open the Muse app on 'asleep' and close it on 'awake'. */
  wake: boolean;
  emit(type: 'asleep' | 'awake'): void;
  now(): number;
  sleep(ms: number): Promise<unknown>;
}

export async function connectLoop<C>(o: ConnectOptions<C>): Promise<C> {
  let asleep = false; // suspended, and the server does not let this device wake it
  for (;;) {
    let state: string | undefined, wakeVM: (() => Promise<number>) | undefined;
    try {
      const client = await o.connect((s, w) => { state = s; wakeVM = w; });
      if (asleep) o.emit('awake');
      return client;
    } catch (e) {
      const status = o.status(e);
      if ([401, 403].includes(status)) throw new Failure('unavailable', 'Muse odrzuciło parowanie, sparuj Maca ponownie');
      if (status === 429) throw new Failure('limit', 'Muse ogranicza liczbę połączeń');
      if (!asleep && wakeVM && [502, 503, 504].includes(status)) {
        const answer = await wakeVM().catch(() => 0);
        // Meta refuses device tokens here (meta/muse-gadget-sdk#701); opening the Muse app does wake it.
        if (state === 'SUSPENDED' && [401, 403, 404].includes(answer)) {
          if (!o.wake) throw new Failure('unavailable', 'Muse śpi. Otwórz na chwilę aplikację Muse (Mac lub telefon) i powtórz albo dodaj --wake');
          asleep = true;
          o.emit('asleep');
        }
      }
      if (o.now() + 3000 >= o.until) {
        throw new Failure('unavailable', asleep ? 'Muse śpi i nie obudziło się po otwarciu aplikacji' : `brak połączenia z Muse: ${(e as Error).message}`);
      }
      await o.sleep(3000);
    }
  }
}
