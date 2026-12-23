const puppeteer = require('puppeteer-core');
const assert = require('node:assert/strict');
const url = new URL(process.argv[2]).origin;
const wait = ms => new Promise(resolve => setTimeout(resolve,ms));
(async () => {
  const browser = await puppeteer.launch({executablePath:process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',headless:true});
  try {
    const page = await browser.newPage();
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    page.on('response', r => { if (r.status()>=400) errors.push([r.url(),r.status()]); });
    page.on('console', m => { if(m.type()==='error') errors.push([m.text().slice(0,120),m.location().url]); });
    page.setDefaultTimeout(15000);
    async function visit(route) {
      await page.goto(url+route);
      await page.evaluate(()=>document.fonts.ready);
      assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth), route+' overflow');
    }
    for(const [width,height] of [[1360,880],[390,844],[320,650],[844,390],[1024,768]]) {
      await page.setViewport({width,height,hasTouch:width<1100,isMobile:width<1100});
      await page.emulateMediaFeatures([{name:'prefers-reduced-motion',value:width===1360?'no-preference':'reduce'}]);
      await visit('/');
      await page.waitForSelector('.duo.ready');
      if(width===1360){
        await wait(2800);
        assert.equal(await page.$eval('.duo',d=>d.ariaExpanded),'true');
        await page.focus('.duo');
        await page.keyboard.press('Enter');
        assert.equal(await page.$eval('.duo',d=>d.ariaExpanded),'false');
      } else {
        await page.tap('.duo');
        assert.equal(await page.$eval('.duo',d=>d.ariaExpanded),'true');
        await page.tap('.duo');
      }
      assert.equal(await page.$$eval('.gallery summary',xs=>xs.length),10);
      await page.focus('.gallery summary');
      await page.keyboard.press('Space');
      assert(await page.$eval('.gallery details',d=>d.open));
      await page.click('.allCameras a');
      await page.waitForSelector('.lineup');
      const guide=await page.$$eval('.lineup a',links=>links.map(a=>a.pathname));
      assert.equal(new Set(guide).size,20);
      for(const path of width===1360?guide:[guide[0]]){
        await visit(path);
        assert.equal(await page.$eval('link[rel=canonical]',e=>e.href),'https://handmedown.camera'+path);
        assert.equal(await page.$eval('.joinBeta',e=>e.href),require('./invitation.cjs'));
        assert(await page.evaluate(()=>[...document.querySelectorAll('article img')].every(i=>i.complete&&i.naturalWidth)));
      }
      await visit('/community/');
      assert.equal(await page.$('#starterShelf, .starters'),null);
      // Bookmarks and old handmedown:// links still resolve outside the gallery.
      const pocket=require('node:path').resolve(__dirname,'../Workshop/Workshop-Desk-Pocket/Source');
      const cameras=require(pocket+'/review.cjs').catalog(pocket+'/examples').map(row=>'/cameras/'+row.id.slice(9)+'/');
      assert.equal(cameras.length,8);
      for(const path of width===1360?cameras:[cameras[0]]) {
        await visit(path);
        const expected=await page.$eval('h1',el=>el.textContent);
        // The beta comes first, before the link that needs the app.
        assert(await page.$eval('.takeHome',el=>el.querySelector('a').matches('.joinBeta')));
        assert.equal(await page.$eval('.scan',el=>el.offsetWidth>0),width===1360);
        assert.equal(await page.$eval('.openCamera',el=>el.offsetWidth>0),width!==1360);
        if(width===1360&&path===cameras[0]){
          // Half a computer screen has no room for the code, and still can't follow the app link.
          await page.setViewport({width:800,height:880});
          assert.deepEqual(await page.$$eval('.scan,.openCamera,.onDesk',els=>els.filter(el=>el.offsetWidth).map(el=>el.className)),['onDesk']);
          await page.setViewport({width,height,hasTouch:false,isMobile:false});
        }
        const recipe=await page.$eval('a[download]',el=>el.href);
        const data=await (await fetch(recipe)).json();
        assert.equal(data.name,expected);
        await Promise.all([page.waitForNavigation(), page.click('.tryWorkshop')]);
        await page.waitForFunction(name=>typeof image!=='undefined'&&image&&source&&model.name===name,{},expected);
        assert.deepEqual(await page.evaluate(()=>JSON.parse(json())),data);
      }
      await page.click('#addBag');
      await page.click('#bagOpen');
      await page.waitForSelector('#shelf article');
      await page.click('#bagDone');
      if(await page.$eval('#files',e=>e.offsetWidth>0)) await page.click('#files');
      await page.click('#transfer');
      await page.evaluate(()=>Object.defineProperty(navigator,'clipboard',{value:{writeText:async text=>window.testLink=text}}));
      await page.click('#copyLink');
      const link=await page.evaluate(()=>window.testLink);
      assert(link.startsWith(url+'/workshop/#camera='));
      await page.click('#submitCamera');
      await page.waitForSelector('#decision[open]');
      assert(await page.$eval('#okChoice',el=>el.disabled));
      await page.click('#cancelChoice');
      await page.evaluate(()=>document.querySelector('#transfer').click());
      await page.click('#inbound');
      await page.$eval('#incoming',e=>{e.value='{"unexpected":true}';e.dispatchEvent(new Event('input'))});
      assert(await page.$eval('#loadTransfer',el=>el.hidden));
      await page.$eval('#incoming',e=>{e.value=JSON.stringify(approvedSamples[2].recipe);e.dispatchEvent(new Event('input'))});
      await page.click('#loadTransfer');
      assert.equal(await page.evaluate(()=>model.name),'Gumdrop');
      await visit('/support/');
      await visit('/privacy/');
      await visit('/workshop/'+new URL(link).hash);
      await page.waitForSelector('#handoff[open].fromLink');
      await page.click('#loadTransfer');
      assert.equal(await page.evaluate(()=>model.name),width===1360?'Night Shift':'Pier 88');
      console.log(width+' × '+height+' passed');
    }
    assert.deepEqual(errors,[]);
  } finally {await browser.close();}
})().catch(error=>{console.error(error);process.exitCode=1});
