const d = x => x;
const win = {key:'painting', x:0, y:0, w:200, h:200, titleHeight:28};
let ops = [], hits = [];
const p = {c:{text:1,link:2,control:3,white:4,selection:5,muted:6,border:7,panel:8},
  rect:(...x)=>ops.push(x), round:(...x)=>ops.push(x), shadow:(...x)=>ops.push(x),
  text:(...x)=>ops.push(x), hit:(...x)=>{const h={key:x[0]}; hits.push(h); return h},
  clip:(x,y,w,h,draw)=>draw()};
function must(ok, msg) { if (!ok) throw new Error(msg); }
function fire(key,kind='button',value='',fraction=0,text='') {
  return action(state,{key,kind,value,win:'frame',min:0,max:30},fraction,text);
}
win.key='frame'; customDraw(p,win,state); const old=JSON.stringify(ops);
fire('frame-margin','slider','',0.5); ops=[]; customDraw(p,win,state);
must(old!==JSON.stringify(ops) && state.demos.frameMargin===15,'frame preview');
fire('frame-reset'); must(state.demos.frameMargin===8,'frame reset');
fire('demo-popup-toggle'); fire('demo-popup-2'); must(state.demos.popupValue==='Third','popup');
fire('demo-completion','textarea','',0,'fu'); fire('demo-complete-function'); must(state.demos.completion==='function','completion');
const h={x:0,y:0,w:100,h:100,canvasDemo:'painting'};
win.key='painting'; ops=[]; canvasDraw(p,win,state); const count=ops.length;
canvasEvent(state,h,'down',20,20,1); canvasEvent(state,h,'move',80,80,1);
ops=[]; canvasDraw(p,win,state); must(ops.length>count,'painting pixels');
h.canvasDemo='multi-touch'; canvasEvent(state,h,'down',10,10,1); canvasEvent(state,h,'down',80,80,2);
must(Object.keys(state.canvasDemos.touches).length===2,'touch contacts');
canvasEvent(state,h,'up',10,10,1); must(Object.keys(state.canvasDemos.touches).length===1,'touch release');
h.canvasDemo='bezier-curve'; canvasEvent(state,h,'down',10,80,1); canvasEvent(state,h,'move',40,40,1);
must(state.canvasDemos.bezier[0].x===0.4,'bezier control');
h.canvasDemo='drag-and-drop'; canvasEvent(state,h,'down',10,12,1); canvasEvent(state,h,'up',10,78,1);
must(state.canvasDemos.order[2]==='First','drag reorder');
fire('canvas-band','slider','',0.8); must(state.canvasDemos.bandAmplitude===80,'band');
