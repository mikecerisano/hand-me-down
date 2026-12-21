// Alignment is a drag aid only. It must not change the recipe schema, size or neighbours.
const assert=require("node:assert/strict");
for(const path of ["./Bridge/Web/layout.js","../Workshop-Desk-Pocket/Source/Web/layout.js"]){
 const L=require(path);
 const parts=L.validate([
  {kind:"Finder",x:405,y:415,size:120,shape:"Square"},
  {kind:"Shutter",x:1080,y:105,size:80},
  {kind:"Timer",x:1080,y:418,size:80},
  {kind:"Flip",x:1040,y:269,size:80},
  {kind:"Speaker",x:838,y:296,size:70}
 ]);
 const near=L.align(parts,3,1076,266,6);
 assert.deepEqual(near.guides,{x:1080});
 assert.equal(near.next[3].x,1080);
 assert.equal(L.align(parts,3,1072,266,6,near.guides).next[3].x,1080);
 assert.equal(L.align(parts,3,1068,266,6,near.guides).next[3].x,1068);
 assert.equal(L.align(parts,3,1076,266,0,near.guides).next[3].x,1076);
 const both=L.align(parts,3,836,109,6);
 assert.deepEqual(both.guides,{x:838,y:105});
 assert.deepEqual(L.align(parts,4,905,398,6).guides,{y:395});
 assert.deepEqual(L.align(parts,3,1081,415,6).guides,{});
 for(const [i,p] of parts.entries()){
  for(let x=30;x<=1200;x+=66)for(let y=10;y<=790;y+=51){
   const {next,guides}=L.align(parts,i,x,y,14);
   L.validate(next);
   assert.equal(next[i].size,p.size);
   for(const key of Object.keys(guides)){
    assert.equal(next[i][key],guides[key]);
    assert(next.every((q,j)=>j===i||q===parts[j]));
   }
  }
 }
}
console.log("Alignment, free movement, release, clipping and collision checks passed");
