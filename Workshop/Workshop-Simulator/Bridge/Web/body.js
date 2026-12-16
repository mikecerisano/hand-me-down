// All coordinate sets use the same design space. The photo layer never enters the recipe.
const Surface=(()=>{
  const noise=new Map();
  function texture(kind){
    if(noise.has(kind)) return noise.get(kind);
    const tile=document.createElement("canvas");
    tile.width=kind==="Aluminium"?1200:384;tile.height=kind==="Aluminium"?790:384;
    const c=tile.getContext("2d"),a=c.createImageData(tile.width,tile.height);
    let seed=4579;
    function random(){seed=(Math.imul(seed,1664525)+1013904223)>>>0;return seed/4294967296}
    for(let y=0,j=0;y<tile.height;y++){
      let line=random();
      for(let x=0;x<tile.width;x++,j+=4){
        if(x%27===0) line=.7*line+.3*random();
        let v=kind==="Aluminium"?.78*line+.22*random():random();
        a.data[j]=a.data[j+1]=a.data[j+2]=v*255;a.data[j+3]=255;
      }
    }
    c.putImageData(a,0,0);noise.set(kind,tile);return tile;
  }
  function ink(hex){
    const n=parseInt(hex.slice(1),16);
    return .3*(n>>16)+.6*(n>>8&255)+.1*(n&255)>137?"#14201f":"#fffae8";
  }
  function render(canvas,p,photo){
    const g=canvas.getContext("2d");
    const {shell,accent,finish,body}=p, dark="#202124", silver="#aaa9a6";
    const fg=body==="Toy"||body==="Studio"?"#231f1b":ink(shell),instant=body==="Instant",range=body==="Rangefinder";
    function path(x,y,w,h,r){g.beginPath();g.roundRect(x,y,w,h,r)}
    function block(x,y,w,h,r,col){
      path(x,y,w,h,r);g.fillStyle=col;g.fill()
    }
    function grad(x,y,w,h,stops){
      const a=g.createLinearGradient(x,y,x+w,y+h);
      stops.forEach((c,i)=>a.addColorStop(i/(stops.length-1),c));return a;
    }
    function paint(x,y,w,h,r,col,kind,depth=10){
      g.save();
      g.shadowColor="#08090999";g.shadowBlur=depth*1.7;g.shadowOffsetY=depth;
      block(x,y,w,h,r,col);g.restore();
      g.save();path(x,y,w,h,r);g.clip();
      const metal=kind==="Aluminium", rubber=kind==="Rubber";
      block(x,y,w,h,r,grad(x,y,w,h*.18,metal?
        ["#04081430","#ffffff9c","#ffffff13","#00000020","#ffffff72","#00000022","#00000045"]:
        ["#0000001a",rubber?"#ffffff15":"#ffffff4c","#ffffff0a","#00000010","#00000033"]));
      g.globalCompositeOperation="overlay";g.globalAlpha=metal?.28:rubber?.14:.065;
      g.fillStyle=g.createPattern(texture(kind),"repeat");g.fillRect(x,y,w,h);g.restore();
      g.save();path(x+2,y+2,w-4,h-4,r-1);
      g.lineWidth=4;g.strokeStyle=grad(x,y,0,h,["#ffffff9a","#ffffff2c","#00000070"]);g.stroke();
      path(x+6,y+6,w-12,h-12,r-5);g.lineWidth=7;
      g.strokeStyle=grad(x,y,0,h,["#ffffff20","#ffffff00","#00000026"]);g.stroke();
      g.restore()
    }
    function text(str,x,y,size,col,max=240,align="center",face="Grotesque"){
      g.save();g.textAlign=align;g.textBaseline="middle";g.font=(face==="Hand"?"":"bold ")+size+"px "+face+",sans-serif";
      g.fillStyle="#ffffff44";g.fillText(str,x,y+1.6,max);
      g.fillStyle=col;g.fillText(str,x,y,max);g.restore();
    }
    function screw(x,y){
      block(x-10,y-9,20,21,10,"#181a1a");
      block(x-9,y-9,18,18,9,grad(x-9,y-9,16,15,["white","#626467"]));
      g.save();g.translate(x,y);g.rotate(Math.sin(x+y)*3);block(-6,-1.5,12,3,1,"#19191a");block(-1.5,-6,3,12,1,"#19191a");g.restore();
    }
    function wheel(x,y,r){
      const a=g.createConicGradient(0,x,y);
      ["#5a5958","#eae8e4","#817f79","#a5a49f","#5a5958","#eae8e4","#757574","#a5a49f","#5a5958"].forEach((v,i)=>a.addColorStop(i/8,v));
      paint(x-r,y-r,r*2,r*2,r,"#565759","Aluminium",9);
      for(let i=0;i<60;i++){
        g.save();g.translate(x,y);g.rotate(i*Math.PI/30);block(-1.8,r-14,3.6,14,1,"#0e10119c");g.restore();
      }
      block(x-r+12,y-r+12,2*r-24,2*r-24,r-12,a);
      block(x-r+16,y-r+16,2*r-32,2*r-32,r-16,"#00000018");
    }
    function release(x,y,r){
      const h=p.shutter==="Pill"?r*.66:r,corner=p.shutter==="Square"?r*.27:h;
      paint(x-r-19,y-h-19,2*r+38,2*h+38,corner+19,range?silver:dark,range?"Aluminium":"Rubber",10);
      block(x-r-5,y-h-5,2*r+10,2*h+10,corner+5,"#0c0d0d");
      paint(x-r,y-h,2*r,2*h,corner,accent,"Enamel",5);
      block(x-r+4,y-h+4,r*2-8,h*2-8,corner-4,grad(x,y-h,0,h*2,["#ffffff30","#ffffff00","#00000029"]));
      return [x,y,r+19,h+19];
    }
    function vents(x,y,rows){
      for(let i=0;i<rows;i++)for(let j=0;j<3;j++){
        let a=x+j*19+(i%2)*6,b=y+i*18;
        block(a,b+2,10,11,5,"#ffffff66");block(a,b,10,10,5,"#111217");
      }
    }
    function label(x,y,max){
      if(p.detail==="Tape"){
        g.save();g.translate(x,y);g.rotate(-.037);
        block(-max/2,-30,max,60,1,"#efdda8");
        for(let k=0;k<max;k+=5)block(-max/2+k,-30,2,60,0,"#825e2711");
        text(p.name,0,3,43,"#20232b",max-28,"center","Hand");g.restore()
      }else{
        text(p.name,x,y,range?52:48,fg,max);
        if(p.detail==="Stripes")["#d6402c","#f58738","#ffcd63"].forEach((col,i)=>block(x-max/2+i*max/3,y+33,max/3+1,9,0,col))
      }
    }
    function hardware(kind,shape){
      const rubber="#282a2b", bright="#f6f0dc";
      switch(kind){
      case "Shutter": release(0,0,69);break;
      case "Finder":{
        const bezel=instant?"#fff4dc":range?silver:dark;
        const w=shape==="Square"?265:350,h=shape==="Wide"?160:265;
        const inset=shape==="Wide"?20:33;
        paint(-w,-h,w*2,h*2,instant?53:32,bezel,range?"Aluminium":instant?"Enamel":"Rubber",10);
        block(-w+inset-8,-h+inset-8,2*(w-inset+8),2*(h-inset+8),21,"#121314");
        block(-w+inset,-h+inset,2*(w-inset),2*(h-inset),16,"#050607");
        const x=w-inset-5,y=h-inset-5;
        const scale=Math.min(2*x/photo.width,2*y/photo.height);
        const pw=photo.width*scale,ph=photo.height*scale;
        g.save();path(-x,-y,x*2,y*2,10);g.clip();
        const m=g.getTransform();
        canvas.finderBox=[m.e-m.a*x,m.f-m.d*y,2*m.a*x,2*m.d*y];
        g.drawImage(photo,-pw/2,-ph/2,pw,ph);
        block(-x,-y,x*2,y*2,0,grad(-x,-y,50,y*2,["#ffffff11","transparent","#0000000a"]));g.restore();
        break
      }
      case "Badge":label(0,0,362);break;
      case "Eyepiece":
        paint(-94,-46,188,92,28,rubber,"Rubber",5);
        block(-78,-33,156,66,16,grad(-78,-33,128,66,["#111c1a","#52645f","#0b1416","#1c262a"]));
        block(-68,-30,90,7,3,"#ffffff29");break;
      case "Dial":
        wheel(0,0,114);
        for(let i=0;i<8;i++){
          const a=i*Math.PI/4;
          text(["P","A","S","M","SCN","★","B","T"][i],Math.sin(a)*79,-Math.cos(a)*79,21,"#262626")
        }
        paint(-43,-43,86,86,43,silver,"Aluminium",3);break;
      case "Zoom":
        paint(-110,-43,220,86,42,rubber,"Rubber",6);
        text("W", -54,1,30,bright);text("T",54,1,30,bright);block(-2,-27,4,54,1,"#101112");break;
      case "Meter":{
        paint(-122,-73,244,146,19,"#191c1e","Rubber",5);
        block(-108,-61,216,120,12,grad(0,-61,0,120,["#b09165","#fff3cf","#e1c490"]));
        for(let i=-10;i<=10;i++){
          g.save();g.translate(0,86);g.rotate(i*.067);
          block(-1,-127,2,i%5===0?21:11,1,i>5?"#9e2820":"#332415");g.restore()
        }
        text("−   0   +",0,4,19,"#2a2521");
        g.save();g.translate(0,54);g.rotate(.38);block(-2,-92,4,95,2,"#c13623");g.restore();
        block(-31,34,62,25,8,"#211d1b");break
      }
      case "Rewind":
        wheel(0,0,80);paint(-19,-68,38,106,16,silver,"Aluminium",5);paint(-14,-65,28,30,13,rubber,"Rubber",4);break;
      case "Lever":
        paint(-107,-28,212,56,20,silver,"Aluminium",7);
        wheel(-65,0,45);screw(-65,0);paint(37,-34,74,68,16,rubber,"Rubber",4);
        for(let j=0;j<5;j++)block(50+j*12,-24,4,47,2,"#050505");break;
      case "Shoe":
        paint(-99,-71,198,142,12,silver,"Aluminium",5);block(-72,-71,144,138,5,"#1b1b1b");
        for(const x of [-73,52])paint(x,-69,21,129,7,silver,"Aluminium",4);
        for(const [x,y] of [[0,-12],[-24,30],[24,30]])block(x-11,y-11,22,22,11,grad(x-9,y-9,19,18,["#8e611c","#ffe8a3","#684214"]));break;
      case "Latch":
        paint(-44,-96,88,192,21,rubber,"Rubber",3);paint(-32,-81,64,154,19,silver,"Aluminium",6);
        block(-24,-45,48,51,10,"#141615");screw(0,42);break;
      case "Strap":
        block(-55,-62,110,128,47,"#101315");block(-43,-62,86,111,38,grad(-43,-53,81,89,["#303032","#fffdf5","#4d5050"]));
        block(-29,-46,58,80,30,"#141719");paint(-47,4,94,59,16,dark,"Rubber",5);break;
      case "Level":
        paint(-108,-35,216,70,34,dark,"Rubber",4);
        block(-94,-23,188,46,23,grad(0,-23,0,46,["#576422","#e8fc8f","#99aa22","#5f7a1c"]));
        block(-17,-20,43,38,19,"#5c702580");block(-16,-19,40,35,18,"#f9ffe096");
        for(const x of [-34,34])block(x-2,-23,4,46,1,"#1c3025");
        block(-71,-17,140,6,3,"#ffffffaa");break;
      case "Grille":
        paint(-90,-62,180,124,17,"#303235","Rubber",4);
        for(let j=-3;j<=3;j++){block(-72,j*15-3,144,10,5,"#ffffff42");block(-72,j*15-5,144,9,4,"#070809")}break;
      case "Flashbulb":
        paint(-116,-55,232,110,23,dark,"Rubber",4);
        block(-103,-43,206,86,15,grad(0,-43,0,86,["#72716b","#f9f1d9","#aba793","#fffceb","#81807a"]));
        for(let i=-15;i<=15;i++)block(i*6.4,-40,3,80,1,"#ffffff88");
        block(-89,-36,175,6,3,"#ffffffb0");
        if(canvas.flashOn){
          block(-103,-43,206,86,15,grad(0,-43,0,86,["#ffae18","#fff8c9","#ffb21f"]));
          text("ϟ ON",0,0,42,"#472506")
        }
        break;
      case "Tally":
        paint(-85,-27,170,54,14,dark,"Rubber",4);block(-73,-17,146,34,8,grad(0,-17,0,34,["#681813","#fe523e","#bb0c04"]));
        for(let i=-12;i<=12;i++)block(i*5.4,-15,2,30,1,"#fff8ee44");break;
      case "Record":
        paint(-62,-62,124,124,62,silver,"Aluminium",6);block(-53,-53,106,106,53,"#150b09");
        paint(-42,-42,84,84,42,"#c52514","Enamel",5);text("REC",0,2,21,"#fff5ee");break;
      case "Focus":
        paint(-77,-43,154,86,22,dark,"Rubber",7);text("AF • L",0,0,29,bright);break;
      case "Cassette":
        paint(-150,-68,300,136,29,rubber,"Rubber",6);
        block(-135,-53,270,106,21,"#141312");
        for(const x of [-75,75]){
          block(x-45,-45,90,90,45,"#49423b");block(x-28,-28,56,56,28,"#d7d4bd");
          g.save();g.translate(x,0);for(let j=0;j<6;j++){g.rotate(Math.PI/3);block(-5,-23,10,18,1,"#1d1b1a")}g.restore()
        }
        block(-135,-53,270,106,21,grad(-135,-53,270,43,["#88aacf20","#ffffff40","#151a2433","#eef9ff51"]));break;
      case "Date":
        paint(-111,-38,222,76,14,rubber,"Rubber",3);block(-101,-28,202,56,9,"#100f0d");
        text("’98  07  12",0,2,32,"#ff9956");break;
      case "ISO":
        wheel(0,0,70);text("ASA",0,-21,18,"#262629");text("400",0,10,33,"#171719");break;
      case "Rivet":
        block(-22,-21,44,43,22,"#050505");block(-20,-21,40,40,20,grad(-18,-19,41,38,["#f1efec","#6e7379","#333339"]));
        g.beginPath();for(let j=0;j<6;j++)g.lineTo(11*Math.cos(j*Math.PI/3),11*Math.sin(j*Math.PI/3));
        g.fillStyle="#18181a";g.fill();break;
      case "Grip":
        paint(-61,-221,122,442,47,"#242426","Rubber",7);
        for(let i=-2;i<=2;i++)block(i*17-4,-171,8,342,4,grad(i*17-4,0,8,0,["#060706","#414141","#1c1c1c"]));break;
      case "Flash":
        block(-92,-43,184,88,42,"#ffffff40");
        block(-92,-45,184,86,42,grad(0,-45,0,86,["#090909","#313332"]));
        if(canvas.flashOn){
          block(-89,-42,178,80,40,grad(0,-42,0,80,["#df7103","#ffde50","#ffb417"]));
          text("ON",41,-1,34,"#361c05")
        }else text("ϟ",-49,-1,54,"#c7c6bc");
        g.save();
        if(canvas.flashOn)g.translate(-90,0);
        paint(6,-36,78,68,29,silver,"Aluminium",5);
        for(let i=0;i<3;i++)block(28+i*14,-22,5,41,2,"#17151180");
        g.restore();break;
      case "Speaker":vents(-27,-52,6);break;
      case "Counter":
        paint(-82,-47,164,94,18,dark,"Rubber",3);block(-74,-39,148,78,13,"#080809");
        g.save();g.shadowColor="#ff6626";g.shadowBlur=9;text("0 2 4",0,3,41,"#ff9666");g.restore();break;
      case "Wheel":
        block(-100,-45,200,90,23,"#181719");
        block(-95,-38,190,76,19,grad(0,-38,0,76,["#31302f","#535353","#151516"]));
        for(let i=-9;i<=9;i++)block(i*10-3,-30,6,60,2,grad(i*10-3,0,6,0,["#0e0c0b","#757574"]));break;
      case "Slot":block(-226,-14,452,30,15,"#ffffff58");block(-226,-16,452,27,14,"#151516");break;
      case "Screw":screw(0,0);break;
      case "Lamp":{
        block(-26,-26,52,52,26,"#232121");
        const gem=g.createRadialGradient(-8,-7,2,0,0,21);
        ["#fff9d4",accent,"#431500"].forEach((v,i)=>gem.addColorStop(i/2,v));
        block(-21,-21,42,42,21,gem);break
      }
      default:{
        const c=range?"#191a1c":bright;
        paint(-58,-58,116,116,58,range?silver:rubber,range?"Aluminium":"Rubber",6);
        g.strokeStyle=c;g.lineWidth=5;g.lineCap="round";g.lineJoin="round";
        g.beginPath();
        if(kind==="Play"){g.moveTo(-14,-24);g.lineTo(24,0);g.lineTo(-14,24);g.closePath()}
        if(kind==="Flip"){g.arc(0,0,23,-.5,5.1);g.moveTo(6,-8);g.lineTo(10,-22);g.lineTo(-4,-30)}
        if(kind==="Timer"){g.arc(0,4,22,0,7);g.moveTo(-6,-28);g.lineTo(6,-28);g.moveTo(0,-9);g.lineTo(0,4);g.lineTo(10,9)}
        if(kind==="Grid"){
          g.rect(-26,-22,52,44);
          for(const n of [-8,8]){g.moveTo(n,-20);g.lineTo(n,20);g.moveTo(-25,n);g.lineTo(25,n)}
        }
        g.stroke()
      }}
    }
    // The live camera uses this same drawing for the moving switch, at
    // the part's exact size. No second full camera bitmap crosses the bridge.
    if(canvas.flashSprite){
      g.save();g.translate(canvas.width/2,canvas.height/2);
      hardware(canvas.flashSprite);g.restore();return
    }
    if(typeof canvas.previewPart==="string"){
      const kind=canvas.previewPart,[w,h]=Layout.specs[kind];
      g.clearRect(0,0,canvas.width,canvas.height);g.save();
      g.translate(canvas.width/2,canvas.height/2);
      const s=Math.min((canvas.width-30)/(2*w),(canvas.height-32)/(2*h),1.5);
      g.scale(s,s);hardware(kind);g.restore();return
    }
    if(p.parts){
      g.clearRect(0,0,1200,790);
      if(body==="Cinema"){
        paint(1,2,1198,786,46,"#1d2024","Rubber",0);
        paint(24,27,777,731,33,"#303338","Rubber",5);
        paint(43,46,740,138,18,shell,finish,3);
        paint(824,28,351,731,42,"#111316","Rubber",2);
        for(let x=0;x<2;x++)block(802+x*7,57,5,680,2,x?"#ffffff2b":"#060708");
        block(44,209,191,10,4,accent);block(607,209,166,10,4,accent);
      }else if(body==="Dive"){
        paint(2,2,1196,786,78,"#232528","Rubber",0);
        paint(24,23,1152,744,67,shell,finish,0);
        for(const x of [2,1044])for(const y of [3,649]){
          paint(x,y,154,137,61,"#232528","Rubber",5);
          for(let i=0;i<4;i++)block(x+29+27*i,y+35,9,68,4,"#0e1112")
        }
        paint(803,41,331,705,103,"#0a171933","Rubber",2)
      }else if(body==="Toy"){
        paint(2,2,1196,786,113,shell,finish,0);
        paint(414,31,745,725,103,"#ffefd3","Enamel",9);
        for(let i=0;i<3;i++)block(19,382+i*17,397,17,2,["#ef5447","#f4b532","#359f92"][i])
      }else if(body==="Studio"){
        paint(2,2,1196,786,42,"#46352b","Rubber",0);
        for(let y=12;y<780;y+=7){
          g.beginPath();g.moveTo(30,y);g.bezierCurveTo(420,y+Math.sin(y/48)*25,600,y-22,1170,y);
          g.strokeStyle="rgba(216,141,64,"+(.1+.08*Math.sin(y))+")";g.lineWidth=5;g.stroke()
        }
        paint(30,36,317,723,26,shell,finish,6);
        for(let j=0;j<5;j++)paint(370+j*13,105+j*13,699-j*26,647-j*26,33,j===4?"#151413":"#262220","Rubber",3);
        paint(455,32,518,111,18,"#b29059","Aluminium",4)
      }else if(body==="VHS"){
        paint(2,2,1196,786,55,"#202328","Rubber",0);
        paint(30,24,704,740,31,shell,finish,4);
        paint(753,25,420,737,36,"#41444a","Aluminium",7);
        block(40,600,682,9,3,"#1d242c99");
        for(let j=0;j<12;j++)block(766+j*35,236,23,6,3,"#181b1c")
      }else{
      paint(2,2,1196,786,instant?91:range?33:63,shell,finish,0);
      if(range){
        paint(2,195,1196,593,31,"#212121","Rubber",0);
        block(7,197,1186,7,3,"#101010");
      }else if(instant){
        block(12,575,1176,6,2,"#00000036"); block(12,581,1176,3,1,"#ffffff38");
      }else{block(5,188,1190,4,2,"#00000050");block(5,192,1190,2,1,"#ffffff30")}
      }
      for(const part of p.parts){
        g.save();g.translate(part.x,part.y);
        g.scale(part.size/100,part.size/100);
        if(part.kind==="Badge"&&p.detail!=="Tape"&&((range&&part.y>195)||(body==="Cinema"&&part.y>184)||(body==="VHS"&&part.x>740))){
          text(p.name,0,0,48,"#fff6df",362);
          if(p.detail==="Stripes")block(-176,33,352,10,3,accent)
        }else hardware(part.kind,part.shape);
        g.restore()
      }
      const b=p.parts.find(a=>a.kind==="Shutter"),r=.88*b.size;
      return [b.x,b.y,r,p.shutter==="Pill"?.65*b.size:r]
    }
    g.clearRect(0,0,1200,790);
    let box,button;
    paint(2,2,1196,786,instant?97:range?38:67,shell,finish,0);
    if(instant){
      paint(64,55,758,684,76,"#f8eed9","Enamel",12);
      block(170,92,548,16,8,"#252423");
      box=[210,160,464,464];button=release(1002,252,101);
      vents(971,470,6);label(442,675,410);screw(918,705);screw(1100,705);
    }else if(range){
      paint(2,180,1196,610,37,"#212121","Rubber",0);
      block(0,185,1200,10,3,"#101010");
      label(320,88,443);wheel(823,92,78);text("400",823,93,35,"#191a1b");
      button=release(1062,92,55);box=[157,258,886,418];
      for(const x of [57,1142])for(const y of [229,727])screw(x,y);
      text("H A N D M E D O W N",600,745,15,"#cccac2");
    }else{
      paint(47,44,174,79,23,dark,"Rubber",5);
      block(63,56,140,54,14,grad(60,52,114,56,["#314044","#56655b","#0b1416","#1c262a"]));
      label(505,76,423);block(65,161,1070,3,1,"#00000055");
      box=[80,213,646,478];button=release(1034,83,51);
      wheel(952,334,128);
      for(let i=0;i<8;i++){
        let a=i*Math.PI/4;text(["P","A","S","M","SCN","★","B","T"][i],952+Math.sin(a)*87,334-Math.cos(a)*87,20,"#252624");
      }
      paint(902,284,100,100,50,silver,"Aluminium",4);
      vents(1103,419,6);
      paint(836,556,220,80,40,dark,"Rubber",5);
      text("W    /    T",946,597,30,"#e8e7db");screw(58,745);screw(1145,745);
      text("H A N D M E D O W N",398,750,15,fg);
    }
    canvas.finderBox=box;
    const [x,y,w,h]=box;
    paint(x-37,y-37,w+74,h+74,36,range?silver:dark,range?"Aluminium":"Rubber",12);
    block(x-15,y-15,w+30,h+30,17,"#060708");
    g.save();path(x,y,w,h,7);g.clip();g.fillStyle="#070907";g.fillRect(x,y,w,h);
    const ratio=Math.min(w/photo.width,h/photo.height);
    g.drawImage(photo,x+(w-photo.width*ratio)/2,y+(h-photo.height*ratio)/2,photo.width*ratio,photo.height*ratio);
    block(x,y,w,h,0,grad(x,y,w*.3,h,["#ffffff16","#ffffff00","#00000008"]));g.restore();
    return button;
  }
  return (canvas,p,photo)=>{
    const ctx=canvas.getContext("2d");
    ctx.save();
    if(!canvas.previewPart&&!canvas.flashSprite&&canvas.width!==1200)ctx.scale(canvas.width/1200,canvas.height/790);
    try{return render(canvas,Recipe.withLayout(p),photo)}finally{ctx.restore()}
  };
})();
