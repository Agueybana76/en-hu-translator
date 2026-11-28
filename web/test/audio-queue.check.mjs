import { test } from "node:test";
import assert from "node:assert/strict";
import { AudioSendQueue } from "../src/audio-send-queue.js";

class Clock {
  now = 0; id = 0; tasks = new Map();
  set = (callback, delay) => { const id = ++this.id; this.tasks.set(id, { at: this.now + delay, callback }); return id; };
  clear = id => this.tasks.delete(id);
  advance(at) {
    while (true) {
      const next = [...this.tasks].filter(([, task]) => task.at <= at).sort((a, b) => a[1].at - b[1].at)[0];
      if (!next) break;
      this.now = next[1].at; this.tasks.delete(next[0]); next[1].callback();
    }
    this.now = at;
  }
}

for (const roundTrip of [50, 250, 600]) {
  test(`keeps 60 seconds of live PCM ordered with ${roundTrip} ms acknowledgments`, () => {
    const clock = new Clock(), sent = [], expected = [], errors = [];
    let id = 0;
    const queue = new AudioSendQueue({
      streamID: "microphone-a", makeID: () => String(++id), setTimer: clock.set, clearTimer: clock.clear,
      send: packet => { sent.push(packet); clock.set(() => queue.acknowledge(packet.id), roundTrip); },
      onFailure: reason => errors.push(reason),
    });
    for (let n = 0; n < 600; n++) {
      clock.advance(n * 100);
      const bytes = new Uint8Array(4800).fill(n % 251);
      expected.push(Buffer.from(bytes)); queue.enqueue(bytes);
    }
    clock.advance(65000);
    assert.deepEqual(errors, []);
    assert.deepEqual(Buffer.concat(sent.map(p => Buffer.from(p.bytes))), Buffer.concat(expected));
    assert(sent.every(p => p.streamID === "microphone-a" && p.bytes.length <= 32768));
    assert.equal(queue.queuedBytes, 0); assert.equal(queue.pending, null);
    if (roundTrip > 100) assert(sent.length < expected.length, "queued chunks must be batched");
  });
}

test("ignores an unrelated acknowledgment and reports a missing host acknowledgment", () => {
  const clock = new Clock(), sent = [], errors = [];
  const queue = new AudioSendQueue({ streamID: "a", makeID: () => "packet-a", setTimer: clock.set, clearTimer: clock.clear,
    send: packet => sent.push(packet), onFailure: reason => errors.push(reason) });
  queue.enqueue(new Uint8Array(4800)); queue.enqueue(new Uint8Array(4800));
  queue.acknowledge("old-packet"); assert.equal(sent.length, 1);
  clock.advance(4000); assert.deepEqual(errors, ["ack-timeout"]);
  queue.acknowledge("packet-a"); assert.equal(sent.length, 1); assert.equal(queue.queuedBytes, 0);
});

test("accepts Foundation's uppercase UUID acknowledgment for a browser UUID", () => {
  const id = "01234567-89ab-cdef-0123-456789abcdef", sent = [];
  const queue = new AudioSendQueue({ streamID: "a", makeID: () => id,
    send: packet => sent.push(packet), onFailure: assert.fail });
  queue.enqueue(new Uint8Array(4800)); queue.enqueue(new Uint8Array(4800));
  queue.acknowledge(id.toUpperCase());
  assert.equal(sent.length, 2);
  queue.acknowledge(id.toUpperCase());
  assert.equal(queue.pending, null); queue.stop();
});

test("bounds a stalled stream without retaining old audio after stop", () => {
  const clock = new Clock(), errors = [];
  const queue = new AudioSendQueue({ streamID: "a", setTimer: clock.set, clearTimer: clock.clear,
    send: () => {}, onFailure: reason => errors.push(reason) });
  for (let n = 0; n < 31; n++) queue.enqueue(new Uint8Array(4800));
  assert.deepEqual(errors, ["buffer-full"]); assert.equal(queue.queuedBytes, 0);
  clock.advance(10000); assert.equal(errors.length, 1);
});

test("a closed socket stops the queue and is not labelled as a slow connection", () => {
  const errors = [];
  const queue = new AudioSendQueue({ streamID: "a", send: () => { throw Error("closed"); }, onFailure: reason => errors.push(reason) });
  queue.enqueue(new Uint8Array(4800)); queue.enqueue(new Uint8Array(4800));
  assert.deepEqual(errors, ["send-failed"]);
});
