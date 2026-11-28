import { readFileSync, writeFileSync } from 'node:fs';
import assert from 'node:assert/strict';
const statePath = '/tmp/family-web-verification.json';
const start = Date.now();
let state;
while (Date.now() - start < 30000) {
  try { state = JSON.parse(readFileSync(statePath, 'utf8')); break; } catch {}
  await new Promise(r => setTimeout(r, 100));
}
assert(state?.invitation, 'native host did not create an invitation');
const url = new URL(state.invitation);
const id = url.pathname.split('/').at(-1);
class Client {
  constructor(name) {
    this.queue = []; this.waiter = null;
    this.socket = new WebSocket(`wss://${url.host}/api/rooms/${id}/socket`, ['family-translator-v1', `invite.${url.hash.slice(1)}`]);
    this.socket.addEventListener('message', event => {
      const value = JSON.parse(event.data);
      if (value.type === 'connected') {
        this.id = value.peerID;
        this.send({hello:{version:1,roomID:value.room.id,identity:{id:this.id,name}}});
      }
      if (this.waiter) { const resolve=this.waiter;this.waiter=null;resolve(value); } else this.queue.push(value);
    });
  }
  send(packet) { this.socket.send(JSON.stringify({type:'packet',packet})); }
  async until(predicate) {
    const deadline=Date.now()+15000;
    while(Date.now()<deadline) {
      const value=this.queue.shift() || await Promise.race([new Promise(r=>{this.waiter=r;}),new Promise((_,reject)=>setTimeout(()=>reject(new Error('Timed out waiting for relay')),15000))]);
      if(predicate(value)) return value;
    }
    throw new Error('missing message');
  }
}
const clients=[new Client('TEST browser one'),new Client('TEST browser two')];
for(const c of clients) {
  const welcome=await c.until(v=>v.packet?.welcome);
  assert(welcome.packet.welcome._0.history.some(e=>e.fragment.text.startsWith('TESZT:')),'late join snapshot missing');
  c.send({microphoneRequest:{_0:true}});
  const ready=await c.until(v=>v.packet?.microphoneReady);
  c.stream=ready.packet.microphoneReady._0;
}
for(const c of clients) {
  c.audioID=crypto.randomUUID();
  c.send({audio:{id:c.audioID,streamID:c.stream,samples:Buffer.alloc(4800).toString('base64')}});
}
for(const c of clients) {
  await c.until(v=>v.packet?.audioAcknowledged?._0.toLowerCase()===c.audioID);
}
await new Promise(r=>setTimeout(r,300));
const final=JSON.parse(readFileSync(statePath,'utf8'));
assert.equal(final.audioChunks,2);assert.equal(final.audioBytes,9600);assert.equal(final.members,3);
for(const c of clients)c.socket.close();
writeFileSync('/tmp/family-web-verification.stop','done');
console.log(JSON.stringify({result:'passed',browserClients:2,nativeHost:true,pcmChunks:2,pcmBytes:9600,lateJoinSnapshot:true}));
