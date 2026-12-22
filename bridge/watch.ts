// Pure logic of one turn: when it is over and what the reply is. No network.
export type Json = Record<string, unknown>;
const obj = (v: unknown): Json => (v && typeof v === 'object' && !Array.isArray(v) ? v as Json : {});
const str = (v: unknown): string => (typeof v === 'string' ? v : '');

export interface Transcript { found: boolean; text: string; complete: boolean; options: string[]; cards: Card[] }
/** Something Muse shows beside its text. `text` is the line for the terminal; the bytes are out of reach for a paired device. */
export interface Card { kind: string; title: string; url?: string; mime?: string; text: string }

const plain = (v: unknown) => str(v).replace(/[\u2066-\u2069]/g, '').trim(); // Muse wraps names in Unicode isolates
const size = (n: number) => (n < 1024 ? `${n} B` : n < 1024 * 1024 ? `${Math.round(n / 1024)} KB` : `${(n / 1024 / 1024).toFixed(1)} MB`);

function cardsOf(e: Json): Card[] {
  const p = obj(e.payload), data = obj(p.data), kind = str(p.kind);
  if (e.event_name !== 'delta.presentation' || p.role === 'user' || !kind) return [];
  const shown = plain(p.display_text) || plain(p.fallback_text) || plain(data.fallback_text);
  if (kind === 'image' || kind === 'file') {
    const items = (kind === 'image' ? (Array.isArray(data.images) ? data.images : []) : [data.file]).map(obj).filter((f) => Object.keys(f).length);
    if (items.length) return items.map((f) => {
      const title = plain(f.label) || shown, mime = str(f.mime);
      const about = [title, mime, typeof f.byte_len === 'number' ? size(f.byte_len) : ''].filter(Boolean).join(', ');
      return { kind, title, ...(mime && { mime }), text: kind === 'image' ? `[obraz: ${about}; do obejrzenia w aplikacji Muse]` : `[plik: ${about}; do pobrania w aplikacji Muse]` };
    });
  }
  const link = /^\[([^\]]+)\]\((https?:\/\/[^)\s]+)\)$/.exec(shown);
  const title = plain(data.title) || link?.[1] || shown, subtitle = plain(data.subtitle);
  const url = str(data.url) || str(obj(data.data).url) || link?.[2];
  const text = !title ? url || `[karta „${kind}”; do obejrzenia w aplikacji Muse]` : (url ? `[${title}](${url})` : title) + (subtitle ? `: ${subtitle}` : '');
  return [{ kind, title, ...(url && { url }), text }];
}

/** Message text with widget placeholders replaced by what the app would show, e.g. quick replies as a numbered list. */
function render(e: Json): { text: string; options: string[] } {
  const p = obj(e.payload), options: string[] = [];
  const widgets = new Map<string, string>();
  for (const w of (Array.isArray(p.widgets) ? p.widgets : []).map(obj)) {
    const list = obj(w.data).options;
    const choices = w.kind === 'option' && Array.isArray(list) ? list.map(str).filter(Boolean) : [];
    options.push(...choices);
    widgets.set(str(w.widget_id), choices.length ? choices.map((o, i) => `${i + 1}. ${o}`).join('\n') : str(w.fallback_text));
  }
  const body = (str(p.display_text) || str(e.display_text) || str(p.content))
    .replace(/\s*\[?\[hatch_widget:([^\]\s]+)\]\]?/g, (_, id: string) => {
      const shown = widgets.get(id);
      widgets.delete(id);
      return shown ? `\n\n${shown}` : '';
    });
  return { text: [body.trim(), ...widgets.values()].filter(Boolean).join('\n\n'), options };
}

/** Everything Muse wrote after our message. `complete` means no message is still being written. */
export function replyAfter(events: Json[], messageId: string): Transcript {
  const id = (e: Json) => str(e.message_id) || str(obj(e.payload).message_id);
  const at = events.findIndex((e) => e.event_name === 'message.user' && id(e) === messageId);
  if (at < 0) return { found: false, text: '', complete: false, options: [], cards: [] };
  const texts: string[] = [], options: string[] = [];
  const cards = new Map<string, Card[]>(); // a card that changes comes back under the same id
  let complete = true;
  for (const e of events.slice(at + 1)) {
    if (e.event_name === 'delta.presentation') cards.set(str(obj(e.payload).id) || id(e), cardsOf(e));
    if (e.event_name !== 'message.assistant') continue;
    const p = obj(e.payload);
    const { text, options: offered } = render(e);
    options.push(...offered);
    if (!str(p.status) || p.display_text_ready === false) complete = false;
    if (text) texts.push(text);
  }
  const all = [...cards.values()].flat();
  return { found: true, text: texts.join('\n\n'), complete: complete && texts.length + all.length > 0, options, cards: all };
}

export function messages(events: Json[]): { role: string; text: string }[] {
  return events.flatMap((e) => {
    if (e.event_name === 'delta.presentation') return cardsOf(e).map((c) => ({ role: 'assistant', text: c.text }));
    const role = e.event_name === 'message.user' ? 'user' : e.event_name === 'message.assistant' ? 'assistant' : '';
    const { text } = render(e);
    return role && text ? [{ role, text }] : [];
  });
}

/** Live state of our chat, from the subscription. Events of other chats are ignored. */
export class Watch {
  state: 'unknown' | 'running' | 'finished' | 'failed' = 'unknown';
  approval = false;
  readonly sessionId: string;
  readonly sentAt: number;
  constructor(sessionId: string, sentAt: number) { this.sessionId = sessionId; this.sentAt = sentAt; }

  feed(event: string, payload: Json): void {
    if (event === 'approvals.snapshot') {
      const pending = Array.isArray(payload.pending_approvals) ? payload.pending_approvals.map(obj) : [];
      this.approval = pending.some((a) => this.isOurs(a));
      return;
    }
    if (event !== 'task.status' || payload.session_id !== this.sessionId) return;
    const status = str(payload.status);
    if (['failed', 'cancelled', 'canceled', 'error', 'timed_out'].includes(status)) this.state = 'failed';
    else if (status === 'completed') this.state = Number(payload.active_subagent_count ?? 0) > 0 ? 'running' : 'finished';
    else if (status) this.state = 'running';
  }

  private isOurs(a: Json): boolean {
    if (a.status !== undefined && a.status !== 'pending') return false;
    const scopes = [a.session_id, a.session_scope_id].filter((s) => typeof s === 'string' && s);
    // Without a chat on the request, one raised after our message is most likely ours.
    return scopes.length ? scopes.includes(this.sessionId) : Number(a.requested_at_ms ?? 0) >= this.sentAt;
  }
}
