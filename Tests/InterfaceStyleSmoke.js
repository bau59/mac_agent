'use strict';
const fs=require('node:fs'), assert=require('node:assert/strict'), path=require('node:path');
const root=path.join(__dirname,'../MacAgent/Resources');
const html=fs.readFileSync(path.join(root,'app.html'),'utf8'), css=fs.readFileSync(path.join(root,'app.css'),'utf8'), js=fs.readFileSync(path.join(root,'app.js'),'utf8');
const ids=[...html.matchAll(/\bid="([^"]+)"/g)].map(x=>x[1]);
assert.equal(new Set(ids).size,ids.length,'duplicate DOM ids');
const pages=[...html.matchAll(/<button[^>]*\bdata-page="([^"]+)"/g)].map(x=>x[1]);
assert.equal(pages.length,13);
for(const page of pages)assert.ok(html.includes('id="'+page+'"'),'missing page '+page);
for(const id of ['autoNew','workflowSource','workflowImport','workflowAuthoringCopy','workflowRun','workflowStop','apiEnable','tunnelSetup','historyList','schedulerQueue'])assert.ok(ids.includes(id),'missing '+id);
for(const m of html.matchAll(/<label\b[^>]*\bfor="([^"]+)"/g))assert.ok(ids.includes(m[1]),'missing label target '+m[1]);
for(const id of [...js.matchAll(/\bbyId\('([^']+)'\)/g)].map(m=>m[1]))assert.ok(ids.includes(id),'missing JS element '+id);
for(const selector of ['input[type="checkbox"]:checked','select option','button:disabled','button:focus-visible','[hidden]','#workflows .wf-layout.has-inspector','prefers-reduced-motion','status-pill'])assert.ok(css.includes(selector),'missing '+selector);
assert.ok(!/https?:\/\/(?!www\.w3\.org)/.test(css),'external stylesheet resource');
assert.ok(html.includes("script-src 'self'")&&html.includes("connect-src 'none'"),'CSP changed');
console.log('Interface contract smoke passed: '+pages.length+' pages, '+ids.length+' DOM IDs');

// Regression coverage for labelled scheduling fields and aligned run controls.
assert.ok(html.includes('class="schedule-fields"'));
assert.ok(html.includes('class="toolbar run-controls"'));
assert.ok(html.includes('class="toolbar parallel-controls"'));
assert.ok(css.includes('#monitorIssue:not(:empty) { width: 100%; max-width: none;'));
assert.ok(css.includes('.run-controls > button { height: var(--control-h); }'));
