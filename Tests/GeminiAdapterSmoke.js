'use strict';
const assert=require('node:assert/strict'),adapter=require('../MacAgent/Resources/gemini-adapter.js');
const mem=new Map();
global.sessionStorage={getItem:k=>mem.get(k)||null,setItem:(k,v)=>mem.set(k,v)};
const n=(attrs={},text='')=>({innerText:text,getAttribute:k=>attrs[k]??null,getClientRects:()=>[1]});
const mode=n({},'Авто'),editor=n(),toggle=n({'aria-label':'Отключить временный чат'}),stop=n({'aria-label':'Остановить ответ'});
const q=n({},'read file'),answer=n({},'FINAL');
let stopped=false,complete=true,turnID='new',turnExists=true,temp=true;
const turn={get id(){return turnID;},querySelector:s=>s==='user-query'?q:s.includes('markdown-main-panel')?answer:complete?n():null,querySelectorAll:s=>[q]};
global.location={href:'https://gemini.google.com/app?pli=1'};
global.document={querySelectorAll:s=>s==='button'?(stopped?[stop]:[]):s.includes('.ql-editor')?[editor]:s.includes('bard-mode-menu-button')?[mode]:s==='.conversation-container[id]'&&turnExists?[turn]:[],querySelector:s=>s==='chat-window.is-temporary-chat'&&temp?n():null};
const ctx={url:location.href,mode:'temporary'};
const reset=()=>{mem.clear();mem.set('macagent:gemini:turn:v1',JSON.stringify({start:ctx.url,mode:ctx.mode,path:'/app',count:0,pending:{path:'/app',prompt:'read file',before:['old'],count:0}}));};
reset();
assert.deepEqual(adapter({chat:ctx},'inspect'),{ready:true,busy:false,count:1,text:'FINAL'});
assert.equal(adapter({chat:ctx},'inspect').count,1);
reset();complete=false;assert.equal(adapter({chat:ctx},'inspect').ready,false);
complete=true;stopped=true;assert.equal(adapter({chat:ctx},'inspect').ready,false);
stopped=false;turnID='old';assert.equal(adapter({chat:ctx},'inspect').ready,false);
turnID='new';q.innerText='foreign';assert.equal(adapter({chat:ctx},'inspect').ready,false);
q.innerText='read file';temp=false;assert.equal(adapter({chat:ctx},'inspect').ready,false);
temp=true;global.location.href='https://example.com/';assert.equal(adapter({chat:ctx},'inspect').ready,false);
global.location.href=ctx.url;mem.clear();turnExists=false;document.querySelectorAll=s=>s==='button'?[toggle]:s.includes('.ql-editor')?[editor]:s.includes('bard-mode-menu-button')?[mode]:[];
assert.deepEqual(adapter({chat:ctx},'inspect'),{ready:true,busy:false,count:0,text:''});
// Exercise sequential accepted identities beyond the first two turns.
turnExists=true;complete=true;temp=true;stopped=false;
global.location.href='https://gemini.google.com/app/abcdef';
document.querySelectorAll=s=>s==='button'?[]:s.includes('.ql-editor')?[editor]:s.includes('bard-mode-menu-button')?[mode]:s==='.conversation-container[id]'?[turn]:[];
for(let i=1;i<=12;i++){
  const prior='turn-'+(i-1);turnID='turn-'+i;q.innerText='question '+i;answer.innerText='answer '+i;
  mem.set('macagent:gemini:turn:v1',JSON.stringify({start:ctx.url,mode:ctx.mode,path:'/app/abcdef',lastID:prior,count:i-1,pending:{path:'/app/abcdef',prompt:q.innerText,before:[prior],count:i-1}}));
  assert.deepEqual(adapter({chat:ctx},'inspect'),{ready:true,busy:false,count:i,text:answer.innerText});
  assert.equal(adapter({chat:ctx},'inspect').count,i);
}
console.log('PASS Gemini: exact accepted query, stable turn identity, incomplete/foreign/old response rejection, temporary scope, new chat and 12 consecutive responses');

global.location.href=ctx.url;mem.clear();turnExists=false;
document.querySelectorAll=s=>s==='button'?[toggle]:s.includes('.ql-editor')?[editor]:s.includes('bard-mode-menu-button')?[mode]:[];
let selected=false,blockDelete=false,deletes=0,inserts=0;
editor.focus=()=>{};
global.window={getSelection:()=>({removeAllRanges:()=>{selected=false},addRange:()=>{selected=true}})};
document.createRange=()=>({selectNodeContents:n=>assert.equal(n,editor)});
document.execCommand=(command,_,text)=>{
  if(command==='delete'){deletes++;assert.ok(selected);if(blockDelete)return false;editor.innerText='';return true;}
  assert.equal(command,'insertText');inserts++;editor.innerText+=text;return true;
};
editor.innerText='old draft';
assert.deepEqual(adapter({chat:ctx,prompt:'our prompt'},'prepare'),{prepared:true});
assert.equal(editor.innerText,'our prompt');assert.equal(deletes,1);assert.equal(inserts,1);
assert.deepEqual(adapter({chat:ctx,prompt:'our prompt'},'prepare'),{prepared:true});
assert.equal(deletes,1);assert.equal(inserts,1);
editor.innerText='another draft';blockDelete=true;
assert.throws(()=>adapter({chat:ctx,prompt:'our prompt'},'prepare'),/очистить/);
assert.equal(inserts,1);
console.log('PASS Gemini: replace old composer text; no duplicate insertion; failed clear does not send');
