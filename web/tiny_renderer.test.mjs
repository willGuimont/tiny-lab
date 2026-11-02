import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const html = readFileSync(new URL('./tiny_renderer.html', import.meta.url), 'utf8');
const elements = Object.fromEntries(['canvas', 'status', 'output', 'fullscreen'].map(id => [id, {
  textContent: '', addEventListener() {},
}]));
const context = {
  document: { getElementById: id => elements[id] },
  window: { addEventListener() {} },
  console: { error() {} },
};
runInNewContext(html.match(/<script>([\s\S]*?)<\/script>/)[1], context);
assert.equal(context.Module.canvas, elements.canvas);
context.Module.setStatus('Downloading…');
assert.equal(elements.status.textContent, 'Downloading…');
context.Module.setStatus('');
assert.equal(elements.status.textContent, 'Running');
context.Module.print('<b>plain text</b>');
assert.equal(elements.output.textContent, '<b>plain text</b>\n');
context.Module.print('x'.repeat(30000));
assert.equal(elements.output.textContent.length, 20000);
context.Module.onAbort('OOM');
context.Module.setStatus('');
assert.match(elements.status.textContent, /Renderer stopped/);
assert.match(elements.output.textContent, /OOM/);
assert.equal(html.split('{{{ SCRIPT }}}').length, 2);
console.log('PASS: renderer shell loading, logging, and error states');
