import {cases} from './ReadingCases.mjs'
import path from 'node:path'
import {pathToFileURL} from 'node:url'
import assert from 'node:assert/strict'
import {engines,options} from './Browser.mjs'

const failures=[]
for(const engine of engines){
  const browser=await engine.launch()
  try{
    const page=await browser.newPage()
    page.on('pageerror',e=>failures.push(e.message))
    await page.addInitScript(()=>{
      let revision=0,seq=0
      window.webkit={messageHandlers:{documentEvent:{postMessage(event){
        if(event.type==='readToolbar')window.toolbar=event.rect
        if(event.type==='writing')window.writing=event
        if(event.type==='readUnsupported')window.declined++
        if(event.type!=='readEdit')return
        const {location,old,value,caret}=event
        if(event.sequence!==++seq || event.version!==revision)throw Error('消息顺序有误')
        if(source.slice(location,location+old.length)!==old)throw Error('原文不匹配')
        source=source.slice(0,location)+value+source.slice(location+old.length)
        if(caret<0 || caret>source.length)throw Error('光标越界')
        events.push(event)
      }}}}
      window.loadCase=(text,settings)=>{
        window.source=text
        window.events=[]
        window.declined=0
        seq=0
        paperAPI.load(text,settings,{line:0,progress:0,fraction:0},++revision)
      }
      window.selectText=(index,[a,b])=>{
        const span=document.querySelectorAll('[contenteditable=true]')[index]
        if(!span)throw Error('缺少可编辑片段 '+index+' '+document.querySelector('#paper').innerHTML.slice(0,200))
        span.focus()
        const range=document.createRange()
        range.selectNodeContents(span)
        const walker=document.createTreeWalker(span,NodeFilter.SHOW_TEXT)
        let pos=0,found=false
        while(walker.nextNode()){
          const node=walker.currentNode
          if(!found && pos+node.length>=a){range.setStart(node,a-pos);found=true}
          if(pos+node.length>=b){range.setEnd(node,b-pos);break}
          pos+=node.length
        }
        if(b>span.textContent.length)throw Error('选区越界')
        getSelection().removeAllRanges()
        getSelection().addRange(range)
      }
      window.state=()=>{
        const all=sel=>[...document.querySelectorAll(sel)].map(x=>x.textContent)
        return {visible:all('[contenteditable=true]').join('/'),bold:all('[contenteditable=true] strong').join(''),source}
      }
    })
    await page.goto(pathToFileURL(path.resolve('Resources/Reader/index.html')).href)
    const load=async(source,extra={})=>page.evaluate(([source,opts])=>loadCase(source,opts),[source,{...options,editable:true,...extra}])
    const choose=async(index,at)=>page.evaluate(([i,a])=>selectText(i,a),[index,at])
    const inspect=async()=>page.evaluate(()=>state())
    async function step(action){
      if(typeof action==='string')return page.keyboard.insertText(action)
      if(action.key)return page.keyboard.press(action.key)
      await page.evaluate(action=>{
        const el=document.activeElement
        if('paste' in action){
          const data=new DataTransfer()
          data.setData('text/plain',action.paste)
          const event=new Event('paste',{bubbles:true,cancelable:true})
          Object.defineProperty(event,'clipboardData',{value:data})
          el.dispatchEvent(event)
        }else if('ime' in action){
          const count=events.length
          const saved=el.innerHTML
          el.dispatchEvent(new CompositionEvent('compositionstart',{bubbles:true}))
          const range=getSelection().getRangeAt(0)
          range.deleteContents()
          const node=document.createTextNode('zhong')
          range.insertNode(node)
          el.dispatchEvent(new InputEvent('input',{bubbles:true,isComposing:true,inputType:'insertCompositionText'}))
          if(events.length!==count)throw Error('组字中提前写入')
          if(action.ime)node.data=action.ime
          else el.innerHTML=saved
          el.dispatchEvent(new CompositionEvent('compositionend',{bubbles:true,data:action.ime}))
          if(events.length!==count+(action.ime?1:0))throw Error('确认次数不符')
        }
      },action)
    }
    await load('# 夜读\n\n正文',{dark:true,colors:{...options.colors,bg:'#201e1e',ink:'#f5f2f2'}})
    assert.deepEqual(await page.evaluate(()=>[
      getComputedStyle(document.documentElement).backgroundColor,
      getComputedStyle(document.querySelector('h1')).color,
      getComputedStyle(document.querySelector('p')).color
    ]),['rgb(32, 30, 30)','rgb(245, 242, 242)','rgb(245, 242, 242)'])
    let passed=0
    for(const [i,c] of cases.entries()){
      try{
        await load(c.source)
        if(c.source==='**A****B**')assert.equal((await inspect()).bold,'AB')
        await choose(c.index,c.at)
        const initial=await page.evaluate(()=>document.activeElement.textContent)
        if('initial' in c)assert.equal(initial,c.initial)
        c.initial=initial
        for(const action of c.steps){
          await step(action)
          const current=await inspect()
          if(!c.visible.includes('*') && current.visible.includes('*'))throw Error('输入过程中出现星号')
          if(c.name==='粗体中间逐字输入')assert.equal(current.bold,current.visible)
        }
        const current=await inspect()
        assert.equal(await page.evaluate(()=>window.declined),0)
        assert.equal(current.source,c.expected,'原文')
        assert.equal(current.visible.replace(/\n+/g,'/'),c.visible,'编辑时显示')
        await load(current.source)
        const again=await inspect()
        assert.equal(again.visible.replace(/\n+/g,'/'),c.visible,'重排显示')
        assert.equal(again.bold,c.bold,'重排粗体')
        passed++
      }catch(error){
        failures.push(engine.name+' '+(i+1)+' '+c.name+' '+error.message.slice(0,230))
      }
    }
    console.log(engine.name,passed+'/'+cases.length)
    const hard={key:'Enter'},soft={key:'Shift+Enter'},erase={key:'Backspace'}
    const ready=async(text,at)=>{
      await load(text);await choose(0,[at,at])
    }
    const grid=cell=>'| 左 | 右 |\n|---|---|\n| '+cell+' | 不变 |'
    for(const key of ['Enter','Shift+Enter']){
      await load(grid('**甲乙**'))
      await choose(2,[1,1])
      await step({key})
      await step('新')
      assert.equal((await inspect()).source,grid('**甲**<br>新**乙**'))
      assert.equal(await page.locator('td').first().innerText(),'甲\n新乙')
      assert.equal(await page.locator('tbody tr').count(),1)
      await load(grid('甲<BR />乙'))
      await choose(2,[2,2])
      await step({ime:'中'})
      assert.equal((await inspect()).source,grid('甲<BR />中乙'))
      await step(erase)
      await step(erase)
      assert.equal((await inspect()).source,grid('甲乙'))
    }
    await load(grid('甲'))
    await choose(2,[1,1])
    await step({paste:'\r\n乙|丙\r\n\r丁'})
    assert.equal((await inspect()).source,grid('甲<br>乙\\|丙<br><br>丁'))
    assert.equal(await page.locator('td').first().innerText(),'甲\n乙|丙\n\n丁')
    await load((await inspect()).source)
    await choose(3,[2,2])
    await step('。')
    assert.equal((await inspect()).source,grid('甲<br>乙\\|丙<br><br>丁').replace('不变','不变。'))
    console.log(engine.name,'通过表格换行、格式、组字、退格和粘贴检查')
    const shortcuts=[
      ...Array.from({length:6},(_,i)=>['#'.repeat(i+1)+' ','h'+(i+1)]),
      ['- ','ul li'],['+ ','ul li'],['* ','ul li'],['1. ','ol li'],['2) ','ol li'],
      ['- [ ] ','li.task'],['- [x] ','li.task.done'],['> ','blockquote p']
    ]
    for(const [prefix,tag] of shortcuts){
      await ready('',0)
      await page.keyboard.type(prefix)
      assert.equal(await page.locator('#paper '+tag).count(),1,prefix+' 应立即排版')
      assert.ok(await page.evaluate(()=>document.activeElement.isContentEditable),prefix+' 光标')
      await step({ime:'不改'})
      if(tag.startsWith('h'))assert.equal(await page.locator('#paper '+tag).textContent(),'不改')
      assert.equal((await inspect()).source,prefix+'不改',prefix)
      await step(hard)
      await step('后文')
      assert.ok((await inspect()).source.endsWith('后文'),prefix+' 后续输入')
    }
    await ready('前文',2)
    await step(hard);await step(hard)
    await step('## 不改')
    assert.equal((await inspect()).source,'前文\n\n\n\n## 不改')
    await step(hard);await step('后文')
    assert.equal((await inspect()).source,'前文\n\n\n\n## 不改\n\n后文')
    for(const [input,tag,text] of [
      ['**甲**','strong','甲'],['__甲__','strong','甲'],['*甲*','em','甲'],['_甲_','em','甲'],
      ['~~甲~~','s','甲'],['==甲==','mark','甲'],['`foo`','code','foo'],['[甲](./test.md)','a','甲'],
      ['**甲****乙**','strong','甲乙'],['***甲***','em strong','甲']
    ]){
      await ready('',0)
      for(const ch of input)await step(ch)
      assert.equal(await page.locator('#paper '+tag).first().textContent({timeout:1200}),text,input)
      await step('后文')
      const expected=input==='**甲****乙**'?'**甲乙**':input.replaceAll('_','*')
      assert.equal((await inspect()).source,expected+'后文',input)
      assert.equal(await page.locator('#paper').textContent().then(s=>s.trim()),text+'后文',input)
    }
    for(const input of ['**甲** **乙**','甲 **乙** 丙','**甲**，**乙**','**甲** *乙*','**甲** + `b`']){
      await ready('',0)
      for(const ch of input)await step(ch)
      assert.equal((await inspect()).source,input,input)
      assert.equal(await page.locator('#paper').textContent().then(s=>s.trim()),input.replaceAll('*','').replaceAll('`',''),input)
    }
    await ready('前文[链接](./a.md)后文',0)
    await page.keyboard.type('## ')
    assert.equal((await inspect()).source,'## 前文[链接](./a.md)后文')
    assert.equal(await page.locator('#paper h2 a').textContent({timeout:1500}),'链接')
    await ready('甲**乙**丙',0)
    for(const [bounds,sourceRange] of [[[1,2],[3,1]],[[2,3],[6,1]]]){
      await choose(0,bounds)
      await page.waitForFunction(([start,n])=>writing?.caret===start && writing?.length===n,sourceRange,{timeout:1500})
    }
    for(const literal of ['C#','#普通','####### 普通','正文 ## 文本','\\#\\# 不改','\\*字\\*']){
      await ready('',0)
      for(const ch of literal)await step(ch)
      assert.equal((await inspect()).source,literal,literal)
      assert.equal(await page.locator('#paper > p').count(),1,literal)
      assert.equal((await inspect()).visible,literal.replaceAll('\\',''),literal)
    }
    for(const payload of ['## 标题','- [x] 事项','**加粗**','## 标题\n\n正文\n\n> 引用']){
      await ready('',0)
      await step({paste:payload})
      assert.equal((await inspect()).source,payload)
      assert.ok(await page.locator('#paper h2,strong,li.task').count()>0,payload)
      await step('续')
      assert.equal((await inspect()).source,payload+'续',payload)
    }
    await ready('',0)
    await page.keyboard.type('```swift')
    await step(hard)
    await step('## 代码 **原样**')
    assert.equal((await inspect()).source,'```swift\n## 代码 **原样**\n```')
    await ready('',0)
    await page.keyboard.type('---')
    await step(hard);await step('正文')
    assert.equal((await inspect()).source,'---\n\n正文')
    assert.equal(await page.locator('#paper hr').count(),1)
    console.log(engine.name,'通过 Markdown 输入、中文确认、粘贴、行内语法、代码围栏、分隔线和转义检查')
    for(const [key,gap] of [[hard,'\n\n'],[soft,'  \n']]){
      await ready('你好。',3)
      await step(key)
      assert.equal((await inspect()).source,'你好。'+gap)
      assert.deepEqual(await page.evaluate(()=>[
        document.querySelectorAll('#paper > p').length,
        document.activeElement.closest('p')===document.querySelector('#paper > p:last-child'),
        document.activeElement.textContent
      ]),[key===hard?2:1,true,''])
      await step('甲')
      assert.equal((await inspect()).source,'你好。'+gap+'甲')
      await step(erase)
      assert.equal((await inspect()).source,'你好。'+gap)
      await step(erase)
      assert.equal((await inspect()).source,'你好。','一次删除完整换行 '+key.key)
      await step(erase)
      assert.equal((await inspect()).source,'你好','下一次退格正好删掉句号 '+key.key)
      await ready('**甲乙**',1)
      await step(key)
      assert.equal((await inspect()).source,'**甲**'+gap+'**乙**')
      await step(erase)
      assert.equal((await inspect()).source,'**甲乙**')
    }
    await load('你好。  \n甲')
    await choose(1,[1,1])
    for(const source of ['你好。  \n','你好。','你好']){
      await step(erase)
      assert.equal((await inspect()).source,source,'重开后逐次删除软换行和句号')
    }
    for(const [original,at,actions,source] of [
      ['第一段',0,[hard,'标题'],'\n\n标题第一段'],
      ['句号。',3,[soft,erase,erase],'句号'],
      ['句号。',3,[hard,hard,erase,erase,erase],'句号'],
      ['**你好。**',3,[soft,'甲',erase,erase,erase],'**你好**'],
      ['甲乙',1,[hard,'中'],'甲\n\n中乙'],
      ['# 标题',2,[hard,'正文'],'# 标题\n\n正文'],
      ['- 项目',2,[hard,'另一项'],'- 项目\n- 另一项'],
      ['3. 项目',2,[hard,'新项'],'3. 项目\n4. 新项'],
      ['- [x] 完成',2,[hard,'待办'],'- [x] 完成\n- [ ] 待办'],
      ['> 引用',2,[hard,'后段'],'> 引用\n>\n> 后段'],
      ['- 项目',2,[soft,'说明',hard,'新项'],'- 项目  \n  说明\n- 新项'],
      ['文字[链接](file.md)',1,[hard,'开头'],'文\n\n开头字[链接](file.md)'],
      ['甲**乙**丙',1,[hard,erase],'甲**乙**丙']
    ]){
      await ready(original,at)
      for(const action of actions)await step(action)
      assert.equal((await inspect()).source,source,JSON.stringify({original,at,actions}))
    }
    for(const [size,leading] of [[12,1.4],[17,1.85],[30,2.4]]){
      await load('甲乙丙。',{size,leading})
      const height=await page.locator('#paper p').evaluate(p=>p.offsetHeight)
      await choose(0,[2,2])
      await page.waitForSelector('.reading-caret:visible',{timeout:1500})
      const metrics=await page.evaluate(()=>{
        const rect=document.querySelector('.reading-caret').getBoundingClientRect()
        const selection=getSelection().getRangeAt(0).getBoundingClientRect()
        return {height:rect.height,center:rect.y+rect.height/2,mid:selection.y+selection.height/2}
      })
      assert.ok(Math.abs(metrics.height-size*1.06)<1)
      assert.ok(Math.abs(metrics.center-metrics.mid)<1)
      assert.equal(await page.locator('#paper p').evaluate(p=>p.offsetHeight),height)
      await choose(0,[1,3])
      await page.waitForSelector('.reading-caret',{state:'hidden',timeout:1500})
    }
    console.log(engine.name,'通过软硬回车、连续退格、列表与光标尺寸检查')

    // Reproduce the two empty paragraphs after a heading from the screen recording.
    const heading='## 从一篇文稿开始',tail='按 `⌘N` 新建文稿。'
    const sampleText=heading+'\n\n'+tail
    const blocks=()=>page.locator('#paper > :is(h2,p)').allTextContents()
    await ready(sampleText,heading.length-3)
    await step(hard);await step(hard)
    const two=heading+'\n'.repeat(6)+tail
    assert.equal((await inspect()).source,two)
    const positions=()=>page.locator('#paper > :is(h2,p)').evaluateAll(nodes=>nodes.map(el=>[el.offsetTop,el.offsetHeight]))
    const initial=await positions()
    await step({key:'Escape'})
    for(const editable of [true,false,true]){
      await load(two,{editable})
      assert.deepEqual(await blocks(),[heading.slice(3),'','',tail.replaceAll('`','')])
      assert.deepEqual(await positions(),initial,'重排、预览和重新编辑保留段落高度')
    }
    const exportBlank=await page.evaluate(()=>{
      const doc=new DOMParser().parseFromString(paperAPI.exportBody(),'text/html')
      return doc.querySelectorAll('p > br:only-child').length
    })
    assert.equal(exportBlank,2)
    const openBlank=async i=>page.locator('#paper > p').nth(i).click()
    await openBlank(1)
    await step({key:'ArrowUp'})
    const focused=()=>page.evaluate(()=>Array.from(document.querySelector('#paper').children).indexOf(document.activeElement.parentElement))
    assert.equal(await focused(),1)
    await step({key:'ArrowDown'})
    assert.equal(await focused(),2)
    await step({key:'ArrowUp'})
    await step({ime:'中间'})
    assert.equal((await inspect()).source,heading+'\n\n中间\n\n\n\n'+tail)
    await load(two)
    await openBlank(1)
    await step(erase)
    assert.equal((await inspect()).source,heading+'\n\n\n\n'+tail)
    await step(erase)
    assert.equal((await inspect()).source,sampleText)
    assert.equal(await focused(),0)
    await ready('**甲**\n\n**乙**',1)
    await step({key:'Delete'})
    assert.equal((await inspect()).source,'**甲乙**')
    for(const protectedText of ['甲[链接](file.md)\n\n乙','甲\n\n[链接](file.md)乙','甲\n\n```\n乙\n```']){
      await ready(protectedText,1)
      await step({key:'Delete'})
      assert.equal((await inspect()).source,protectedText,'删除不跨越链接或代码块')
    }
    await ready('甲\n\n\n\n乙',1)
    await step({key:'Delete'})
    assert.equal((await inspect()).source,'甲\n\n乙','向前删除只移除一个空段')
    await step({key:'Delete'})
    assert.equal((await inspect()).source,'甲乙')
    await step('字')
    assert.equal((await inspect()).source,'甲字乙')
    await load('题\n\n\n\n内容')
    await choose(2,[0,0]);await step(erase)
    assert.equal((await inspect()).source,'题\n\n内容')
    await step('新')
    assert.equal((await inspect()).source,'题\n\n新内容')
    for(const [source,expected] of [
      ['标题\n',['标题']],['甲\n\n乙',['甲','乙']],['甲\n\n\n\n乙',['甲','','乙']],
      ['\n\n开头',['','开头']],['末尾\n\n',['末尾','']],['末尾\n\n\n\n\n',['末尾','','']],
      ['\n\n\n\n',['','','']],['甲\n\n[ref]: /abc\n\n乙',['甲','乙']],
      ['甲\n\n```\n一\n\n\n\n二\n```\n\n乙',['甲','乙']]
    ]){
      await load(source)
      assert.deepEqual(await blocks(),expected,source)
    }
    await load('甲  \n')
    await choose(1,[0,0]);await step('乙')
    assert.equal((await inspect()).source,'甲  \n乙')
    await load('> 甲\n>\n> \n>\n> 乙')
    assert.deepEqual(await page.locator('blockquote p').allTextContents(),['甲','','乙'])
    await choose(1,[0,0]);await step('中')
    assert.equal((await inspect()).source,'> 甲\n>\n> 中\n>\n> 乙')
    console.log(engine.name,'通过空段重排、段首合并、键盘移动、引用、文首文尾和导出检查')
    const sample='围栏代码会按语言高亮。长公式、流程图和时序图可以参考 '
    const example='# 技术文档\n\n'+sample+'[[公式与图表]]。\n\n后续段落。'
    const selected=()=>page.evaluate(()=>getSelection().toString())
    for(const index of [1,2]){
      await load(example)
      await choose(index,[1,1])
      await page.keyboard.press('Meta+a')
      assert.equal(await selected(),sample+'公式与图表。')
      await page.keyboard.press('Meta+a')
      const all=await selected()
      assert.ok(all.includes('技术文档') && all.includes('公式与图表。') && all.endsWith('后续段落。'),all)
      await page.keyboard.press('Meta+a')
      assert.equal(await selected(),all)
      await page.keyboard.press('Escape')
      assert.equal(await selected(),'')
    }
    await load('前段\n\n甲**乙**  \n丙[链接](xx.md)丁。\n\n后段')
    await choose(2,[0,0])
    await page.keyboard.press('Meta+a')
    assert.equal(await selected(),'甲乙\n丙链接丁。')
    const last=page.locator('#paper p').last()
    await last.click()
    await page.keyboard.press('Meta+a')
    assert.equal(await selected(),'后段')
    await step('改写')
    assert.equal((await inspect()).source,'前段\n\n甲**乙**  \n丙[链接](xx.md)丁。\n\n改写')
    await page.keyboard.press('Meta+a')
    await page.keyboard.press('Meta+a')
    await page.waitForTimeout(150)
    assert.ok((await selected()).includes('前段'))
    await load(example)
    const beforeLink=await page.locator('p > span').first().boundingBox()
    const afterLink=await page.locator('p > span').nth(1).boundingBox()
    await page.mouse.move(beforeLink.x+1,beforeLink.y+beforeLink.height/2)
    await page.mouse.down()
    await page.mouse.move(afterLink.x+afterLink.width-1,afterLink.y+afterLink.height/2,{steps:16})
    await page.mouse.up()
    assert.equal(await selected(),sample+'公式与图表。','跨链接拖选')
    await page.keyboard.press('Meta+a')
    assert.equal(await selected(),sample+'公式与图表。','拖选后首次全选仍然选中当前段')
    await page.keyboard.press('Meta+a')
    assert.ok((await selected()).endsWith('后续段落。'))
    console.log(engine.name,'通过软换行、链接前后全选、全文选择与跨链接拖选检查')

    const fence='```',code=text=>fence+'js\n'+text+'\n'+fence
    for(const [source,at,actions,expected] of [
      [code('abc'),1,['**A**'],code('a**A**bc')],
      [code('// '),3,[{ime:'中文'}],code('// 中文')],
      [code('const x = 1'),11,[hard,'// 注释'],code('const x = 1\n// 注释')],
      [code(''),0,['你好'],code('你好')],
      [code('x'),1,[soft,{paste:'<b>字</b>'}],code('x\n<b>字</b>')],
      [code('  x'),3,[hard,'z'],code('  x\n  z')],
      [code('abc'),0,[{key:'Tab'},'a'],code('  aabc')],
      [code('  abc'),2,[{key:'Shift+Tab'}],code('abc')],
      [code('a'),1,[{paste:'\n'+fence+'\nb'}], '`'+code('a\n'+fence+'\nb')+'`'],
      ['~~~txt\n甲\n~~~',1,['乙'],'~~~txt\n甲乙\n~~~'],
      ['    abc',1,['X'],'    aXbc'],
      ['> ```js\n> abc\n> ```',3,[hard,'def'],'> ```js\n> abc\n> def\n> ```']
    ]){
      const tail='\n\n最后一段。'
      await ready(source+tail,at)
      for(const action of actions)await step(action)
      assert.equal((await inspect()).source,expected+tail,source)
      const body=await page.locator('pre code').textContent()
      await load(expected+tail)
      assert.equal(await page.locator('pre code').textContent(),body)
      assert.equal(await page.locator('pre b').count(),0)
      assert.equal(await page.locator('#paper p').last().innerText(),'最后一段。')
    }
    await load(code('\nabc\ndef'))
    await choose(0,[0,5])
    await step({key:'Tab'})
    assert.equal((await inspect()).source,code('  \n  abc\ndef'))
    await step({key:'Shift+Tab'})
    assert.equal((await inspect()).source,code('\nabc\ndef'))
    await load(code('let hello = "world"')+'\n\n后面的文字。')
    await choose(0,[2,2])
    await page.keyboard.press('Meta+a')
    assert.equal(await selected(),'let hello = "world"')
    await page.keyboard.press('Meta+a')
    assert.ok((await selected()).includes('后面的文字。'))
    await page.locator('.wrap').click()
    assert.equal(await page.locator('pre').evaluate(p=>p.classList.contains('wrapped')),true)
    await choose(0,[0,0])
    await step('// ')
    const wrappedSource=(await inspect()).source
    await load(wrappedSource)
    assert.equal(await page.locator('.wrap').getAttribute('aria-pressed'),'true')
    const exportCode=await page.evaluate(()=>paperAPI.exportBody())
    assert.doesNotMatch(exportCode,/data-write|contenteditable|code-actions|<button|role="textbox"/)
    assert.ok(exportCode.includes('let hello'))
    await load('- '+fence+'js\n  let nested = 1\n  '+fence+'\n\n  子段落')
    await choose(0,[0,0])
    await step({key:'Meta+a'})
    assert.equal(await selected(),'let nested = 1')
    const viewport=page.viewportSize()
    await page.setViewportSize({width:325,height:340})
    await ready(code('  abc'),5)
    await step(hard)
    await page.keyboard.type('print(greeting)')
    const long='  // '+'问候语'.repeat(30)
    await page.locator('.wrap').click()
    assert.ok(await page.locator('pre code').evaluate(el=>el===document.activeElement))
    await step(long)
    assert.equal((await inspect()).source,code('  abc\n  print(greeting)'+long))
    assert.ok(await page.locator('pre').evaluate(el=>el.scrollWidth<=el.clientWidth+1))
    await page.locator('.wrap').click()
    assert.ok(await page.locator('pre').evaluate(el=>el.scrollWidth>el.clientWidth+1))
    // The resize handler dismisses popovers. Finish the layout change before
    // creating a new selection in the following independent test.
    await page.setViewportSize(viewport)
    await page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(()=>done()))))
    console.log(engine.name,'通过代码编辑、缩进、围栏保护、自动换行与全选检查')
    const popup=page.locator('.reading-tools')
    await load('甲乙丙')
    await choose(0,[1,2])
    await page.waitForFunction(()=>window.toolbar?.width>0 && window.toolbar?.height>0)
    assert.deepEqual(await page.evaluate(()=>[writing.caret,writing.length]),[1,1])
    assert.equal(await popup.isVisible(),false)
    await page.evaluate(()=>paperAPI.format('**'))
    assert.equal((await inspect()).source,'甲**乙**丙')
    assert.equal(await selected(),'乙')
    await page.keyboard.press('Escape')
    assert.equal(await page.evaluate(()=>window.toolbar),null)
    assert.equal(await popup.isVisible(),false)
    for(const [query,content,expected] of [
      ['/h1','第一节','# 第一节'],['/h2','次节','## 次节'],
      ['/无序','事项','- 事项'],['/todo','新任务','- [ ] 新任务'],
      ['/quote','原话','> 原话'],['/code','x ** y',fence+'\nx ** y\n'+fence]
    ]){
      await ready('',0)
      await step(query)
      await popup.waitFor({state:'visible',timeout:1500})
      await step(hard)
      await step(content)
      assert.equal((await inspect()).source,expected,query)
    }
    await ready('甲',1)
    await step(hard)
    await step('/')
    await popup.waitFor({state:'visible',timeout:1500})
    await step({key:'ArrowDown'})
    await step(hard)
    await step('标题')
    assert.equal((await inspect()).source,'甲\n\n## 标题')
    await ready('',0)
    await step('/')
    await step({ime:'无序'})
    await popup.waitFor({state:'visible',timeout:1500})
    await step(hard)
    await step('甲')
    assert.equal((await inspect()).source,'- 甲')
    await ready('/code',5)
    await page.waitForTimeout(40)
    assert.equal(await popup.isVisible(),false)
    await ready('',0)
    await step({paste:'/code'})
    await page.waitForTimeout(40)
    assert.equal(await popup.isVisible(),false)
    await ready('目录',2)
    await step('/abc')
    assert.equal((await inspect()).source,'目录/abc')
    assert.equal(await popup.isVisible(),false)
    await ready(code(''),0)
    await step('/')
    assert.equal(await popup.isVisible(),false)
    await load('第一段\n\n甲**粗体**乙\n\n尾段')
    await page.locator('p').nth(1).hover()
    await page.locator('.block-handle').click({timeout:1800})
    await popup.locator('button[title=二级标题]').click({timeout:1800})
    assert.equal((await inspect()).source,'第一段\n\n## 甲**粗体**乙\n\n尾段')
    await choose(2,[1,1])
    await step('新')
    assert.equal((await inspect()).source,'第一段\n\n## 甲**粗体**乙\n\n尾新段')
    console.log(engine.name,'通过选区工具、段落转换、斜杠菜单和相邻段落定位检查')
    await load('甲**A**乙')
    await choose(0,[1,2])
    await page.evaluate(()=>paperAPI.format('~~'))
    assert.equal(await page.evaluate(()=>window.declined),1)
    assert.deepEqual(await inspect(),{source:'甲**A**乙',visible:'甲A乙',bold:'A'})
    await load('**A****B**')
    const rect=await page.locator('strong').boundingBox()
    await page.mouse.click(rect.x+rect.width-1,rect.y+rect.height/2)
    await page.keyboard.insertText('C')
    assert.equal((await inspect()).source,'**ABC**')
    await page.keyboard.press('Escape')
    assert.equal(await page.evaluate(()=>document.activeElement.isContentEditable),false)
    await load('前段\n\n**后段**')
    await choose(0,[2,2]);await step('新增')
    await choose(1,[2,2]);await step('。')
    assert.equal((await inspect()).source,'前段新增\n\n**后段。**')
    const html=await page.evaluate(()=>{paperAPI.search('前段',false,0);return paperAPI.exportBody()})
    assert.doesNotMatch(html,/data-write|contenteditable|search-hit|role="textbox"/)
    await load('分屏',{compact:true})
    assert.equal((await inspect()).visible,'')
    await load('导出',{editable:false})
    assert.equal((await inspect()).visible,'')
    console.log(engine.name,'通过跨段连续输入、导出清理、分屏与只读保护检查')
  }finally{await browser.close()}
}
if(failures.length){
  console.error(failures.join('\n'))
  process.exitCode=1
}else if(process.argv.includes('--report'))await import('./ReadingReport.mjs')
