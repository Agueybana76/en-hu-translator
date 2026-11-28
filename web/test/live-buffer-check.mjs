import { readFileSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import assert from 'node:assert/strict';
const wait = ms => new Promise(r => setTimeout(r, ms));
let room;
for (let i=0;i<100;i++) { try { room=JSON.parse(readFileSync('/tmp/family-8-buffer.json','utf8'));break; } catch { await wait(100); } }
assert(room?.invitation);
const url=new URL(room.invitation), id=url.pathname.split('/').at(-1);
const source=readFileSync('/tmp/family-8-deployed-queue.mjs','utf8');
const {AudioSendQueue}=await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`);
class Client {
  constructor(name) {
    this.errors=[];this.expected=[];this.sentPackets=0;
    this.socket=new WebSocket(`wss://${url.host}/api/rooms/${id}/socket`,['family-translator-v1',`invite.${url.hash.slice(1)}`]);
    this.ready=new Promise((resolve,reject)=>{
      const timer=setTimeout(()=>reject(Error('joining timed out')),15000);
      this.socket.addEventListener('message',event=>{
        const data=JSON.parse(event.data),p=data.packet;
        if(data.type==='connected') {this.id=data.peerID;this.send({hello:{version:1,roomID:data.room.id,identity:{id:this.id,name}}});}
        if(p?.welcome)this.send({microphoneRequest:{_0:true}});
        if(p?.microphoneReady) {
          this.queue=new AudioSendQueue({streamID:p.microphoneReady._0,onFailure:r=>this.errors.push(r),send:p=>{this.sentPackets++;this.send({audio:{id:p.id,streamID:p.streamID,samples:Buffer.from(p.bytes).toString('base64')}});}});
          clearTimeout(timer);resolve();
        }
        if(p?.audioAcknowledged)this.queue.acknowledge(p.audioAcknowledged._0);
      });
      this.socket.addEventListener('error',()=>reject(Error('socket error')));
    });
  }
  send(p){this.socket.send(JSON.stringify({type:'packet',packet:p}));}
}
const clients=[new Client('TEST microphone A'),new Client('TEST microphone B')];
await Promise.all(clients.map(c=>c.ready));
for(let n=0;n<60;n++) {
  for(const c of clients) {const b=new Uint8Array(4800).fill(n);c.expected.push(Buffer.from(b));c.queue.enqueue(b);}
  await wait(100);
}
for(let n=0;n<150 && clients.some(c=>c.queue.pending||c.queue.queuedBytes);n++)await wait(100);
await wait(200);
const received=JSON.parse(readFileSync('/tmp/family-8-buffer.json','utf8'));
for(const c of clients) {
  assert.deepEqual(c.errors,[]);
  assert.equal(c.queue.pending,null);assert.equal(c.queue.queuedBytes,0);
  assert.equal(received.hashes[c.id.toLowerCase()],createHash('sha256').update(Buffer.concat(c.expected)).digest('hex'));
  assert(c.sentPackets<60);
  c.queue.stop();c.socket.close();
}
const result={result:'passed',source:'deployed audio-send-queue.js',clients:2,host_ack_delay_ms:250,input_chunks:120,received_packets:received.packets,received_bytes:received.bytes,buffer_failures:0,pcm_hashes_match:true,microphones_captured:false,openai_requests:0};
writeFileSync('build/evidence/web-buffering-live-1.0-8.json',JSON.stringify(result,null,2)+'\n');
writeFileSync('/tmp/family-8-buffer.stop','done');console.log(JSON.stringify(result));
