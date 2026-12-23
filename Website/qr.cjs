// Draws the TestFlight QR code as a plain SVG, on this Mac, with no service.
// Needs `brew install qrencode`. Run it only if the invitation address changes:
//   node Website/qr.cjs
const {execFileSync}=require('node:child_process');
const {writeFileSync}=require('node:fs');
const {resolve}=require('node:path');
const invitation=require('./invitation.cjs');
const quiet=4;
const rows=execFileSync('qrencode',['-t','ASCII','-m','0','-l','M','-o','-',invitation],{encoding:'utf8'})
  .replace(/\n$/,'').split('\n').map(line=>line.match(/../g).map(pair=>pair==='##'));
const size=rows.length, side=size+2*quiet;
let path='';
rows.forEach((row,y)=>{
  for(let x=0;x<size;x++){
    if(!row[x])continue;
    const start=x;
    while(row[x+1])x++;
    path+=`M${start+quiet} ${y+quiet}h${x-start+1}v1h-${x-start+1}z`;
  }
});
writeFileSync(resolve(__dirname,'testflight-qr.svg'),
  `<svg xmlns="http://www.w3.org/2000/svg" width="${side*8}" height="${side*8}" viewBox="0 0 ${side} ${side}" shape-rendering="crispEdges">`+
  `<path fill="#fff" d="M0 0h${side}v${side}H0z"/><path fill="#0b1f1b" d="${path}"/></svg>\n`);
