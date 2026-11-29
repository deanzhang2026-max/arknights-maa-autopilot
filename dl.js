const https=require('https'),http=require('http'),fs=require('fs'),path=require('path');
const [,,url,out]=process.argv;
function get(u,depth=0){
  if(depth>6){console.error('too many redirects');process.exit(2)}
  const mod=u.startsWith('https')?https:http;
  mod.get(u,{headers:{'User-Agent':'Mozilla/5.0','Accept':'*/*'}},r=>{
    if([301,302,303,307,308].includes(r.statusCode)&&r.headers.location){
      const next=new URL(r.headers.location,u).toString();r.resume();return get(next,depth+1);
    }
    if(r.statusCode!==200){console.error('HTTP '+r.statusCode+' for '+u);process.exit(3)}
    const total=parseInt(r.headers['content-length']||'0',10);
    const ws=fs.createWriteStream(out);
    let got=0,last=0;
    r.on('data',c=>{got+=c.length;const now=Date.now();if(now-last>2000){last=now;console.log((got/1048576).toFixed(1)+'/'+(total/1048576).toFixed(1)+' MB')}});
    r.pipe(ws);
    ws.on('finish',()=>{console.log('DONE '+out+' '+(got/1048576).toFixed(1)+' MB');process.exit(0)});
    ws.on('error',e=>{console.error('WRITE '+e.message);process.exit(4)});
  }).on('error',e=>{console.error('NET '+e.message);process.exit(5)});
}
get(url);
