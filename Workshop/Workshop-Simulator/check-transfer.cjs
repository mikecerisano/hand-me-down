// Check the captured bytes against both the simulator and desktop editor contracts.
const fs = require("node:fs");
const assert = require("node:assert/strict");
const local = require("./Bridge/Web/recipe.js");
const desktop = require("../Workshop-Desk-Pocket/Source/Web/recipe.js");
const dir = "Checks/Recovered";
fs.mkdirSync(dir,{recursive:true});
for(const run of ["phone-viewer","duo-viewer"]){
 const rows=JSON.parse(fs.readFileSync("Checks/"+run+".json"));
 for(const row of rows){
   const raw=Buffer.from(row.workshopData,"base64");
   const parsed=JSON.parse(raw);
   assert.deepEqual(local.check(parsed),parsed);
   assert.deepEqual(desktop.check(parsed),parsed);
   for(const k of ["latitude","longitude","caption","edits","originalFilename","capturedAt","id"]){
     assert(!Object.hasOwn(parsed,k));
     assert.throws(()=>local.check({...parsed,[k]:"extra"}));
   }
   const name="HandMeDown-Camera-"+row.cameraID.slice(9,17)+".json";
   fs.writeFileSync(dir+"/"+name,raw);
   console.log(name,parsed.name,"restored in both recipe validators",raw.length,"bytes")
 }
}
