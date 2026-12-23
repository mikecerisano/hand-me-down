// Local-only. Start local.cjs with a clean memory store before running.
const puppeteer=require('puppeteer-core');
const assert=require('node:assert/strict');
const origin='http://127.0.0.1:18746';
(async()=>{
 const browser=await puppeteer.launch({executablePath:process.env.CHROME||'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',headless:true});
 try{
  const errors=[];
  async function tab(path,width){
    const page=await browser.newPage();
    page.setDefaultTimeout(6500);
    page.on('pageerror',e=>errors.push(e.message));
    page.on('dialog',d=>d.accept());
    await page.setViewport({width,height:840});
    await page.goto(origin+path);
    return page;
  }
  const example=await fetch(origin+'/cards/rink-rat-98.png');
  assert.equal(example.headers.get('content-type'),'image/png');
  const shelf=await tab('/community/',390);
  await shelf.waitForFunction(()=>document.querySelector('#galleryStatus').textContent.startsWith('No community cameras yet'));
  assert.equal(await shelf.$('#starterShelf, .starters, #makers li'),null);
  assert(await shelf.$eval('#sortTools',e=>e.hidden));
  await shelf.close();
  // Supply a full local catalogue without filling the real moderation queue.
  const full=await browser.newPage();
  await full.setViewport({width:390,height:840});
  const recipe=await (await fetch(origin+'/recipes/rink-rat-98.json')).json();
  const items=Array.from({length:500},(_,i)=>({
    id:'c-'+String(i).padStart(20,'0'),recipe:{...recipe,name:'Camera '+i},adds:i,downloads:0
  }));
  items.unshift({id:'c-'+'a'.repeat(20),recipe:{format:'future'}},null);
  full.on('pageerror',e=>errors.push(e.message));
  await full.setRequestInterception(true);
  full.on('request',r=>r.url()===origin+'/api/community/?format=7'?
    r.respond({contentType:'application/json',body:JSON.stringify({items})}):r.continue());
  await full.goto(origin+'/community/');
  await full.waitForSelector('#makers a');
  assert.equal(await full.$$eval('#makers canvas',xs=>xs.length),32);
  await full.click('.makerPages button:last-child');
  assert.equal(await full.$eval('#makers strong',e=>e.innerText),'Camera 16');
  await full.click('.makerPages button:first-child');
  assert(await full.$eval('.makerPages button:first-child',b=>b.disabled));
  await full.evaluate(()=>{
    const next=document.querySelector('.makerPages button:last-child');
    for(let i=0;i<31;i++)next.click();
  });
  assert(await full.$eval('.makerPages button:last-child',b=>b.disabled));
  assert.equal(await full.$eval('#makers strong',e=>e.innerText),'Camera 496');
  await full.select('#sortTools select','popular');
  assert.equal(await full.$eval('#makers strong',e=>e.innerText),'Camera 499');
  await full.type('#sortTools input','camera 321');
  assert.equal(await full.$eval('#makers strong',e=>e.innerText),'Camera 321');
  assert.equal(await full.$$eval('#makers canvas',xs=>xs.length),2);
  await full.close();
  const maker=await tab('/workshop/',390);
  await maker.waitForFunction(()=>image&&source);
  const before=await maker.evaluate(()=>json());
  await maker.click('.galleryShortcut button');
  await maker.waitForFunction(()=>document.querySelector('#bagHelp').textContent.startsWith('No community cameras yet'));
  assert.equal(await maker.$('#shelf article'),null);
  await maker.click('#bagDone');
  const silver=await (await fetch(origin+'/recipes/belmont.json')).json();
  const cards=Array.from({length:9},(_,i)=>({id:'c-'+String(i).padStart(20,'0'),
    recipe:{...silver,name:'Custom '+i},adds:i,downloads:0}));
  await maker.setRequestInterception(true);
  maker.on('request',r=>r.url()===origin+'/api/community/?format=7'?
    r.respond({contentType:'application/json',body:JSON.stringify({items:cards})}):r.continue());
  await maker.click('.galleryShortcut button');
  await maker.waitForFunction(()=>document.querySelectorAll('#shelf img[data-ready=true]').length===9);
  assert.equal(await maker.$$eval('#shelf article',els=>els.length),9);
  await maker.$eval('#bag',el=>el.scrollTop=el.scrollHeight);
  assert(await maker.$$eval('#shelf img',els=>els.every(e=>e.naturalHeight===316&&e.naturalWidth===480)));
  await maker.$eval('#bag',el=>el.scrollTop=0);
  await maker.type('#bag input[type=search]','custom 3');
  await maker.click('.galleryOrder button:last-child');
  await maker.waitForSelector('.printCover img[data-ready=true]');
  await maker.click('#shelf article div button:nth-child(3)');
  const after=JSON.parse(await maker.evaluate(()=>json()));
  for(const key of ['name','body','frame','parts','shell','by'])assert.deepEqual(after[key],JSON.parse(before)[key]);
  assert.equal(after.palette,'Silver');
  assert(await maker.$eval('#warmth',e=>!e.offsetWidth));
  await maker.click('#stepBack');
  assert.equal(await maker.evaluate(()=>json()),before);
  await maker.click('[aria-controls=fine-exposure]');
  await maker.click('#fine-exposure button:nth-child(3)');
  assert.equal(await maker.evaluate(()=>model.exposure),1);
  await maker.click('#fine-exposure button:nth-child(2)');
  assert.equal(await maker.evaluate(()=>model.exposure),0);
  await maker.click('#stepBack');
  assert.equal(await maker.evaluate(()=>model.exposure),1);
  await maker.click('[aria-controls=fine-grain]');
  assert(await maker.$eval('#fine-exposure',e=>e.hidden));
  const classic=await maker.evaluate(()=>json());
  await maker.click('.grainTypes [data-style="Super 8"]');
  await maker.click('[aria-controls=fine-grainSize]');
  await maker.click('#fine-grainSize button:nth-child(3)');
  assert.equal(await maker.evaluate(()=>JSON.parse(json()).grainSize),1);
  await maker.click('#stepBack');
  assert.equal(await maker.evaluate(()=>model.grainSize),0);
  await maker.click('#stepBack');
  assert.equal(await maker.evaluate(()=>json()),classic);
  await maker.click('.grainTypes [data-style="Digital"]');
  await maker.click('.grainTypes [data-style="Classic"]');
  assert.equal(await maker.evaluate(()=>JSON.parse(json()).grainStyle),undefined);
  assert(await maker.$eval('#roughness',el=>!el.offsetWidth));
  const oldFormat=await maker.evaluate(()=>model.format);
  await maker.click('#darkroom summary');
  assert.equal(await maker.evaluate(()=>model.format),oldFormat);
  await maker.click('[aria-label="Stock"] button:nth-child(3)');
  await maker.click('[aria-label="Print paper"] button:nth-child(2)');
  await maker.click('[aria-controls=fine-sky]');
  await maker.click('#fine-sky button:first-child');
  const dark=await maker.evaluate(()=>JSON.parse(json()));
  assert.equal(dark.format,'handmedown-workshop-7');
  assert.equal(dark.sky,-1);
  assert.equal(dark.stock,'Tungsten');
  assert.equal(dark.paper,'Matte');
  await maker.click('#darkroom > button');
  assert.equal(await maker.evaluate(()=>model.stock),undefined);
  await maker.click('#stepBack');
  assert.deepEqual(await maker.evaluate(()=>JSON.parse(json())),dark);
  await maker.close();
  const creator=await tab('/workshop/',390);
  await creator.waitForFunction(()=>image&&source);
  async function submit(name){
    console.log('Submitting',name);
    await creator.evaluate(name=>{
      const p={...approvedSamples[0].recipe,name,by:"Test artist"};
      window.requestReview(name==="Review revised"?Recipe.withDarkroom(Recipe.withGrain(p,"16mm",8,12),{stock:"Chrome",sky:-50}):p)
    },name);
    const sent=creator.waitForResponse(r=>r.url().endsWith('/api/community/')&&r.request().method()==='POST');
    await creator.click('#okChoice');
    const response=await sent;
    assert.equal(response.status(),200);
    const result=await response.json();
    assert.equal(result.state,'pending');
    return result.id;
  }
  const catalogue=async()=>await(await fetch(origin+'/api/community/?format=7')).json();
  const fake=await fetch(origin+'/api/community/',{method:'POST',headers:{'Content-Type':'application/json'},body:'{"action":"queue"}'});
  assert.equal(fake.status,401);
  const receipts=()=>creator.evaluate(()=>JSON.parse(localStorage.getItem('hmd.workshop.receipts.v1')||'[]'));
  const firstID=await submit('Review test');
  const request=body=>fetch(origin+'/api/community/',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});
  assert.equal((await fetch(origin+'/cameras/'+firstID+'/')).status,404);
  assert.equal((await fetch(origin+'/cards/'+firstID+'.png')).status,404);
  const starter=await creator.evaluate(()=>approvedSamples.find(r=>r.recipe.name==='Rink Rat 98').recipe);
  const refused=await request({action:'submit',token:'0'.repeat(64),recipe:starter,consent:true});
  assert.equal(refused.status,409);
  assert((await refused.json()).rejected);
  // Touching a Darkroom slider and moving it back must not create a new starter.
  const neutral=await creator.evaluate(p=>Recipe.withDarkroom(p),starter);
  const neutralCopy=await request({action:'submit',token:'0'.repeat(64),recipe:neutral,consent:true});
  assert.equal(neutralCopy.status,409);
  assert((await neutralCopy.json()).rejected);
  await creator.reload();
  await creator.waitForFunction(()=>image&&source);
  assert.equal(JSON.parse((await receipts())[0].recipe).name,'Review test');
  // A separate browser without the original token must not retain a rejected duplicate.
  const other=await browser.createBrowserContext();
  const copy=await other.newPage();
  await copy.goto(origin+'/workshop/');
  await copy.waitForFunction(()=>image&&source);
  await copy.evaluate(()=>requestReview({...approvedSamples[0].recipe,name:'Review test',by:'Test artist'}));
  const conflict=copy.waitForResponse(r=>r.status()===409);
  await copy.click('#okChoice');
  await conflict;
  await copy.waitForFunction(()=>localStorage.getItem('hmd.workshop.receipts.v1')==='[]');
  await other.close();
  assert.deepEqual(await catalogue(),{items:[]});
  const admin=await tab('/admin/',1200);
  await admin.type('#secret','local-review');
  await admin.click('#signin button');
  const first='.reviewRow';
  async function loaded(){
    await admin.waitForSelector(first+' h2');
    await admin.waitForFunction(()=>document.querySelector('.reviewRow canvas.proof')?.width>300);
  }
  await loaded();
  await admin.type(first+' textarea','Change the title');
  await admin.click(first+' .buttons button:last-child');
  await admin.waitForSelector(first,{hidden:true});
  console.log('Reading decision');
  await creator.bringToFront();
  await creator.evaluate(()=>document.getElementById('bagOpen').click());
  await creator.click('#reviews');
  await creator.waitForSelector('#shelf article button');
  await creator.click('#shelf article button');
  await creator.waitForFunction(()=>document.getElementById('shelf').innerText.includes('Change the title'));
  await creator.click('#shelf article button:nth-of-type(2)');
  await creator.waitForFunction(()=>model.name==='Review test');
  const second=await submit('Another camera');
  const id=await submit('Review revised');
  await admin.bringToFront();
  await admin.click('#refresh');await loaded();
  await admin.type('.reviewRow:nth-child(2) textarea','Unsent feedback');
  await admin.click(first+' .buttons button:first-child');
  await admin.waitForFunction(()=>document.querySelectorAll('.reviewRow').length===1);
  await admin.click('#filters button:nth-child(3)');
  await admin.click('#filters button:first-child');
  assert.equal(await admin.$eval(first+' textarea',el=>el.value),'Unsent feedback');
  assert.deepEqual(Object.keys((await catalogue()).items[0]).sort(),['adds','downloads','id','recipe']);
  await creator.bringToFront();
  await creator.evaluate(()=>document.getElementById('bagOpen').click());
  await creator.click('#reviews');
  await creator.waitForSelector('#shelf article button');
  await creator.click('#shelf article button');
  await creator.waitForSelector('.publishedURL');
  assert.equal(await creator.$eval('.publishedURL',a=>a.href),'https://handmedown.camera/cameras/'+id+'/');
  await creator.click('#bagDone');
  const post=async body=>{
    const res=await fetch(origin+'/api/community/',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});
    assert.equal(res.status,200);
    return res.json();
  };
  await admin.bringToFront();
  await loaded();
  await admin.click(first+' .buttons button:first-child');
  await admin.waitForSelector(first,{hidden:true});
  assert.deepEqual((await catalogue()).items.map(r=>r.id),[second,id]);
  const v6=await (await fetch(origin+'/api/community/?format=6')).json();
  assert.deepEqual(v6.items.map(r=>r.id),[second]);
  assert.equal((await catalogue()).items[1].recipe.stock,"Chrome");
  const legacy=await (await fetch(origin+'/api/community/')).json();
  assert.deepEqual(legacy.items.map(r=>r.id),[second]);
  assert.equal((await catalogue()).items[1].recipe.grainStyle,'16mm');
  for(const kind of ['downloads','adds']){
    const result=await Promise.all([1,2].map(()=>post({action:'activity',id,kind})));
    assert.equal(result.filter(item=>item.counted).length,1);
  }
  await admin.click('#activity');
  await admin.waitForSelector('#stats .cameraRanks li a');
  assert.equal(await admin.$eval('.cameraRanks a',a=>a.textContent),'Review revised');
  assert.deepEqual(await admin.$$eval('.cameraRanks li:first-child .statsBar span',xs=>xs.map(x=>x.textContent)),['1','1']);
  await admin.click('#stats .statsHead:nth-of-type(2) button:last-child');
  assert.equal(await admin.$$eval('.cameraRanks li',xs=>xs.length),2);
  await admin.click('#moderate');
  console.log('Opening approved camera');
  const gallery=await tab('/community/',390);
  await gallery.waitForSelector('#makers a');
  assert.equal(await gallery.$eval('#makers strong',e=>e.innerText),'Another camera');
  await gallery.type('#sortTools input','tést artist');
  assert.equal(await gallery.$$eval('#makers li:not([hidden])',xs=>xs.length),2);
  assert.equal(await gallery.$('#starterShelf, .starters'),null);
  await gallery.$eval('#sortTools input',e=>{e.value='';e.dispatchEvent(new Event('input'))});
  await gallery.click('#sortTools button:last-child');
  await gallery.waitForFunction(()=>document.querySelector('#makers canvas:nth-child(2):not([hidden])')?.width>300);
  await gallery.click('#sortTools button:first-child');
  for(const key of ['popular','adds','downloads','name','new','popular']){
    await gallery.select('#sortTools select',key);
    assert.equal(await gallery.$eval('#makers strong',e=>e.innerText),['name','new'].includes(key)?'Another camera':'Review revised');
  }
  assert.equal(await gallery.$eval('#makers .counts',e=>e.innerText),'1 app bag add · 1 download request');
  await Promise.all([gallery.waitForNavigation(),gallery.click('#makers a')]);
  assert.equal(gallery.url(),origin+'/cameras/'+id+'/');
  await gallery.waitForSelector('#communityCamera h1');
  // Visible without opening the recipe file directions.
  assert(await gallery.$eval('#communityCamera .needsLatest',el=>el.offsetHeight>0&&/latest HandMeDown\./.test(el.textContent)));
  assert(await gallery.$eval('#betaLink',el=>el.hidden));
  assert(await gallery.$eval('.takeHome',el=>el.querySelector('a').matches('.joinBeta')));
  const publicURL='https://handmedown.camera/cameras/'+id+'/';
  assert.equal(await gallery.$eval('link[rel="canonical"]',e=>e.href),publicURL);
  assert.equal(await gallery.$eval('meta[property="og:url"]',e=>e.content),publicURL);
  assert.match(await gallery.$eval('meta[property="og:title"]',e=>e.content),/Review revised/);
  const card=await fetch(origin+'/cards/'+id+'.png');
  assert.equal(card.status,200);
  assert.equal(card.headers.get('content-type'),'image/png');
  const bytes=Buffer.from(await card.arrayBuffer());
  assert.equal(bytes.readUInt32BE(16),1200);
  assert.equal(bytes.readUInt32BE(20),630);
  assert.equal(await gallery.$eval('a[href^="handmedown:"]',e=>e.href),'handmedown://camera/'+id);
  await gallery.waitForFunction(()=>document.querySelector('.pair canvas.proof')?.width>300);
  assert(await gallery.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  const click=gallery.waitForRequest(req=>req.postData()?.includes('"downloads"'));
  await gallery.$eval('a[download]',e=>{e.addEventListener('click',event=>event.preventDefault());e.click()});
  assert.deepEqual(JSON.parse((await click).postData()),{action:'activity',kind:'downloads',id});
  console.log('Reporting');
  await gallery.click('#communityCamera button');
  await gallery.waitForFunction(()=>document.body.innerText.includes('flagged for review'));
  await Promise.all([gallery.waitForNavigation(),gallery.click('.tryWorkshop')]);
  await gallery.waitForSelector('#handoff[open].fromLink');
  assert.match(await gallery.$eval('#parcelInfo',el=>el.textContent),/16mm grain/);
  await gallery.click('#loadTransfer');
  assert.equal(await gallery.evaluate(()=>model.roughness),12);
  assert.equal(await gallery.evaluate(()=>model.sky),-50);
  assert.equal(await gallery.evaluate(()=>model.name),'Review revised');
  await gallery.evaluate(()=>document.getElementById('bagOpen').click());
  console.log('Loading gallery in editor');
  await gallery.click('#catalog');
  await gallery.waitForSelector('.galleryOrder option[value=popular]');
  await gallery.select('.galleryOrder select','popular');
  await gallery.waitForFunction(()=>document.querySelector('#shelf h3')?.innerText==='Review revised');
  // Borrow a classic look, then bring the new grain back independently of hardware.
  await gallery.click('#shelf article:nth-of-type(2) div button:nth-child(3)');
  assert.equal(await gallery.evaluate(()=>JSON.parse(json()).grainStyle),undefined);
  assert.equal(await gallery.evaluate(()=>JSON.parse(json()).stock),undefined);
  await gallery.evaluate(()=>window.openGallery());
  await gallery.waitForFunction(()=>document.querySelector('#shelf h3')?.innerText==='Review revised');
  await gallery.click('#shelf article div button:nth-child(3)');
  assert.equal(await gallery.evaluate(()=>JSON.parse(json()).grainStyle),'16mm');
  assert.equal(await gallery.evaluate(()=>JSON.parse(json()).stock),'Chrome');
  const addButton=await gallery.evaluateHandle(()=>{
    window.openGallery();
    return document.querySelector('#shelf article div button:nth-child(2)');
  });
  await gallery.waitForFunction(()=>!document.querySelector('#bagStatus').textContent.includes('Checking'));
  assert(await addButton.evaluate(el=>el.isConnected),'Unchanged feed replaced the add button during a tap');
  await gallery.click('#shelf article div button:nth-child(2)');
  await gallery.click('#mine');
  assert.equal(await gallery.$eval('#shelf article h3',e=>e.innerText),'Review revised');
  await admin.bringToFront();
  await admin.click('#refresh');
  await admin.waitForFunction(()=>document.querySelector('#filters').innerText.includes('Flagged (1)'));
  await admin.click('#filters button:nth-child(2)');await loaded();
  await admin.type(first+' textarea','Retired');
  await admin.click(first+' .buttons button:last-child');
  await admin.waitForSelector(first,{hidden:true});
  assert.deepEqual((await catalogue()).items.map(r=>r.id),[second]);
  assert.equal((await fetch(origin+'/cameras/'+id+'/')).status,404);
  assert.equal((await fetch(origin+'/cards/'+id+'.png')).status,404);
  await admin.click('#logout');
  assert(await admin.$eval('#desk',e=>e.hidden));
  // Drop the response after the server commits. Reloading and retrying must
  // use the same receipt and preserve the submitted snapshot.
  await creator.bringToFront();
  await creator.evaluate(()=>{
    const send=window.fetch;
    window.fetch=async(...args)=>{
      const res=await send(...args);
      if(JSON.parse(args[1]?.body||'{}').action==='submit'){
        await res.json();
        window.lostReply=true;
        throw Error('simulated connection loss')
      }
      return res
    };
    requestReview({...approvedSamples[0].recipe,name:'Lost reply',by:'Test artist'})
  });
  await creator.click('#okChoice');
  await creator.waitForFunction(()=>window.lostReply);
  const uncertain=(await receipts())[0];
  assert.equal(uncertain.uncertain,'yes');
  await creator.reload();
  await creator.waitForFunction(()=>image&&source);
  await submit('Lost reply');
  await creator.waitForFunction(()=>!JSON.parse(localStorage.getItem('hmd.workshop.receipts.v1'))[0].uncertain);
  const confirmed=await receipts();
  assert.equal(confirmed[0].token,uncertain.token);
  assert.equal(confirmed.filter(r=>r.name==='Lost reply').length,1);
  assert.deepEqual(errors,[]);
  console.log('Passed private queue, revision, receipt, approval, gallery, app link, browser import, bag, report, removal and logout.');
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
