// node render.mjs <page.html> <barsDir> <framesDir> <fps> <seconds> <size> [t1,t2,...]
import {chromium} from 'playwright-core'; import fs from 'fs';
const [page,bars,out,fps,secs,size,only]=process.argv.slice(2);
const B={};for(const k of ['select','circle','arrow','text','blur'])B[k]='data:image/png;base64,'+fs.readFileSync(`${bars}/bar-light-${k}.png`).toString('base64');
const html=fs.readFileSync(page,'utf8').replace('@@BARS@@',JSON.stringify(B)).replace('@@SIZE@@',size);
const times=only?only.split(',').map(Number):Array.from({length:fps*secs},(_,i)=>i/fps);
const br=await chromium.launch({channel:'chrome',headless:true});const N=only?1:5;
await Promise.all(Array.from({length:N},async(_,w)=>{const p=await br.newPage({viewport:{width:1920,height:1080}});p.on('pageerror',e=>console.log('ERR',e.message));await p.setContent(html);await p.evaluate(()=>window.ready);
 for(let i=w;i<times.length;i+=N){await p.evaluate(t=>{seek(t);return new Promise(r=>requestAnimationFrame(()=>r()))},times[i]);await p.screenshot({path:`${out}/${String(i).padStart(5,'0')}.jpg`,type:'jpeg',quality:95})}}));
await br.close();
