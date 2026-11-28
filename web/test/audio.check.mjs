import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { test } from 'node:test';
import assert from 'node:assert/strict';

const source = readFileSync(new URL('../src/audio-worklet.js', import.meta.url), 'utf8');
for (const rate of [44100, 48000]) {
  test(`microphone emits one second of 24 kHz little-endian mono PCM from ${rate} Hz`, () => {
    const emitted = [];
    let Processor;
    const sandbox = {
      AudioWorkletProcessor: class { port = { postMessage: data => emitted.push(data) }; },
      sampleRate: rate,
      registerProcessor: (name, value) => { assert.equal(name, 'family-microphone'); Processor = value; },
    };
    vm.runInNewContext(source, sandbox);
    const processor = new Processor();
    for (let sent = 0; sent < rate; sent += 128) {
      const channel = new Float32Array(Math.min(128, rate - sent)).fill(0.5);
      processor.process([[channel, channel]]);
    }
    assert.equal(emitted.length, 10);
    assert.equal(emitted.reduce((n, b) => n + b.byteLength, 0), 48000);
    for (const data of emitted) assert.equal(new DataView(data).getInt16(0, true), 16384);
  });
}
