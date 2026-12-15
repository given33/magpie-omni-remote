import assert from "node:assert/strict";
import { mkdir, writeFile } from "node:fs/promises";
import { resolve, join } from "node:path";
import { pathToFileURL } from "node:url";
import { startFixture } from "./browser-fixture.mjs";
const modulePath = process.env.T3M_PLAYWRIGHT_MODULE;
if (!modulePath) throw Error("Set T3M_PLAYWRIGHT_MODULE to an installed playwright-core module; no production dependency is needed.");
const { chromium } = await import(pathToFileURL(resolve(modulePath)).href);
const evidence = process.env.T3M_BROWSER_EVIDENCE;
if (evidence) await mkdir(evidence, { recursive: true });
const fixture = await startFixture(), browser = await chromium.launch({ headless: true });
const page = await browser.newPage({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
const errors = []; page.on("pageerror", error => errors.push(error.message));
const results = [], geometry = [];
const check = async (name, run) => { await run(); results.push(name); console.log("PASS " + name); };
try {
  await page.goto(fixture.url);
  await check("first paint once; viewport token preservation; native voice mount beside send", async () => {
    await page.waitForSelector("#t3m-voice-button");
    assert.equal(await page.evaluate(() => events.filter(e => e.type === "painted").length), 1);
    assert.match(await page.locator('meta[name="viewport"]').getAttribute("content"), /viewport-fit=cover/);
    assert.match(await page.locator('meta[name="viewport"]').getAttribute("content"), /interactive-widget=overlays-content/);
    assert.equal(await page.locator('#t3m-voice-button + button[type="submit"]').count(), 1);
    assert.equal(await page.locator('[data-chat-composer-speech]').isVisible(), false);
    assert.equal(await page.locator('.t3m-voice-meter span, .t3m-voice-meter i').count(), 25);
  });
  await check("compact two-row composer geometry: expanded main/draft/delegated and legacy collapsed send/stop", async () => {
    const measure = async (state, width) => {
      await page.waitForFunction(() => !!document.querySelector('#t3m-voice-button'));
      const value = await page.evaluate(() => {
        const form=document.querySelector('[data-chat-composer-form]'), surface=form.querySelector('[data-chat-composer-surface]');
        const rect = el => {const r=el.getBoundingClientRect();return {x:r.x,y:r.y,width:r.width,height:r.height,right:r.right,bottom:r.bottom,centerY:r.y+r.height/2}};
        const find = selector => {const el=form.querySelector(selector);return el && el.getBoundingClientRect().height ? rect(el) : null};
        const primary=form.querySelector('[data-t3m-composer-primary]');
        return {card:rect(surface),input:find('[data-chat-composer-transition-prompt]')??find('[data-chat-composer-body]'),
          attachment:find('[data-attachment]'),model:find('[data-model]'),permissions:find('[data-resting-block="mode"] button'),voice:find('#t3m-voice-button'),send:rect(primary),resting:find('[data-chat-composer-resting-controls]'),
          radius:getComputedStyle(primary).borderRadius,cardRadius:getComputedStyle(surface).borderRadius};
      });
      const tag=state+'-'+width;geometry.push({state,width,...value});console.log('GEOMETRY '+tag+' '+JSON.stringify(value));
      assert.ok(value.card.height>=70&&value.card.height<=104,tag+' height');
      assert.equal(value.cardRadius,'16px');assert.equal(value.radius,'50%');
      assert.deepEqual([value.send.width,value.send.height],[32,32]);
      assert.ok(value.input.width>=value.card.width-24,tag+' full-width input');
      const row=[value.attachment,value.model,value.permissions,value.voice,value.send].filter(Boolean);
      for(let i=1;i<row.length;i++)assert.ok(row[i-1].right<=row[i].x+.1,tag+' row order/overlap');
      assert.ok(Math.max(...row.map(r=>r.centerY))-Math.min(...row.map(r=>r.centerY))<=2,tag+' row centerY');
      assert.ok(value.send.y>=value.input.bottom-1,tag+' send below input');
      assert.ok(Math.abs(value.card.right-value.send.right-11)<=1,tag+' send right inset');
      if(value.resting)assert.ok(Math.abs(value.send.centerY-value.resting.centerY)<=2,tag+' resting centerY');
      assert.equal(value.send.x-value.voice.right,6,tag+' stable mic gap');
      if(evidence&&state==='collapsed-send'&&width===390)await page.screenshot({path:join(evidence,'composer-collapsed.png')});
      return value;
    };
    for(const width of [320,375,390,430]) {
      await page.setViewportSize({width,height:844});
      for(const state of ['main','draft','delegated','expanded-stop','collapsed-send','collapsed-stop']) {
        await page.evaluate(state=>{setComposer(state.startsWith('collapsed'),state.endsWith('stop'));document.querySelector('[data-chat-composer-overlay]').className=state==='draft'?'inset-0':'inset-x-0'},state);
        await measure(state,width);
      }
    }
    await page.setViewportSize({width:390,height:844});
    await page.evaluate(()=>{setComposer(true);document.querySelector('[data-chat-composer-overlay]').className='inset-x-0'});
    const collapsed=await measure('before-focus',390);
    await page.locator('[data-chat-composer-transition-prompt]').click();
    const expanded=await measure('after-focus',390);assert.equal(expanded.card.height,collapsed.card.height);
    assert.equal(expanded.send.x,collapsed.send.x);assert.equal(expanded.voice.x,collapsed.voice.x);
    await page.evaluate(()=>document.documentElement.classList.add('dark'));
    await measure('dark-expanded',390);
    assert.equal(await page.locator('[data-chat-composer-surface]').evaluate(el=>getComputedStyle(el).backgroundColor),'rgb(41, 41, 41)');
    if(evidence)await page.screenshot({path:join(evidence,'composer-dark.png')});
    await page.evaluate(()=>document.documentElement.classList.remove('dark'));
    if(evidence)await page.screenshot({path:join(evidence,'composer-light.png')});
    await page.evaluate(()=>document.querySelector('[data-chat-provider-model-picker-label]').textContent='Extremely long provider model name with additional suffixes');
    await measure('long-model-name',390);
    await page.evaluate(()=>document.querySelector('[contenteditable]').focus());
    await measure('focused-editor',390);
    await page.evaluate(()=>document.querySelector('[contenteditable]').blur());
    await measure('blurred-editor',390);
    await page.evaluate(()=>{document.querySelector('[contenteditable]').innerHTML='Line one<br>Line two<br>Line three'});
    assert.ok(await page.locator('[data-chat-composer-surface]').evaluate(el=>el.getBoundingClientRect().height)>104,'multiline grows naturally');
    await page.evaluate(()=>{setComposer(false);document.querySelector('[data-chat-composer-overlay]').className='inset-x-0'});
    await page.setViewportSize({width:1024,height:844});
    assert.equal(await page.locator('[data-chat-composer-body]').evaluate(el=>getComputedStyle(el).paddingTop),'14px','desktop host spacing preserved');
    await page.setViewportSize({width:390,height:844});
    await page.evaluate(()=>document.documentElement.removeAttribute('data-t3m-native-nav'));
    assert.equal(await page.locator('[data-chat-composer-body]').evaluate(el=>getComputedStyle(el).paddingTop),'14px','ordinary mobile browser spacing preserved');
    await page.evaluate(()=>document.documentElement.setAttribute('data-t3m-native-nav',''));
  });
  await check("all drawer exclusions keep it open; only direct navigation closes", async () => {
    for (const selector of ['[data-case="folder"] span','[data-case="running"]','[data-case="settled"]','[data-case="more"]','[data-case="expanded"]', ...["button","role","anchor","expanded","popup","menuitem"].map(x => `[data-nested="${x}"]`)]) {
      await page.evaluate(() => document.querySelector('.drawer').setAttribute('data-open', ''));
      await page.locator(selector).click();
      await page.evaluate(() => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))));
      assert.equal(await page.locator('.drawer').getAttribute('data-open'), '', selector);
    }
    await page.locator('[data-case="plain"] span').click();
    await page.waitForFunction(() => !document.querySelector('.drawer').hasAttribute('data-open'));
  });
  await check("Miqi frame values, search/footer spacing, trigger/title and dark/light surfaces", async () => {
    await page.locator('[data-sidebar-control] [data-sidebar="trigger"]').click();
    const measure = await page.evaluate(() => {
      const drawer = document.querySelector('.drawer'), rect = drawer.getBoundingClientRect(), css = getComputedStyle(drawer);
      const search = drawer.querySelector('input').getBoundingClientRect(), footer = drawer.querySelector('[data-slot="sidebar-footer"] button').getBoundingClientRect();
      const trigger = document.querySelector('[data-sidebar-control]').getBoundingClientRect(), title = document.querySelector('[data-title]').getBoundingClientRect();
      return { width: rect.width, top:rect['top'], bottom:844-rect.bottom, left:rect.left, radius:css.borderTopRightRadius, border:css.borderRightWidth, max:css.maxHeight, searchGap:search['top']-rect['top']-1, footerGap:rect.bottom-footer.bottom-1, overlap:trigger.right>title.left };
    });
    assert.deepEqual([measure['top'], measure.bottom, measure.left, measure.radius, measure.border, measure.max, measure.overlap], [10,10,10,'14px','1px','none',false]);
    assert.ok(Math.abs(measure.width - Math.min(390 * .82, 320)) < .02);
    assert.ok(measure.searchGap >= 8 && measure.searchGap <= 12, JSON.stringify(measure));
    assert.ok(measure.footerGap >= 8 && measure.footerGap <= 12, JSON.stringify(measure));
    assert.equal(await page.locator('[data-sidebar-topbar]').isVisible(), false);
    assert.equal(await page.locator('[data-sidebar-draft-kind="terminal"]').isVisible(), false);
    if (evidence) await page.screenshot({ path: join(evidence, 'drawer-light.png') });
    await page.evaluate(() => document.documentElement.classList.add('dark'));
    assert.equal(await page.locator('.drawer').evaluate(el => getComputedStyle(el).boxShadow), 'rgba(0, 0, 0, 0.3) 0px 8px 24px 0px');
    if (evidence) await page.screenshot({ path: join(evidence, 'drawer-dark.png') });
    await page.evaluate(() => {document.querySelector('.drawer').removeAttribute('data-open');document.documentElement.classList.remove('dark')});
  });
  await check("multiple mobile files preserve blob/data previews and same-origin POST uploads", async () => {
    await page.route("**/api/attachments/upload/fixture", route => {
      assert.equal(route.request().method(), "POST");
      assert.match(route.request().headers()["content-type"], /multipart\/form-data; boundary=/);
      assert.ok(route.request().postDataBuffer().includes(Buffer.from("fixture.txt")));
      return route.fulfill({status:200,contentType:"application/json",body:'{"ok":true}'});
    });
    await page.locator('input[type="file"]').setInputFiles([
      {name:"fixture.txt",mimeType:"text/plain",buffer:Buffer.from("mobile file fixture")},
      {name:"fixture.png",mimeType:"image/png",buffer:Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=","base64")},
    ]);
    const result = await page.evaluate(async () => {
      const input=document.querySelector('input[type="file"]');
      const form=new FormData();for(const file of input.files)form.append("files",file);
      const blob=URL.createObjectURL(input.files[1]);
      const data=await new Promise(resolve=>{const reader=new FileReader();reader.onload=()=>resolve(reader.result);reader.readAsDataURL(input.files[1])});
      const preview=async src=>{const image=new Image();image.src=src;await image.decode();return image.naturalWidth};
      try{return {multiple:input.multiple,count:input.files.length,blob:await preview(blob),data:await preview(data),status:(await fetch('/api/attachments/upload/fixture',{method:'POST',body:form})).status}}
      finally{URL.revokeObjectURL(blob)}
    });
    assert.deepEqual(result,{multiple:true,count:2,blob:1,data:1,status:200});
    await page.unroute("**/api/attachments/upload/fixture");
  });
  await check("floating subagent capsule follows every composer animation frame and Reduce Motion", async () => {
    const samples=await page.evaluate(async()=>{
      const composer=document.querySelector('[data-chat-composer-overlay]'),capsule=document.querySelector('[data-floating-subagents]');
      __T3_MOBILE_BRIDGE__.setKeyboard(0,0);composer.getBoundingClientRect();
      await new Promise(requestAnimationFrame);
      __T3_MOBILE_BRIDGE__.setKeyboard(240,250);
      const result=[];for(let i=0;i<22;i++){
        await new Promise(requestAnimationFrame);
        result.push([getComputedStyle(composer).transform,getComputedStyle(capsule).transform]);
      }
      return result;
    });
    for(const [composer,capsule] of samples)assert.equal(capsule,composer,'capsule drifted from composer');
    assert.ok(samples.some(([value])=>value!=='none'&&!value.endsWith('-240)')),'intermediate animation frame');
    assert.match(samples.at(-1)[0],/-240/);
    await page.emulateMedia({reducedMotion:'reduce'});
    assert.equal(await page.locator('[data-floating-subagents]').evaluate(el=>getComputedStyle(el).transitionDuration),'0s');
    await page.evaluate(()=>__T3_MOBILE_BRIDGE__.setKeyboard(0,0));
    await page.emulateMedia({reducedMotion:'no-preference'});
    await page.waitForTimeout(70); // Let the previous keyboard's delayed footer removal settle.
  });
  await check("GPU keyboard: stable layout, incremental near-end following, delayed pad removal, hero and clamps", async () => {
    const height = await page.locator('#root').evaluate(el => el.getBoundingClientRect().height);
    await page.evaluate(() => {const scroller=document.querySelector('.messages-timeline-scroll');scroller.scrollTop=scroller.scrollHeight;window.preTop=scroller.scrollTop;__T3_MOBILE_BRIDGE__.setKeyboard(300,100)});
    assert.equal(await page.locator('#root').evaluate(el => el.getBoundingClientRect().height), height);
    assert.equal(await page.evaluate(() => document.documentElement.style.getPropertyValue('--t3m-kb-lift')), '300px');
    assert.equal(await page.evaluate(() => document.querySelector('.messages-timeline-scroll').scrollTop - preTop), 300);
    await page.waitForTimeout(150);
    assert.match(await page.locator('[data-chat-composer-overlay]').evaluate(el => getComputedStyle(el).transform), /-300/);
    await page.evaluate(() => __T3_MOBILE_BRIDGE__.setKeyboard(0,100));
    assert.equal(await page.evaluate(() => document.documentElement.style.getPropertyValue('--t3m-kb-pad')), '300px');
    await page.waitForTimeout(200);
    assert.equal(await page.evaluate(() => document.documentElement.style.getPropertyValue('--t3m-kb-pad')), '0px');
    await page.evaluate(() => { document.querySelector('[data-chat-composer-overlay]').className='inset-0';__T3_MOBILE_BRIDGE__.setKeyboard(300,50); });
    const lift = await page.evaluate(() => parseFloat(document.documentElement.style.getPropertyValue('--t3m-kb-lift')));
    assert.ok(lift >= 135 && lift <= 300);
    await page.evaluate(() => __T3_MOBILE_BRIDGE__.setKeyboard(9999,9999));
    assert.equal(await page.evaluate(() => document.documentElement.style.getPropertyValue('--t3m-kb')), (844*.78)+'px');
    assert.equal(await page.evaluate(() => document.documentElement.style.getPropertyValue('--t3m-kb-dur')), '600ms');
    await page.emulateMedia({ reducedMotion: 'reduce' });
    await page.evaluate(() => __T3_MOBILE_BRIDGE__.setKeyboard(300,300));
    assert.equal(await page.evaluate(() => document.documentElement.style.getPropertyValue('--t3m-kb-dur')), '0ms');
    await page.emulateMedia({ reducedMotion: 'no-preference' });
    await page.evaluate(() => {__T3_MOBILE_BRIDGE__.setKeyboard(0,0);document.querySelector('[data-chat-composer-overlay]').className='inset-x-0'});
    await page.waitForTimeout(60);
    await page.evaluate(() => { const scroller=document.querySelector('.messages-timeline-scroll');scroller.scrollTop=20;__T3_MOBILE_BRIDGE__.setKeyboard(200,0) });
    assert.equal(await page.locator('.messages-timeline-scroll').evaluate(el=>el.scrollTop),20);
    await page.evaluate(() => __T3_MOBILE_BRIDGE__.setKeyboard(0,0));
    await page.waitForTimeout(60);
  });
  await check("native speech tap/hold/cancel/edit, unchanged payloads and final text draft insertion", async () => {
    const mic=page.locator('#t3m-voice-button');
    await mic.click();
    const start=await page.evaluate(() => events.filter(e=>e.type==='voice-start').at(-1));
    assert.deepEqual(Object.keys(start).sort(),['id','type','width','x','y'].sort());
    assert.equal(await mic.getAttribute('aria-pressed'),'true');
    await page.evaluate(id=>__T3_MOBILE_BRIDGE__.voiceEvent({id,status:'final',text:'Fixture dictation'}),start.id);
    await page.waitForFunction(()=>document.querySelector('[contenteditable]').textContent==='Fixture dictation');
    const box=await mic.boundingBox();await page.mouse.move(box.x+box.width/2,box.y+box.height/2);await page.mouse.down();await page.waitForTimeout(160);
    assert.equal(await page.locator('#t3m-voice-hud').isVisible(),true);
    const held=await page.evaluate(()=>events.filter(e=>e.type==='voice-start').at(-1));
    await page.evaluate(id=>{__T3_MOBILE_BRIDGE__.voiceEvent({id,status:'partial',text:'Partial transcript'});__T3_MOBILE_BRIDGE__.voiceEvent({id,status:'level',level:.8})},held.id);
    assert.equal(await page.locator('.t3m-voice-transcript').textContent(),'Partial transcript');
    if(evidence)await page.screenshot({path:join(evidence,'voice-hud.png')});
    const target=await page.locator('[data-target="cancel"]').boundingBox();await page.mouse.move(target.x+target.width/2,target.y+target.height/2);await page.mouse.up();
    assert.equal(await page.evaluate(()=>events.filter(e=>e.type==='voice-cancel').at(-1).id),held.id);
    await page.waitForTimeout(180);
    await page.mouse.move(box.x+16,box.y+16);await page.mouse.down();await page.waitForTimeout(160);
    const edit=await page.locator('[data-target="edit"]').boundingBox();await page.mouse.move(edit.x+edit.width/2,edit.y+edit.height/2);await page.mouse.up();
    const id=await page.evaluate(()=>events.filter(e=>e.type==='voice-stop').at(-1).id);
    await page.evaluate(id=>__T3_MOBILE_BRIDGE__.voiceEvent({id,status:'final',text:' Edited draft'}),id);
    await page.waitForFunction(()=>document.querySelector('[contenteditable]').textContent.includes('Edited draft'));
  });
  await check("React-style replacement remounts mic for hero/subagent composers; painted remains single", async () => {
    await page.evaluate(() => {const form=document.querySelector('[data-chat-composer-form]');const replacement=form.cloneNode(true);replacement.querySelector('#t3m-voice-button').remove();form.replaceWith(replacement)});
    await page.waitForSelector('#t3m-voice-button');
    assert.equal(await page.locator('#t3m-voice-button + button[type="submit"]').count(),1);
    assert.equal(await page.evaluate(()=>events.filter(e=>e.type==='painted').length),1);
  });
  await check("defensive layout-viewport deduction and zero layouts during keyboard transform animation", async () => {
    await page.locator('#t3m-voice-hud').waitFor({state:'hidden'});
    const cdp = await page.context().newCDPSession(page);
    await cdp.send('Performance.enable');
    const metrics = async () => (await cdp.send('Performance.getMetrics')).metrics.find(m=>m.name==='LayoutCount').value;
    await page.evaluate(() => {__T3_MOBILE_BRIDGE__.setKeyboard(200,250);document.querySelector('[data-chat-composer-overlay]').getBoundingClientRect()});
    const before=await metrics();
    await page.waitForTimeout(200);
    const layoutDelta=(await metrics())-before;
    assert.equal(layoutDelta,0,'Keyboard transform generated per-frame layout');
    console.log('KEYBOARD_CDP '+JSON.stringify({LayoutCount:layoutDelta,capsule:await page.locator('[data-floating-subagents]').evaluate(el=>getComputedStyle(el).transform)}));
    await page.evaluate(() => __T3_MOBILE_BRIDGE__.setKeyboard(0,0));
    await page.waitForTimeout(70);
    await page.evaluate(() => {window.fixtureHeightDescriptor=Object.getOwnPropertyDescriptor(window,'innerHeight');Object.defineProperty(window,'innerHeight',{value:744,configurable:true});__T3_MOBILE_BRIDGE__.setKeyboard(300,0)});
    assert.equal(await page.evaluate(()=>document.documentElement.style.getPropertyValue('--t3m-kb')),'200px');
    await page.evaluate(() => {Object.defineProperty(window,'innerHeight',window.fixtureHeightDescriptor);__T3_MOBILE_BRIDGE__.setKeyboard(0,0)});
    await cdp.detach();
  });
  await check("native tablet uses the same GPU keyboard contract", async () => {
    await page.setViewportSize({width:1024,height:844});
    await page.evaluate(()=>__T3_MOBILE_BRIDGE__.setKeyboard(240,0));
    assert.match(await page.locator('[data-chat-composer-overlay]').evaluate(el=>getComputedStyle(el).transform),/-240/);
    await page.evaluate(()=>__T3_MOBILE_BRIDGE__.setKeyboard(0,0));
    await page.setViewportSize({width:390,height:844});
  });
  await check("native-voice installation gate and first-paint five-second fallback", async () => {
    const fallback = await browser.newPage({viewport:{width:390,height:844}});
    try {
      await fallback.route('**/fixture',async route => {
        const response=await route.fetch();
        const html=(await response.text()).replace('data-t3m-native-nav','').replace('window.__T3_NATIVE_VOICE__=1','window.__T3_NATIVE_VOICE__=0').replace('data-slot="sidebar-wrapper"','data-slot="fixture-wrapper"');
        await route.fulfill({response,body:html});
      });
      await fallback.clock.install();
      await fallback.goto(fixture.url);
      assert.equal(await fallback.locator('#t3m-voice-button').count(),0);
      await fallback.evaluate(()=>__T3_MOBILE_BRIDGE__.setKeyboard(300,100));
      assert.equal(await fallback.locator('html').getAttribute('data-t3m-native-kb'),null);
      assert.equal(await fallback.evaluate(()=>events.filter(e=>e.type==='painted').length),0);
      await fallback.clock.fastForward(5100);
      assert.equal(await fallback.evaluate(()=>events.filter(e=>e.type==='painted').length),1);
      await fallback.clock.fastForward(5000);
      assert.equal(await fallback.evaluate(()=>events.filter(e=>e.type==='painted').length),1);
    } finally {await fallback.close()}
  });
  assert.deepEqual(errors,[]);
  if(evidence)await writeFile(join(evidence,'browser-results.json'),JSON.stringify({status:'passed',checks:results,geometry,pageErrors:errors},null,2));
  console.log(`Browser checks: ${results.length} passed; page errors: 0`);
} finally { await browser.close(); await fixture.close(); }
