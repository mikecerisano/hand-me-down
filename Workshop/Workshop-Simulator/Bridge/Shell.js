// Only a static body crosses into native capture. Never snapshot the user's test image.
function nativeShell(p){
 const body=document.createElement("canvas"),black=document.createElement("canvas");
 body.width=1200;body.height=790;black.width=black.height=1;
 black.getContext("2d").fillRect(0,0,1,1);
 const layout=Recipe.withLayout(p);
 const [x,y,w,h]=Surface(body,layout,black);
 if(!body.finderBox)throw Error("Missing finder");
 const data={recipe:JSON.stringify(p),body:body.toDataURL("image/png").split(",")[1],
  finder:JSON.stringify(body.finderBox),shutter:JSON.stringify([x-w,y-h,2*w,2*h])};
 if(layout!==p)data.defaultParts=JSON.stringify(layout.parts);
 const flash=layout.parts?.find(v=>v.kind==="Flash")||layout.parts?.find(v=>v.kind==="Flashbulb");
 if(flash){
   const [w,h]=Layout.specs[flash.kind];
   const sprite=document.createElement("canvas");
   sprite.width=2*w;sprite.height=2*h;sprite.flashSprite=flash.kind;sprite.flashOn=true;
   Surface(sprite,layout,black);
   data.flashArt=sprite.toDataURL("image/png").split(",")[1]
 }
 body.width=body.height=1;
 return data
}
