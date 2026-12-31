// Tests the script in ../mac/DoubleSpace.swift with a page made of paper.
const fs=require('fs'),vm=require('vm');
const src=fs.readFileSync(__dirname+'/../mac/DoubleSpace.swift','utf8').split('#"""')[1].split('"""#')[0];
let ok=true; const t=(n,c)=>{ if(!c){ok=false;console.log('FAILED',n);} };
function page(el){ const l={},sent=[]; const doc={activeElement:el};
 const ctx={document:doc,window:{webkit:{messageHandlers:{jarvis:{postMessage:m=>sent.push(m.do)}}}},addEventListener:(k,f)=>l[k]=f,Event:class{constructor(t){this.type=t}},setTimeout:f=>f()};
 vm.runInNewContext(src,ctx);
 const ev=(k,time,o={})=>{const e={code:'Space',timeStamp:time,p:false,preventDefault(){this.p=true},stopImmediatePropagation(){},...o};l[k](e);return e};
 return {sent,ev,doc}; }
const field=(v,o={})=>({tagName:'TEXTAREA',value:v,events:0,dispatchEvent(){this.events++},...o});
let p=page({tagName:'BODY'}); p.ev('keydown',0);p.ev('keyup',50);let e=p.ev('keydown',300);t('opens',p.sent.join()==='wake,microphone'&&e.p);t('keyup swallowed',p.ev('keyup',350).p);
p.ev('keydown',400);t('a third press starts anew',p.sent.join()==='wake,microphone,wake');
p=page({tagName:'BODY'});p.ev('keydown',0);p.ev('keydown',400);t('too slow',p.sent.join()==='wake,wake');
p=page({tagName:'BODY'});p.ev('keydown',0);p.ev('keydown',100,{repeat:true});p.ev('keydown',200);t('held is not twice',!p.sent.includes('microphone'));
let f=field('');p=page(f);p.ev('keydown',0);f.value=' ';e=p.ev('keydown',200);t('empty field',p.sent.includes('microphone')&&e.p&&f.value===''&&f.events>0);
f=field('hello');p=page(f);p.ev('keydown',0);e=p.ev('keydown',200);t('writing',p.sent.length===0&&!e.p&&f.value==='hello');
p=page({tagName:'BUTTON'});p.ev('keydown',0);p.ev('keydown',100);t('button',p.sent.length===0);
p=page({tagName:'BODY'});p.ev('keydown',0);p.ev('keydown',50,{code:'KeyA'});p.ev('keydown',100);t('a key between',!p.sent.includes('microphone'));
p=page({tagName:'BODY'});p.ev('keydown',0,{altKey:true});p.ev('keydown',100,{altKey:true});t('with option',p.sent.length===0);
console.log(ok?'double space ok':'double space failed');process.exit(ok?0:1);
