// ask-muse-net: one request as JSON on stdin, JSON lines on stdout. Never logs tokens.
//   {op:'ask', chat_id, resume, text, files:[path], timeout_s}
//     -> {type:'sent'} {type:'status',text} {type:'title',text} {type:'reply',text,options,cards}
//   {op:'show', chat_id} -> {type:'messages',messages}    {op:'check'} -> {type:'ok'}
//   with wake:true, any of them may first say {type:'asleep'} (open the Muse app) and {type:'awake'} (close it)
//   any failure -> {type:'error', code, message, sent}
import { readFile, stat } from 'node:fs/promises';
import { basename, extname } from 'node:path';
import { MuseClient, MuseHttpError } from 'muse-client-src/index.ts';
import type { ImageAttachment } from 'muse-client-src/index.ts';
import { loadAccountOptions } from 'muse-client-src/credentials.ts';
import { connectLoop, Failure } from './connect.ts';
import { messages, replyAfter, Watch } from './watch.ts';
import type { Json } from './watch.ts';

const emit = (value: Json) => process.stdout.write(JSON.stringify(value) + '\n');
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
const status = (e: unknown) => (e instanceof MuseHttpError ? e.status : 0);
let sent = false, wake = false;

async function connect(deadline: number): Promise<MuseClient> {
  try { await loadAccountOptions(); }
  catch (e) {
    if ((e as NodeJS.ErrnoException).code === 'ENOENT') throw new Failure('unavailable', 'Mac nie jest sparowany z Muse (instrukcja w README) albo użyj --engine app');
    throw new Failure('unavailable', 'nie można odczytać danych parowania');
  }
  return connectLoop({
    connect: async (seen) => MuseClient.connect({
      ...await loadAccountOptions(),
      onVMSelected: (vm, account) => seen(vm.state, async () => (await account.wakeVM(vm.id)).status),
    }),
    status, until: Math.min(deadline, Date.now() + 90_000), wake, emit: (type) => emit({ type }), now: Date.now, sleep,
  });
}

const IMAGES: Record<string, string> = { '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.gif': 'image/gif', '.webp': 'image/webp' };
const FILES: Record<string, string> = { '.pdf': 'application/pdf', '.txt': 'text/plain' };
async function attachments(paths: string[]) {
  const images: ImageAttachment[] = [], files: ImageAttachment[] = [];
  for (const path of paths) {
    const ext = extname(path).toLowerCase(), filename = basename(path);
    const mimeType = IMAGES[ext] ?? FILES[ext];
    if (!mimeType) throw new Failure('usage', `${filename}: tego formatu nie da się wysłać (działają PNG, JPG, GIF, WebP, PDF); spróbuj --engine app`);
    if ((await stat(path)).size > 2 * 1024 * 1024) throw new Failure('usage', `${filename}: plik jest większy niż 2 MB; spróbuj --engine app`);
    (IMAGES[ext] ? images : files).push({ data: await readFile(path), mimeType, filename });
  }
  return { images, files };
}

async function ask(r: { chat_id: string; resume: boolean; text: string; files: string[]; timeout_s: number }): Promise<void> {
  const deadline = Date.now() + r.timeout_s * 1000, sessionId = r.chat_id;
  const extra = await attachments(r.files);
  let client = await connect(deadline);
  try {
    if (r.resume) {
      const known = await client.history(sessionId, 1).catch((e) => { if (status(e) === 404) return []; throw e; });
      if (!known.length) throw new Failure('usage', 'nie ma takiego czatu');
    }
    const before = Date.now();
    let messageId: string;
    try { ({ messageId } = await client.sendMessage(r.text, { sessionId, ...extra })); }
    catch (e) {
      if (status(e) === 429) throw new Failure('limit', 'wykorzystano limit Muse');
      if (status(e)) throw new Failure('failure', `Muse odrzuciło wiadomość (HTTP ${status(e)})`);
      if (/too large|MiB/.test((e as Error).message)) throw new Failure('usage', 'wiadomość razem z plikami przekracza 4 MB');
      sent = true; // it may have arrived: never send again
      throw new Failure('failure', 'połączenie zerwało się przy wysyłaniu, nie wiadomo, czy wiadomość dotarła');
    }
    sent = true;
    emit({ type: 'sent' });

    // The server clock stamps approvals; allow for some skew.
    const watch = new Watch(sessionId, before - 5000);
    let shown = '', subscribed = false;
    const follow = async () => {
      if (subscribed) return;
      subscribed = true;
      try {
        for await (const e of await client.subscribe({ sessionId })) {
          const p = e.payload as Json;
          watch.feed(e.event, p);
          const title = (p.session as Json | undefined)?.title;
          if (e.event === 'sessions.updated' && p.session_id === sessionId && typeof title === 'string' && title) emit({ type: 'title', text: title });
          if (e.event === 'agent.status' && p.session_id === sessionId && typeof p.activity_text === 'string' && p.activity_text !== shown) {
            shown = p.activity_text; emit({ type: 'status', text: shown });
          }
        }
      } catch { /* history polling below carries on */ }
      subscribed = false;
    };
    let quiet = 0, over = 0, page = 0;
    for (;;) {
      void follow();
      await sleep(400);
      if (Date.now() >= deadline) throw new Failure('timeout', 'przekroczono limit czasu');
      if (watch.approval) throw new Failure('approval', 'Muse prosi o zgodę, zdecyduj w aplikacji');
      const ended = watch.state === 'finished' || watch.state === 'failed';
      if (!ended && Date.now() - page < 3000) continue;
      page = Date.now();
      let reply;
      try { reply = replyAfter(await client.history(sessionId), messageId); }
      catch {
        client.close();
        client = await connect(deadline); // reads only; the message is never sent twice
        watch.state = 'unknown';
        continue;
      }
      if (reply.complete && watch.state === 'finished') return emit({ type: 'reply', text: reply.text, options: reply.options, cards: reply.cards });
      if (watch.state === 'failed') throw new Failure('failure', 'Muse przerwało odpowiedź');
      if (watch.state === 'finished') { // the transcript can lag behind the status
        over ||= Date.now();
        if (Date.now() - over > 15_000) throw new Failure('failure', 'Muse skończyło bez odpowiedzi');
      } else over = 0;
      // No live status at all (we joined after the turn ended): trust a finished transcript after two reads.
      quiet = watch.state === 'unknown' && reply.complete ? quiet + 1 : 0;
      if (quiet >= 2) return emit({ type: 'reply', text: reply.text, options: reply.options, cards: reply.cards });
    }
  } finally { client.close(); }
}

async function main(): Promise<void> {
  let input = '';
  for await (const chunk of process.stdin) input += chunk;
  const r = JSON.parse(input);
  wake = r.wake === true;
  if (r.op === 'ask') return ask(r);
  const client = await connect(Date.now() + (wake ? 55_000 : 30_000));
  try {
    if (r.op === 'check') return emit({ type: 'ok' });
    if (r.op !== 'show') throw new Failure('usage', 'nieznane polecenie');
    const list = await client.history(r.chat_id).catch((e) => { if (status(e) === 404) return []; throw e; });
    if (!list.length) throw new Failure('usage', 'nie ma takiego czatu');
    emit({ type: 'messages', messages: messages(list) });
  } finally { client.close(); }
}

process.stdout.on('error', () => process.exit(0));
main().then(() => process.exit(0), (e) => {
  emit({ type: 'error', code: e instanceof Failure ? e.code : 'failure', message: e instanceof Error ? e.message : 'błąd', sent });
  process.exitCode = 1; setTimeout(() => process.exit(1), 50);
});
