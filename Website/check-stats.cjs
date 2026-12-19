// Loopback only. Use the local server's fake Blob store and throwaway password.
// Intercept Apple navigation in the browser. No real invitations or traffic.
const assert=require('node:assert/strict');
const puppeteer=require('puppeteer-core');
const origin='http://127.0.0.1:18746',endpoint=origin+'/api/community/';
const send=(body,headers={})=>fetch(endpoint,{method:'POST',headers:{'Content-Type':'application/json',Origin:origin,...headers},body:JSON.stringify(body)});
const stats=async()=>{
  const response=await send({action:'stats'},{Authorization:'Bearer local-review'});
  assert.equal(response.status,200);
  assert.match(response.headers.get('cache-control'),/no-store/);
  return response.json();
};
(async()=>{
  assert.equal((await send({action:'stats'})).status,401);
  assert.equal((await send({action:'stats'},{Authorization:'Bearer wrong'})).status,401);
  const hit={action:'website',event:'visit',page:'home'};
  for(const invalid of [{page:'/secret'},{url:'test'},{event:'installs'},{page:'admin'},{page:'privacy',event:'testflight'}])
    assert.equal((await send({...hit,...invalid})).status,400);
  assert.equal((await send(hit,{Origin:'https://example.org'})).status,403);
  assert.deepEqual((await stats()).site.rows,[]);
  const browser=await puppeteer.launch({executablePath:process.env.CHROME||'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',headless:true});
  try{
    const page=await browser.newPage();
    await page.setViewport({width:390,height:840,isMobile:true,hasTouch:true});
    page.setDefaultTimeout(9000);
    const errors=[],events=[],links=[];
    page.on('pageerror',e=>errors.push(e.message));
    await page.setRequestInterception(true);
    let fail=false,hold=false,release;
    const apple='https://testflight.apple.com/join/16udURQ9';
    page.on('request',req=>{
      if(req.url()===apple){links.push(req.url());return req.respond({status:204})}
      if(req.url()===endpoint&&req.postData()){
        const b=JSON.parse(req.postData());
        if(b.action==='website'){
          events.push({body:b,referrer:req.headers().referer,cookie:req.headers().cookie});
          if(fail)return req.abort();
        }
        if(b.action==='stats'&&hold){release=()=>req.continue();return}
      }
      return req.continue();
    });
    await page.evaluateOnNewDocument(()=>{
      if(location.origin!=='http://127.0.0.1:18746')return;
      Object.defineProperty(navigator,'webdriver',{value:false});
      if(location.search==='?gpc')Object.defineProperty(navigator,'globalPrivacyControl',{value:true});
      if(location.search==='?dnt')Object.defineProperty(navigator,'doNotTrack',{value:'1'});
      if(location.search==='?blocked')Object.defineProperty(window,'sessionStorage',{get(){throw Error('Blocked')}});
    });
    const waitForHit=()=>page.waitForResponse(r=>r.url()===endpoint&&r.request().postData()?.includes('"website"'));
    const visit=path=>Promise.all([waitForHit(),page.goto(origin+path)]);
    await page.goto(origin+'/?gpc');
    await page.goto(origin+'/?dnt');
    assert.equal(events.length,0);
    await visit('/?discard=private#private');
    assert.deepEqual(events[0].body,hit);
    await Promise.all([waitForHit(),page.click('.beta')]);
    assert.equal(events[1].body.event,'testflight');
    await visit('/community/');
    assert.equal(events[2].body.event,'view');
    await page.evaluate(()=>sessionStorage.setItem('handmedown.lastView',Date.now()-1800001));
    await visit('/workshop/#camera=private');
    assert.equal(events[3].body.event,'visit');
    await visit('/privacy/?blocked');
    assert.equal(events[4].body.event,'view');
    await visit('/support/');
    await page.focus('a[href^="https://testflight.apple.com/"]');
    await Promise.all([waitForHit(),page.keyboard.press('Enter')]);
    assert.equal(events[6].body.event,'testflight');
    fail=true;
    await Promise.all([page.waitForRequest(req=>req.url()===apple),page.keyboard.press('Enter')]);
    assert.equal(links.length,3);
    assert.equal(events.length,8);
    assert(events.every(e=>!e.referrer&&!e.cookie&&!JSON.stringify(e.body).includes('private')));
    assert.deepEqual(await page.cookies(),[]);
    fail=false;
    const summary=await stats();
    assert.equal(summary.site.rows.reduce((n,r)=>n+r.views,0),5);
    assert.equal(summary.site.rows.reduce((n,r)=>n+r.visits,0),2);
    assert.equal(summary.site.rows.reduce((n,r)=>n+r.clicks,0),2);
    assert(summary.site.rows.every(r=>Object.keys(r).sort().join()==='clicks,day,page,views,visits'));
    await Promise.all(Array.from({length:10},async()=>assert.equal((await send(hit)).status,200)));
    assert.equal((await stats()).site.rows.find(r=>r.page==='home').visits,11);
    for(const [path,group] of [['/workshop/','workshop'],['/collection/','collection'],['/collection/marquee-x/','collection'],['/community/','gallery'],['/cameras/rink-rat-98/','starter']]){
      await visit(path);
      const link='a[href="'+apple+'"]';
      await page.$eval(link,a=>a.removeAttribute('target'));
      await Promise.all([waitForHit(),page.click(link)]);
      assert.deepEqual(events.at(-1).body,{action:'website',event:'testflight',page:group});
    }
    const beforeAdmin=events.length;
    await page.goto(origin+'/admin/');
    await page.type('#secret','local-review');
    await page.click('#signin button');
    await page.waitForSelector('#activity',{visible:true});
    await page.click('#activity');
    await page.waitForSelector('#stats .statsSummary');
    assert.equal(events.length,beforeAdmin);
    assert.match(await page.$eval('#stats',el=>el.innerText),/first approved/);
    for(const width of [320,390,768,1200]){
      await page.setViewport({width,height:840,isMobile:true,hasTouch:true});
      await page.click('.statsHead button:nth-child(2)');
      assert.equal(await page.$$eval('.trafficPlot div',xs=>xs.length),30);
      await page.click('#stats summary');
      assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
      await page.click('.statsHead button:last-child');
      assert.equal(await page.$('.trafficPlot'),null);
    }
    hold=true;
    await Promise.all([page.waitForRequest(req=>req.postData()?.includes('"stats"')),page.click('#refresh')]);
    await page.click('#logout');
    await Promise.all([page.waitForResponse(r=>r.url()===endpoint),release()]);
    assert(await page.$eval('#stats',e=>e.hidden&&!e.children.length));
    assert.deepEqual(errors,[]);
    console.log('Website counts, invite clicks, rejected input, opt-outs, concurrent writes, private stats, layouts and sign-out passed.');
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
