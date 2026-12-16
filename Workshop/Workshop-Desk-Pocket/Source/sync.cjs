const fs=require("node:fs"),{specs}=require("./Web/layout.js");
const table=Object.entries(specs).map(([kind,values])=>'        "' + kind + '": (' + values.join(', ') + '),').join('\n');
const file="Swift/WorkshopRecipe.swift",text=fs.readFileSync(file,"utf8");
fs.writeFileSync(file,text.replace(/(\/\/ Begin dimensions\n)[\s\S]*?(\n        \/\/ End dimensions)/,"$1"+table+"$2"))
