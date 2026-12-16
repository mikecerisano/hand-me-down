// Tap a slider's value for precise one-step changes and a neutral setting.
// Use the slider's existing events for rendering, format upgrades and Undo.
function fineControl(row,slider,display,title){
  const group=document.createElement("div");
  group.className="adjustment";
  row.before(group);
  group.append(row);
  const value=button(group,"",()=>expand(tray.hidden));
  value.className="amount";
  value.title="Fine tune "+title.toLowerCase();
  value.setAttribute("aria-controls","fine-"+slider.id);
  const tray=item("div",group,undefined,"fineSteps");
  tray.id="fine-"+slider.id;
  value.append(display);
  function expand(on){
    if(on){
      for(const other of document.querySelectorAll('.amount[aria-expanded="true"]')){
        other.setAttribute("aria-expanded","false");
        document.getElementById(other.getAttribute("aria-controls")).hidden=true
      }
    }
    tray.hidden=!on;
    value.setAttribute("aria-expanded",String(on));
    if(on)tray.scrollIntoView({block:"nearest"})
  }
  function change(next){
    const previous=slider.value;
    slider.value=next;
    if(previous===slider.value)return;
    slider.dispatchEvent(new Event("input",{bubbles:true}));
    slider.dispatchEvent(new Event("change",{bubbles:true}))
  }
  const normal=slider.id==="span"?55:0;
  const minus=button(tray,"−",()=>change(slider.valueAsNumber-1));
  minus.setAttribute("aria-label","Decrease "+title);
  const center=button(tray,"Reset to "+normal,()=>change(normal));
  const plus=button(tray,"+",()=>change(slider.valueAsNumber+1));
  plus.setAttribute("aria-label","Increase "+title);
  const close=()=>{expand(false);value.focus({preventScroll:true})};
  button(tray,"Done",close);
  group.onkeydown=e=>{if(e.key==="Escape"&&!tray.hidden){e.stopPropagation();close()}};
  expand(false);
  return ()=>{
    value.setAttribute("aria-label","Fine tune "+title+", "+slider.getAttribute("aria-valuetext"));
    minus.disabled=slider.value===slider.min;
    center.disabled=slider.valueAsNumber===normal;
    plus.disabled=slider.value===slider.max
  }
}
