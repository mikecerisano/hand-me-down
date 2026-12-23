// docs/APP-REVIEW.md against the app's source, so a renamed button or a changed
// number can't send a reviewer looking for something that isn't there. Only Node.
const test=require('node:test');
const assert=require('node:assert/strict');
const {readFileSync,readdirSync}=require('node:fs');
const {resolve}=require('node:path');
const root=resolve(__dirname,'..');
const read=file=>readFileSync(resolve(root,file),'utf8');
const doc=read('docs/APP-REVIEW.md');
const field=name=>{
  const found=doc.match(new RegExp('<!-- '+name+' -->\\n```text\\n([\\s\\S]*?)\\n```'));
  assert(found,'Missing '+name);
  return found[1];
};
const notes=field('notes'), description=field('description');
const folder=(dir,type)=>readdirSync(resolve(root,dir),{recursive:true}).filter(f=>f.endsWith(type)).map(f=>read(dir+'/'+f)).join('\n');
// Comments don't count as something a person can see.
const app=[folder('SnapshotDrawer','.swift'),folder('ControlsExtension','.swift'),
  folder('Workshop/Workshop-Simulator/Bridge/Web','.js'),read('Workshop/Workshop-Simulator/Bridge/Web/index.html')]
  .join('\n').replace(/^\s*\/\/.*$/gm,'');
const finds=read('SnapshotDrawer/Camera/Finds.swift'), catalog=read('SnapshotDrawer/Camera/CameraCatalog.swift');
const list=name=>finds.match(new RegExp('static let '+name+' = \\[([^\\]]+)\\]'))[1].match(/"[^"]+"/g).map(s=>s.slice(1,-1));
const each=+finds.match(/picturesEach = (\d+)/)[1];
const words=['none','one','two','three','four','five','six','seven','eight','nine','ten','eleven','twelve'];
const included=[...catalog.slice(0,catalog.indexOf('static let all')).matchAll(/name: "([^"]+)"/g)].map(m=>m[1]);

test('every field fits App Store Connect',()=>{
  for(const [name,most] of [['name',30],['subtitle',30],['promo',170],['description',4000],['notes',4000]])
    assert([...field(name)].length<=most,name+' is '+[...field(name)].length+' of '+most);
  assert(Buffer.byteLength(field('keywords'))<=100,'keywords');
});
test('every label in the notes is on a button or a screen',()=>{
  const labels=[...new Set([...notes.matchAll(/“([^”]+)”/g)].map(m=>m[1]))];
  assert(labels.length>10);
  for(const label of labels)assert(app.includes('"'+label+'"')||app.includes('>'+label+'<'),'The app has no “'+label+'”');
});
test('the cameras and the counts are the app’s own',()=>{
  const start=list('starting').length, later=list('hidden').length;
  assert.equal(start+later,included.length);
  for(const name of included)assert(description.includes(name),name);
  // Pixie, FunSnap and Popprint are named as the ones in hand on day one.
  const ids={'pink-compact':'Pixie P80',disposable:'FunSnap 27',instant:'Popprint'};
  assert.deepEqual(list('starting').map(id=>ids[id]),['Pixie P80','FunSnap 27','Popprint']);
  const said=text=>text.toLowerCase();
  assert(said(notes).includes(words[start]+' cameras are ready at the start'));
  assert(said(notes).includes(words[later]+' more turn up in the drawer, one for every '+each+' pictures'));
  assert(notes.includes('choose '+later*each+' photos'));
  assert(said(description).includes(words[later]+' more turn up'));
  assert(said(description).includes('all '+words[included.length]+' are free'));
});
test('the store text names no camera the store build leaves out',()=>{
  const extra=[...read('SnapshotDrawer/Camera/CameraPack.swift').matchAll(/camera\("([^"]+)"/g)].map(m=>m[1]);
  assert.equal(extra.length,10);
  for(const name of extra)for(const text of [notes,description,field('promo')])assert(!text.includes(name),name);
});
test('the system version is the one the project asks for',()=>{
  const ios=read('project.yml').match(/iOS: "(\d+)\.0"/)[1];
  assert(description.includes('Needs iOS '+ios+' or iPadOS '+ios));
  assert(read('Website/build.cjs').includes('iOS '+ios+' or later'));
});
