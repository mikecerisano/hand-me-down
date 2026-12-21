// Run the editor's gestures with a letterboxed canvas and no browser.
const assert=require("node:assert/strict"),fs=require("node:fs"),vm=require("node:vm");
function element(width,height){
  const listeners={};
  return {style:{},classList:{toggle(){}},setAttribute(){},setPointerCapture(){},
    addEventListener(type,handler){listeners[type]=handler},
    emit(type,x,y,id=1){
      listeners[type]({type,clientX:x,clientY:y,pointerId:id,timeStamp:0,target:this,button:0})
    },
    getBoundingClientRect(){
      const s=Number(/scale\(([^)]+)\)/.exec(this.style.transform)?.[1]??1);
      return {left:0,top:0,width:width*s,height:height*s}
    }
  }
}
const print=element(400,300),photo=element(400,200),controls=[];
const env=vm.createContext({
  $:id=>({print,photo})[id]||element(200,200),
  ResizeObserver:class{observe(){}},window:{addEventListener(){}},
  button(view,label,click){const b={...element(44,44),click};controls.push(b);return b}
});
vm.runInContext(fs.readFileSync("Bridge/Web/inspection.js","utf8"),env);
// Fingers over a point 50px left of centre. Only the right finger moves.
print.emit("pointerdown",100,150);
print.emit("pointerdown",200,150,2);
print.emit("pointermove",300,150,2);
assert.equal(photo.style.transform,"translate3d(100px,0px,0) scale(2)");
print.emit("pointerup",300,150,2);
print.emit("pointermove",70,250);
assert.equal(photo.style.transform,"translate3d(70px,50px,0) scale(2)");
print.emit("pointercancel",70,250);
print.emit("pointermove",10,10);
assert.equal(photo.style.transform,"translate3d(70px,50px,0) scale(2)");
controls[0].click();
assert.equal(photo.style.transform,"");
print.emit("pointerdown",199,148);
print.emit("pointerdown",201,148,2);
print.emit("pointermove",310,148,2);
assert.match(photo.style.transform,/scale\(8\)$/);
vm.runInContext("printZoom.reset()",env);
print.emit("pointermove",300,148,2);
assert.equal(photo.style.transform,"");
assert.equal(controls[0].textContent,"+");
console.log("Print pinch, pan, limits, cancellation and reset passed");
