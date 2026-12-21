const fs=require('node:fs'),cp=require('node:child_process'),engine=require('./Bridge/Web/look.js');
// --app exercises the actual finder with a checked-in fixture, so a fresh
// checkout can compare it to the editor without a simulator export.
const app=process.argv.includes('--app');
const root=app?'../../SnapshotDrawer/Workshop/':'App/SnapshotDrawer/Workshop/';
const source=['WorkshopRecipe','Flare','WorkshopPrint'].map(name=>fs.readFileSync(root+name+'.swift','utf8')).join('\n');
const sample=JSON.parse(fs.readFileSync(app?'../../SnapshotDrawerTests/Fixtures/gumdrop.json':'Checks/Recovered/HandMeDown-Camera-93fabbdc.json'));
const wide=app?{...sample,frame:'2.39:1',streak:90}:JSON.parse(fs.readFileSync('Checks/Recovered/HandMeDown-Camera-540b0e5c.json'));
const cases=[sample,wide,{...sample,streak:100,span:100,flare:'Amber',halation:200,shadows:100,highlights:-100},
 {...sample,streak:0,exposure:-20,contrast:100,bloom:0,halation:0,grain:0}];
if(app)cases.push({...sample,palette:'Sepia',bloom:0}, {...sample,palette:'Silver',halation:0,grain:100});
if(app){
 const recipe=require('./Bridge/Web/recipe.js');
 for(const style of recipe.grains){
   cases.push(recipe.check(recipe.withGrain({...sample,name:style,grain:92},style,85,45)));
 }
 for(const stock of recipe.darkChoices.stock){
   for(const palette of ["Colour","Silver","Sepia"]){
     const i=recipe.darkChoices.stock.indexOf(stock);
     const look=recipe.withDarkroom({...wide,name:stock+" "+palette,palette},
       {stock,paper:recipe.darkChoices.paper[i],filter:recipe.darkChoices.filter[i],
        sky:-65,reds:17,foliage:32,toe:50,development:82,lowTone:-61,highTone:49,rolloff:76,grainBias:64});
     cases.push(recipe.check(i===1?recipe.withGrain(look,"Pushed",30,12):look))
   }
 }
 cases.push(recipe.withDarkroom({...sample,contrast:100,shadows:100,highlights:-100},
   {stock:"Chrome",paper:"Newsprint",development:100,toe:-100,rolloff:100}));
 cases.push(recipe.withGrain({...wide,palette:'Silver'},'Digital',-100,-100));
}
const tests=cases.map((p,idx)=>{
 // Small samples clamp the grain lattice to a single pixel. Exercise
 // interpolation and colour noise at the actual print width too.
 const full=app && ['Super 8','Digital'].includes(p.grainStyle) && p.palette==='Colour';
 const w=full?1000:64,h=full?24:idx===1?27:64;
 const raw=Buffer.alloc(w*h*4);
 for(let i=0;i<w*h;i++){
   const k=i*4,x=i%w,y=i/w|0;
   raw[k]=x*3;raw[k+1]=y*3;raw[k+2]=(x+2*y)%190;raw[k+3]=255;
   if(Math.hypot(x-36,y-12)<=1.6||x<9&&y<12) raw.fill(255,k,k+3)
 }
 const result=new Uint8ClampedArray(raw.length);
 engine.render({w,h,pixels:{data:raw}},p,result);
 return [w,h,Buffer.from(JSON.stringify(p)).toString('base64'),raw.toString('base64'),Buffer.from(result).toString('base64')];
});
const swift=source+'\nlet cases:[(Int,Int,String,String,String)] = [\n'+tests.map(t=>'('+t.map(v=>JSON.stringify(v)).join(',')+')').join(',\n')+']\n'+`
for (w,h,encoded,bytes,expected) in cases {
 let recipe=try WorkshopRecipe(json:Data(base64Encoded:encoded)!)
 let print=try WorkshopPrint(rgba:Array(Data(base64Encoded:bytes)!),width:w,height:h)
 let cached=WorkshopPrint.tone(recipe)
 let result=print.render(recipe,preparedCurve:cached)
 precondition(result==print.render(recipe))
 ${app?`let texture=WorkshopPrint.Texture(width:w,height:h,recipe:recipe)
 let finder=try WorkshopPrint(rgba:Array(Data(base64Encoded:bytes)!),width:w,height:h,texture:texture)
 precondition(result==finder.render(recipe,preparedCurve:cached))
 var same=Array(Data(base64Encoded:bytes)!)
 try print.developDetail(recipe,rgba:&same,width:w,height:h)
 precondition(result==same)`:''}
 let diff=zip(result,Data(base64Encoded:expected)!).map { abs(Int($0)-Int($1)) }
 Swift.print(recipe.name,w,h,"peak",diff.max()!,"of 255","changed channels",diff.filter{$0 != 0}.count)
 precondition(diff.max()!<=1)
}`;
const out=cp.spawnSync('/usr/bin/nice',['-n','18','xcrun','swift','-swift-version','6','-'],{input:swift,encoding:'utf8',timeout:30000});
console.log(out.stdout.trim());if(out.status!==0){console.error(out.stderr.slice(0,600));process.exit(1)}
