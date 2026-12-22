import { test } from 'node:test';
import assert from 'node:assert/strict';
import { messages, replyAfter, Watch } from './watch.ts';

const user = (id: string, text = 'q') => ({ event_name: 'message.user', message_id: id, payload: { display_text: text } });
const muse = (text: string, extra = {}) => ({ event_name: 'message.assistant', payload: { display_text: text, status: 'completed', ...extra } });

test('only text after our own message counts', () => {
  assert.deepEqual(replyAfter([user('a'), muse('old'), user('b'), muse('new')], 'b'), { found: true, text: 'new', complete: true, options: [], cards: [] });
});
test('several messages of one turn are joined', () => {
  assert.equal(replyAfter([user('a'), muse('one'), muse('two')], 'a').text, 'one\n\ntwo');
});
test('a message still being written is not a finished reply', () => {
  assert.equal(replyAfter([user('a'), muse('par', { status: undefined })], 'a').complete, false);
  assert.equal(replyAfter([user('a'), muse('par', { display_text_ready: false })], 'a').complete, false);
});
test('no reply yet, and our message missing from the page', () => {
  assert.deepEqual(replyAfter([user('a')], 'a'), { found: true, text: '', complete: false, options: [], cards: [] });
  assert.equal(replyAfter([muse('x')], 'a').found, false);
});
test('messages keep roles and skip other events', () => {
  assert.deepEqual(messages([user('a', 'hej'), { event_name: 'delta.presentation' }, muse('cześć')]),
    [{ role: 'user', text: 'hej' }, { role: 'assistant', text: 'cześć' }]);
});
test('only our chat changes the state, and subagents keep it running', () => {
  const w = new Watch('s', 100);
  w.feed('task.status', { session_id: 'other', status: 'completed' }); assert.equal(w.state, 'unknown');
  w.feed('task.status', { session_id: 's', status: 'running' }); assert.equal(w.state, 'running');
  w.feed('task.status', { session_id: 's', status: 'completed', active_subagent_count: 1 }); assert.equal(w.state, 'running');
  w.feed('task.status', { session_id: 's', status: 'completed', active_subagent_count: 0 }); assert.equal(w.state, 'finished');
  w.feed('task.status', { session_id: 's', status: 'failed' }); assert.equal(w.state, 'failed');
});
test('approvals: ours by chat, or by time when no chat is named; others are ignored', () => {
  const w = new Watch('s', 100);
  const feed = (...pending_approvals: object[]) => { w.feed('approvals.snapshot', { pending_approvals }); return w.approval; };
  assert.equal(feed({ session_id: 'other', requested_at_ms: 200 }), false);
  assert.equal(feed({ session_id: 's' }), true);
  assert.equal(feed({ requested_at_ms: 200 }), true);
  assert.equal(feed({ requested_at_ms: 50 }), false);
  assert.equal(feed({ session_id: 's', status: 'approved' }), false);
  assert.equal(feed(), false);
});
const option = (id: string, ...options: string[]) => ({ widget_id: id, kind: 'option', data: { options }, fallback_text: options.map((o) => `- ${o}`).join('\n') });
test('quick replies replace their placeholder and are listed', () => {
  const r = replyAfter([user('a'), muse('Jak jest?\n\n[[hatch_widget:w1]]', { widgets: [option('w1', 'Po lewej', 'Odwrotnie')] })], 'a');
  assert.equal(r.text, 'Jak jest?\n\n1. Po lewej\n2. Odwrotnie');
  assert.deepEqual(r.options, ['Po lewej', 'Odwrotnie']);
});
test('other widgets show their fallback text, unknown ones leave nothing behind', () => {
  const w = { widget_id: 'w2', kind: 'nowy', fallback_text: 'opis' };
  assert.equal(replyAfter([user('a'), muse('x [hatch_widget:w2]', { widgets: [w] })], 'a').text, 'x\n\nopis');
  assert.equal(replyAfter([user('a'), muse('x\n\n[[hatch_widget:brak]]')], 'a').text, 'x');
});
test('quick replies without a placeholder are not lost, also in show', () => {
  const m = muse('Jak?', { widgets: [option('w1', 'A', 'B')] });
  assert.equal(replyAfter([user('a'), m], 'a').text, 'Jak?\n\n1. A\n2. B');
  assert.equal(messages([m])[0]!.text, 'Jak?\n\n1. A\n2. B');
});
const shown = (id: string, kind: string, payload: object) => ({ event_name: 'delta.presentation', message_id: `m-${id}`, payload: { id, kind, role: 'assistant', ...payload } });
const image = shown('i', 'image', { display_text: '\u2068Koło\u2069', data: { images: [{ label: 'Koło', mime: 'image/webp', byte_len: 49036 }] } });
const file = shown('f', 'file', { display_text: 'n.txt', data: { file: { label: 'n.txt', mime: 'text/plain', byte_len: 3 } } });
test('images, files and links after our message become cards, apart from the text', () => {
  const link = shown('l', 'external_link', { display_text: '[Relacja](https://e.pl/a)', data: { url: 'https://e.pl/a' } });
  const r = replyAfter([user('a'), muse('Gotowe'), image, file, link], 'a');
  assert.equal(r.text, 'Gotowe');
  assert.deepEqual(r.cards, [
    { kind: 'image', title: 'Koło', mime: 'image/webp', text: '[obraz: Koło, image/webp, 48 KB; do obejrzenia w aplikacji Muse]' },
    { kind: 'file', title: 'n.txt', mime: 'text/plain', text: '[plik: n.txt, text/plain, 3 B; do pobrania w aplikacji Muse]' },
    { kind: 'external_link', title: 'Relacja', url: 'https://e.pl/a', text: '[Relacja](https://e.pl/a)' },
  ]);
});
test('cards of earlier turns and of the user do not count', () => {
  assert.deepEqual(replyAfter([image, user('a'), muse('x'), shown('u', 'file', { role: 'user', display_text: 'x' })], 'a').cards, []);
});
test('an updated card replaces its older version', () => {
  const task = (t: string) => shown('b', 'browser_task', { display_text: t });
  assert.deepEqual(replyAfter([user('a'), muse('x'), task('Szuka'), task('Gotowe')], 'a').cards.map((c) => c.text), ['Gotowe']);
});
test('titled cards, unknown cards and empty ones', () => {
  const action = shown('x', 'internal_link_action_card', { data: { title: 'Zobacz', subtitle: 'opis', data: { url: 'https://e.pl' } } });
  const r = replyAfter([user('a'), muse('x'), action, shown('n', 'nowy', { fallback_text: 'opis zastępczy' }), shown('p', 'html', {})], 'a');
  assert.deepEqual(r.cards.map((c) => c.text), ['[Zobacz](https://e.pl): opis', 'opis zastępczy', '[karta „html”; do obejrzenia w aplikacji Muse]']);
});
test('a card alone is a complete reply', () => {
  assert.equal(replyAfter([user('a'), image], 'a').complete, true);
});
test('show lists cards in order', () => {
  assert.deepEqual(messages([muse('a'), file, muse('b')]).map((m) => m.text), ['a', '[plik: n.txt, text/plain, 3 B; do pobrania w aplikacji Muse]', 'b']);
});
