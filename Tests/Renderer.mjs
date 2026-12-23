import {existsSync} from 'node:fs'
if (!process.env.PLAYWRIGHT_BROWSERS_PATH && existsSync('.build/Browsers')) process.env.PLAYWRIGHT_BROWSERS_PATH=process.cwd()+'/.build/Browsers'
const {webkit,chromium}=await import('playwright')
import assert from 'node:assert/strict'
import fs from 'node:fs'
import {pathToFileURL} from 'node:url'
import path from 'node:path'
import os from 'node:os'
const cache=path.join(os.homedir(),'Library/Caches/ms-playwright')
const executable=(key,sub)=>fs.existsSync(cache)?fs.readdirSync(cache).filter(v=>v.startsWith(key+'-')).sort().map(v=>path.join(cache,v,sub)).filter(v=>fs.existsSync(v)).at(-1):undefined
const options={colors:{primary:'#b53724',ink:'#251815',bg:'#ffffff',border:'#e9e5e4',surface:'#fcfaf9'},size:17,leading:1.85,measure:760,compact:false,dark:false,remote:false,typeface:'system',breaks:false}
const value=[
  '# OctoMark 折页','','## 页面','',
  '中英文 **强调** 和 ~~修订~~，行内 $x^2$，脚注[^1]。[[速查|语法]] [站内](#页面)','',
  '- [x] 已完成','- [ ] 继续','','> [!NOTE]','> 保留结构','',
  '| 第一列 | 第二列 |','|---|---:|','| 编辑 | 阅读 |','',
  '```swift','let file = "写作"','```','',
  '$$','\\int_0^1 x^2 dx = \\frac13','$$','',
  '```mermaid','graph LR','  A[写作] --> B[阅读]','```','',
  '![文件](assets/book.png)','',
  '![远程](https://example.com/not-allowed.png)','',
  '<script>document.title="bad"</script> [不可执行](javascript:alert(1))','',
  '[^1]: 一条注释。','',
  ...Array.from({length:40},(_,i)=>'## 第 '+i+' 节\n\n'+'读一段书。'.repeat(22)+'\n')
].join('\n')
for(const isWebkit of [false,true]){
  let browser, timeout
  try{
    const executablePath=isWebkit?undefined:executable('chromium_headless_shell','chrome-headless-shell-mac-arm64/chrome-headless-shell')
    if(isWebkit && !existsSync(webkit.executablePath())) throw Error('测试需要先执行 npx playwright install webkit')
    browser=await (isWebkit?webkit:chromium).launch({headless:true,executablePath})
    console.log("browser", isWebkit?"WebKit":"Chrome", "started")
    timeout=setTimeout(()=>{console.error("rendering timed out");browser.close().finally(()=>process.exit(2))},35000)
    const page=await browser.newPage({viewport:{width:860,height:780}})
    const errors=[],requests=[]
    page.on('console',msg=>{if(msg.type()==='error')errors.push(msg.text().slice(0,160))})
    page.on('pageerror',err=>errors.push(err.message))
    page.on('request',req=>{if(/^https?:/.test(req.url()))requests.push(req.url())})
    await page.goto(pathToFileURL(path.resolve('Resources/Reader/index.html')).href)
    console.log("document loaded")
    await page.evaluate(({value,options})=>window.paperAPI.load(value,options,{line:0,progress:0,fraction:0},1),{value,options})
    console.log("parsed")
    await page.evaluate(async()=>{await document.fonts.ready;return true})
    const state=await page.evaluate(()=>{
      const count=s=>document.querySelectorAll(s).length
      const diag=document.querySelector('.diagram')?.innerHTML
      return {titles:count('h1'),check:count('li.task input:checked'),list:count('li.task'),code:count('.hljs-keyword'),refs:count('.footnotes li'),wiki:count('[data-wiki]'),math:count('.katex'),table:count('table td'),diagram:count('.diagram svg'),diag:diag?.slice(0,130),alert:count('.alert'),local:count('[data-path]'),blocked:count('.missing'),scripts:count('article script'),bad:count('a[href^="javascript:"]'),width:document.documentElement.scrollWidth}
    })
    console.log(isWebkit?'WebKit':'Chromium',state,errors.slice(0,4))
    for(const [k,v] of Object.entries({titles:1,check:1,list:2,refs:1,wiki:1,math:2,table:2,diagram:1,alert:1,local:1,blocked:1,scripts:0,bad:0,width:860}))assert.equal(state[k],v,k)
    assert.ok(state.code>0)
    assert.equal(await page.evaluate(()=>window.paperAPI.search('第一列',false,0)),'1 / 1')
    assert.equal(await page.evaluate(()=>window.paperAPI.search('不存在',false,0)),'0 / 0')
    const exported=await page.evaluate(()=>window.paperAPI.exportBody())
    assert.ok(!/data-task|<button|<script|data-line/.test(exported))
    const pos=await page.evaluate(()=>{window.paperAPI.move({line:90,progress:.5,fraction:0});return window.paperAPI.position()})
    assert.ok(Math.abs(pos.line-90)<=1,'按源文件行号定位 '+JSON.stringify(pos))
    await page.setViewportSize({width:325,height:500})
    assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth),325)
    await page.setViewportSize({width:680,height:1008})
    const report=await page.evaluate(()=>paperAPI.pageLayout(1008))
    assert.ok(report.pages.length > 2 && report.pages.length < 100)
    assert.ok(report.pages.every(([top,h],i,pages)=>h>0 && h<=1008 && top === (i ? pages[i-1][0]+pages[i-1][1] : 0)))
    assert.equal(report.pages.at(-1).reduce((a,b)=>a+b), report.total)
    const links=await page.evaluate(options=>{
      const input='[[路径/主题.md#同页标题]] [[#同页标题]] [[主题#Hello world|别名]]\n\n> - [ ] 引用任务\n\n- ```md\n  - [ ] 代码示例\n  ```\n\n$$\n- [ ] x\n$$'
      window.paperAPI.load(input,options,{line:0,progress:0,fraction:0},2)
      const saved=new DOMParser().parseFromString(window.paperAPI.exportBody(),'text/html')
      return {links:[...saved.querySelectorAll('a')].map(a=>decodeURIComponent(a.getAttribute('href'))),tasks:document.querySelectorAll('li.task input').length}
    },options)
    assert.deepEqual(links,{links:['路径/主题.md#同页标题','#同页标题','主题.md#hello-world'],tasks:1})
    assert.deepEqual(requests,[])
    assert.deepEqual(errors,[])
    clearTimeout(timeout)
    console.log('Typeset, local resources, scroll, search, width, script and export checks passed.')
  }finally{clearTimeout(timeout);await browser?.close()}
}
