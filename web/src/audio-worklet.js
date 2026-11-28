// Average each source interval into 24 kHz mono PCM. Preserve fractional timing
// across render blocks, including microphones that supply 44.1 kHz samples.
class FamilyMicrophone extends AudioWorkletProcessor {
  constructor() { super(); this.chunk = new ArrayBuffer(4800); this.view = new DataView(this.chunk); this.index = 0; this.sum = 0; this.count = 0; this.phase = 0; }
  process(inputs) {
    const channels = inputs[0];
    if (!channels?.length) return true;
    for (let i = 0; i < channels[0].length; i++) {
      let sample = 0; for (const channel of channels) sample += channel[i] / channels.length;
      this.sum += sample; this.count++; this.phase += 24000;
      if (this.phase >= sampleRate) {
        this.phase -= sampleRate;
        const value = Math.max(-1, Math.min(1, this.sum / this.count));
        this.view.setInt16(this.index++ * 2, Math.round(value * (value < 0 ? 32768 : 32767)), true);
        this.sum = 0; this.count = 0;
        if (this.index === 2400) {
          this.port.postMessage(this.chunk, [this.chunk]);
          this.chunk = new ArrayBuffer(4800); this.view = new DataView(this.chunk); this.index = 0;
        }
      }
    }
    return true;
  }
}
registerProcessor("family-microphone", FamilyMicrophone);
