// Only a maintainer-owned list of reviewed hashes is eligible. Incoming files
// outside that list never become catalogue entries, even if they validate.
const fs=require("node:fs"),path=require("node:path"),crypto=require("node:crypto");
const Recipe=require("./Web/recipe.js");
const sha=data=>crypto.createHash("sha256").update(data).digest("hex");
function catalog(root){
 const manifest=JSON.parse(fs.readFileSync(path.join(root,"approved.json"),"utf8"));
 const ids=new Set(),digests=new Set();
 if(!Array.isArray(manifest))throw Error("Expected an approval list");
 return manifest.map(item=>{
   if(!item||Object.keys(item).sort().join(",")!=="id,revision,sha256"||
      typeof item.id!=="string"||!/^workshop\.[a-z][a-z0-9-]{1,55}$/.test(item.id)||
      !Number.isSafeInteger(item.revision)||item.revision<1||ids.has(item.id))throw Error("Invalid or duplicate approval");
   ids.add(item.id);
   const file=path.join(root,item.id.slice(9)+".json");
   const info=fs.lstatSync(file);
   if(!info.isFile()||info.size>8192)throw Error("Recipe must be a small local file");
   const data=fs.readFileSync(file);
   if(sha(data)!==item.sha256)throw Error("Review the changed file again");
   const recipe=Recipe.check(JSON.parse(data));
   if(recipe.format.endsWith("-2"))throw Error("Upgrade this recipe first");
   const digest=sha(JSON.stringify(recipe));
   if(digests.has(digest))throw Error("Duplicate recipe");
   digests.add(digest);
   return {id:item.id,revision:item.revision,recipe};
 })
}
if(require.main===module){
 const rows=catalog(path.join(__dirname,"examples"));
 // Store text as data even though the offline page embeds this file in a script.
 fs.writeFileSync(path.join(__dirname,"Web/catalog.js"),"const approvedSamples="+JSON.stringify(rows).replace(/</g,"\\u003c")+";\n");
 console.log(rows.length,"reviewed examples");
}
module.exports={catalog,sha};
