// One acknowledgment is allowed in flight by the native room protocol. Batch
// the PCM already waiting behind it so a 200 ms round trip does not limit a
// microphone that produces a new chunk every 100 ms to half its required rate.
export class AudioSendQueue {
  static maximumPacketBytes = 32768;
  static maximumBufferedBytes = 144000; // Three seconds of 24 kHz mono PCM16.

  constructor({ streamID, send, onFailure, makeID = () => crypto.randomUUID(), setTimer = setTimeout, clearTimer = clearTimeout }) {
    Object.assign(this, { streamID, send, onFailure, makeID, setTimer, clearTimer });
    this.queue = []; this.queuedBytes = 0; this.pending = null; this.timer = null; this.stopped = false;
  }

  enqueue(bytes) {
    if (this.stopped) return;
    if (!(bytes instanceof Uint8Array) || !bytes.length || bytes.length % 2 || bytes.length > AudioSendQueue.maximumPacketBytes) {
      this.fail("invalid-audio"); return;
    }
    this.queue.push(bytes); this.queuedBytes += bytes.length;
    if (this.queuedBytes + (this.pending?.bytes || 0) > AudioSendQueue.maximumBufferedBytes) {
      this.fail("buffer-full"); return;
    }
    this.flush();
  }

  acknowledge(id) {
    // Foundation encodes UUIDs in uppercase; crypto.randomUUID uses lowercase.
    if (this.stopped || typeof id !== "string" || this.pending?.id.toLowerCase() !== id.toLowerCase()) return;
    this.clearTimer(this.timer); this.timer = null; this.pending = null;
    this.flush();
  }

  flush() {
    if (this.stopped || this.pending || !this.queue.length) return;
    let count = 0, size = 0;
    while (count < this.queue.length && size + this.queue[count].length <= AudioSendQueue.maximumPacketBytes) {
      size += this.queue[count++].length;
    }
    const bytes = new Uint8Array(size); let offset = 0;
    for (const part of this.queue.splice(0, count)) { bytes.set(part, offset); offset += part.length; }
    this.queuedBytes -= size;
    const id = this.makeID(); this.pending = { id, bytes: size };
    this.timer = this.setTimer(() => this.fail("ack-timeout"), 4000);
    try { this.send({ id, streamID: this.streamID, bytes }); }
    catch { this.fail("send-failed"); }
  }

  stop() {
    this.stopped = true; this.clearTimer(this.timer); this.timer = null;
    this.queue = []; this.queuedBytes = 0; this.pending = null;
  }

  fail(reason) {
    if (this.stopped) return;
    this.stop(); this.onFailure(reason);
  }
}
