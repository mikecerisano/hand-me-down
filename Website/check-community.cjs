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
  const creator=await tab('/workshop/',390);
  await creator.waitForFunction(()=>image&&source);
  async function submit(name){
    console.log('Submitting',name);
    await creator.evaluate(name=>window.requestReview({...approvedSamples[0].recipe,name,by:"Test artist"}),name);
    const sent=creator.waitForResponse(r=>r.url().endsWith('/api/community/')&&r.request().method()==='POST');
    await creator.click('#okChoice');
    const response=await sent;
    assert.equal(response.status(),200);
    const result=await response.json();
    assert.equal(result.state,'pending');
    return result.id;
  }
  const catalogue=async()=>await(await fetch(origin+'/api/community/')).json();
  const fake=await fetch(origin+'/api/community/',{method:'POST',headers:{'Content-Type':'application/json'},body:'{"action":"queue"}'});
  assert.equal(fake.status,401);
  await submit('Review test');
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
  await creator.click('#bagDone');
  const id=await submit('Review revised');
  await admin.bringToFront();
  await admin.click('#refresh');await loaded();
  await admin.click(first+' .buttons button:first-child');
  await admin.waitForSelector(first,{hidden:true});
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
  await creator.bringToFront();
  const second=await submit('Another camera');
  await admin.bringToFront();
  await admin.click('#refresh');await loaded();
  await admin.click(first+' .buttons button:first-child');
  await admin.waitForSelector(first,{hidden:true});
  for(const kind of ['downloads','adds']){
    const result=await Promise.all([1,2].map(()=>post({action:'activity',id,kind})));
    assert.equal(result.filter(item=>item.counted).length,1);
  }
  console.log('Opening approved camera');
  const gallery=await tab('/community/',390);
  await gallery.waitForSelector('#makers a');
  assert.equal(await gallery.$eval('#makers strong',e=>e.innerText),'Another camera');
  for(const key of ['popular','adds','downloads','name','new','popular']){
    await gallery.select('#sortTools select',key);
    assert.equal(await gallery.$eval('#makers strong',e=>e.innerText),['name','new'].includes(key)?'Another camera':'Review revised');
  }
  assert.equal(await gallery.$eval('#makers .counts',e=>e.innerText),'1 bag add · 1 download');
  await Promise.all([gallery.waitForNavigation(),gallery.click('#makers a')]);
  assert.equal(gallery.url(),origin+'/cameras/'+id+'/');
  await gallery.waitForSelector('#communityCamera h1');
  assert.equal(await gallery.$eval('a[href^="handmedown:"]',e=>e.href),'handmedown://camera/'+id);
  await gallery.waitForFunction(()=>document.querySelector('.pair canvas.proof')?.width>300);
  assert(await gallery.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  const click=gallery.waitForRequest(req=>req.postData()?.includes('"downloads"'));
  await gallery.$eval('a[download]',e=>{e.addEventListener('click',event=>event.preventDefault());e.click()});
  assert.deepEqual(JSON.parse((await click).postData()),{action:'activity',kind:'downloads',id});
  console.log('Reporting');
  await gallery.click('#communityCamera button');
  await gallery.waitForFunction(()=>document.body.innerText.includes('flagged for review'));
  await Promise.all([gallery.waitForNavigation(),gallery.click('.make')]);
  await gallery.waitForSelector('#handoff[open].fromLink');
  await gallery.click('#loadTransfer');
  assert.equal(await gallery.evaluate(()=>model.name),'Review revised');
  await gallery.evaluate(()=>document.getElementById('bagOpen').click());
  console.log('Loading gallery in editor');
  await gallery.click('#catalog');
  await gallery.waitForSelector('.galleryOrder select');
  await gallery.select('.galleryOrder select','popular');
  await gallery.waitForFunction(()=>document.querySelector('#shelf h3')?.innerText==='Review revised');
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
  await admin.click('#logout');
  assert(await admin.$eval('#desk',e=>e.hidden));
  assert.deepEqual(errors,[]);
  console.log('Passed private queue, revision, receipt, approval, gallery, app link, browser import, bag, report, removal and logout.');
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
