// Use the actual browser renderer and its bundled sample, never a visitor's photo.
const puppeteer = require('puppeteer-core');
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
(async () => {
  const url = new URL(process.argv[2]);
  assert.equal(url.hostname,'127.0.0.1');
  const dest = path.resolve(process.argv[3], 'previews');
  fs.mkdirSync(dest,{recursive:true});
  const browser = await puppeteer.launch({executablePath:process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless:true});
  try {
    const page = await browser.newPage();
    page.on('pageerror', error => console.error(error.message));
    await page.goto(url.origin+'/workshop/');
    await page.waitForFunction('image && source && source.w > 0', {timeout:12000});
    await page.evaluate(()=>document.fonts.ready);
    for (const id of await page.evaluate(()=>approvedSamples.map(s=>s.id))) {
      const slug=id.slice(9);
      assert.match(slug,/^[a-z][a-z0-9-]+$/);
      const result = await page.evaluate(id=>{
        const p=Recipe.check(approvedSamples.find(s=>s.id===id).recipe);
        const camera=document.createElement('canvas'), print=document.createElement('canvas');
        camera.width=960;camera.height=632;
        develop(print,developSource(image,p.frame,720),p,false);
        Surface(camera,p,print);
        return [camera,print].map(c=>c.toDataURL('image/webp',.91));
      },id);
      for (const [i,encoded] of result.entries()) {
        assert.ok(encoded.startsWith('data:image/webp;base64,') && encoded.length>1000);
        fs.writeFileSync(path.join(dest,slug+(i?'-print':'')+'.webp'),Buffer.from(encoded.split(',')[1],'base64'));
      }
      console.log('Rendered',slug);
    }
  } finally { await browser.close(); }
})().catch(error=>{console.error(error);process.exitCode=1});
