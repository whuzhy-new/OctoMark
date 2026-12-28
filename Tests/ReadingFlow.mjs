// Exercise actual focus / hit testing and keyboard events. No scripted focus on
// an empty page. The bridge keeps a mirror of the exact Markdown and undo stops.
import assert from 'node:assert/strict'
import path from 'node:path'
import {pathToFileURL} from 'node:url'
import {engines,options} from './Browser.mjs'
import {tableFlow} from './TableFlow.mjs'

const failures=[]
for(const engine of engines){
  const browser=await engine.launch()
  try {
    const page=await browser.newPage({viewport:{width:920,height:656}})
    const key=k=>page.keyboard.press(k)
    const type=t=>page.keyboard.insertText(t)
    const click=(x,y)=>page.mouse.click(x,y)
    const source=()=>page.evaluate(()=>model.text)
    const current=()=>page.evaluate(()=>document.activeElement.textContent)
    const at=()=>page.evaluate(()=>model.selection?.caret)
    const markup=()=>page.evaluate(()=>paperAPI.exportBody())
    const has=async(sel,n=1)=>assert.equal(await page.locator('#paper '+sel).count(),n,sel)
    const load=(s='',settings={})=>page.evaluate(([source,opts])=>start(source,opts),[s,{...options,editable:true,...settings}])
    const eventCount=()=>page.evaluate(()=>model.events.length)
    const paste=t=>page.evaluate(text=>{
      const event=new Event('paste',{bubbles:true,cancelable:true})
      const clipboard=new DataTransfer()
      clipboard.setData('text/plain',text)
      Object.defineProperty(event,'clipboardData',{value:clipboard})
      document.activeElement.dispatchEvent(event)
    },t)
    const spot=async(sel,n=0,offset=0,end=offset)=>page.locator('#paper '+sel).nth(n).evaluate((el,[a,b])=>{
      const host=el.closest('[data-write]')??el.querySelector('[data-write]')
      host.focus()
      function point(n){
        const w=document.createTreeWalker(host,NodeFilter.SHOW_TEXT)
        while(w.nextNode()){
          if(n<=w.currentNode.length)return [w.currentNode,n]
          n-=w.currentNode.length
        }
        return [host,0]
      }
      getSelection().setBaseAndExtent(...point(a),...point(b))
    },[offset,end])
    const whole=()=>page.evaluate(()=>paperAPI.selectAll())
    const drag=async(from,to)=>{
      const [a,b]=await page.evaluate(([from,to])=>[from,to].map(([index,offset])=>{
        const span=document.querySelectorAll('[data-write]')[index]
        const w=document.createTreeWalker(span,NodeFilter.SHOW_TEXT)
        while(w.nextNode()){
          if(offset<=w.currentNode.length){
            const r=document.createRange()
            r.setStart(w.currentNode,offset);r.collapse(true)
            const rect=r.getBoundingClientRect()
            return {x:rect.left,y:rect.top+rect.height/2}
          }
          offset-=w.currentNode.length
        }
        throw Error('无效的拖动位置')
      }),[from,to])
      await page.mouse.move(a.x,a.y)
      await page.mouse.down()
      await page.mouse.move(b.x,b.y,{steps:8})
      await page.mouse.up()
    }
    const check=async(name,fn)=>{
      if(process.argv[2] && !new RegExp(process.argv[2]).test(name))return
      try{await fn();console.log(engine.name,'✓',name)}
      catch(e){
        const note=await page.evaluate(()=>[model.text.slice(0,120),document.activeElement.outerHTML.slice(0,125)])
        const detail=engine.name+' '+name+' '+e.stack.slice(0,440)+' '+JSON.stringify(note)
        console.error(detail);failures.push(detail)
      }
    }
    page.setDefaultTimeout(3500)
    page.setDefaultNavigationTimeout(30000)
    page.on('pageerror',e=>failures.push(engine.name+' '+e.message))
    await page.addInitScript(()=>{
      window.model={}
      window.start=(text,opts)=>{
        window.model={text,opts,events:[],rev:(model.rev??0)+1,seq:0,history:[],redo:[]}
        paperAPI.load(text,opts,{line:0,fraction:0,progress:0},model.rev)
      }
      window.webkit={messageHandlers:{documentEvent:{postMessage(e){
        const m=model
        if(e.type==='writing')m.selection=e
        if(e.type==='copyCells')m.clipboard=e.value
        if(e.type==='readEdit'){
          const {location:pos,old,value,caret,literal}=e
          if(e.version!==m.rev || e.sequence!==++m.seq || m.text.slice(pos,pos+old.length)!==old)
            throw Error('过期编辑或替换了错误的原文')
          m.events.push(e)
          m.history.push({text:m.text,at:e.previous})
          if(literal){
            const {location,length,value,caret}=literal
            m.history.push({text:m.text.slice(0,location)+value+m.text.slice(location+length),at:caret})
          }
          m.redo=[]
          m.text=m.text.slice(0,pos)+value+m.text.slice(pos+old.length)
          if(caret<0 || caret>m.text.length)throw Error('光标越界')
          m.caret=caret
        }
        if(e.type==='readHistory'){
          const f=e.redo?m.redo:m.history,b=e.redo?m.history:m.redo
          const step=f.pop()
          if(!step)return
          b.push({text:m.text,at:m.caret})
          m.text=step.text;m.caret=step.at;m.seq=0
          paperAPI.load(m.text,m.opts,{line:0,fraction:0,progress:0},++m.rev,m.caret)
        }
      }}}}
    })
    await page.goto(pathToFileURL(path.resolve('Resources/Reader/index.html')).href)
    await tableFlow({page,load,check,key,type,paste,source,eventCount,markup,drag})
    await check('空白页打开即写，点击任意空白，无虚假正文',async()=>{
      for(const point of [null,[450,340],[6,13],[895,626],[270,55]]){
        await load()
        assert.equal(await eventCount(),0)
        assert.equal(await page.locator('#paper').textContent(),'')
        assert.doesNotMatch(await markup(),/placeholder|data-write|输入正文|开始写作|data-draft/)
        if(point)await click(...point)
        assert.ok(await page.evaluate(()=>document.activeElement.isContentEditable))
        await type('开写🌱')
        await key('Enter')
        await type('第二段')
        assert.equal(await source(),'开写🌱\n\n第二段')
      }
      for(const s of ['   \n','\n\n','\t','\n']){
        await load(s);await click(811,493);await type('内容')
        assert.equal((await source()).trim(),'内容')
      }
    })
    await check('阅读空白页不抢查找框，分屏和导出只读',async()=>{
      for(const opts of [{focusEmpty:false},{compact:true},{editable:false}]){
        await load('',opts)
        assert.ok(!await page.evaluate(()=>document.activeElement.isContentEditable))
        if(!('focusEmpty' in opts)){
          await click(430,401);await type('不写入')
          assert.equal(await source(),'')
          await has('[contenteditable]',0)
        }
      }
    })
    await check('文末轻点只落光标，输入才产生一条编辑',async()=>{
      for(const s of ['原文','# 标题','- 列表','---','> 引用','[链接](note.md)','![图片](p.png)','~~~js\n1\n~~~','| 甲 | 乙 |\n| --- | --- |\n| X | Y |','正文\n']){
        await load(s)
        const before=await markup()
        await click(522,549)
        assert.equal(await eventCount(),0,s)
        assert.equal(await markup(),before)
        await key('Escape')
        assert.equal(await source(),s)
        await click(470,461);await type('续写')
        assert.equal(await source(),s.trimEnd()+'\n\n续写'+(s.endsWith('\n')?'\n':''),s)
        assert.equal(await eventCount(),1)
        await key('Meta+z');assert.equal(await source(),s)
      }
      await load('一\n\n')
      await click(266,460);await type('二')
      assert.equal(await source(),'一\n\n二')
    })
    await check('链接和行内代码两侧可放光标，保留原始路径',async()=>{
      for(const s of ['[资料](a(b).md)','\x60let a = 1\x60','**前文**和[资料](a.md)']){
        await load(s)
        const p=await page.locator('#paper p').first().boundingBox()
        await click(p.x+p.width-12,p.y+p.height/2)
        assert.equal(await eventCount(),0)
        await type('之后');assert.equal(await source(),s+'之后')
        if(s.startsWith('**'))continue
        await load(s);await click(p.x-12,p.y+p.height/2)
        assert.equal(await eventCount(),0)
        await type('之前');assert.equal(await source(),'之前'+s)
      }
    })
    await check('空单元格可写，Tab 进退和末格追加，单元格内换行',async()=>{
      const head='| 甲 | 乙 |\n| --- | --- |\n'
      await load(head+'|   |   |')
      await page.locator('td').first().click()
      await type('一');await key('Tab');await type('二')
      await key('Shift+Tab');await key('End');await type('甲')
      await key('Tab');await key('Tab');await type('丙');await key('Enter');await type('丁')
      await has('tbody tr',2)
      assert.deepEqual(await page.locator('td').allTextContents(),['一甲','二','丙\n丁',''])
      assert.match(await source(),/丙<br>丁/)
      await load(await source())
      assert.deepEqual(await page.locator('td').allTextContents(),['一甲','二','丙\n丁',''])
    })
    await check('空项回车退出，引用和代码块回到正文',async()=>{
      for(const [s,sel] of [['- 任务','li'],['1. 任务','li'],['- [ ] 任务','li'],['> 任务','p']]){
        await load(s);await spot(sel,0,2);await key('Enter');await key('Enter');await type('正文')
        assert.equal(await source(),s+'\n\n正文')
        await has('> p',1)
      }
      await load('~~~js\none\n~~~');await spot('code',0,3);await key('Meta+Enter');await type('后文')
      assert.equal(await source(),'~~~js\none\n~~~\n\n后文')
    })
    await check('撤回自动排版保留原符号和空格，重做恢复样式',async()=>{
      for(const [trigger,sel] of [['- ','li'],['1. ','li'],['## ','h2'],['> ','blockquote'],['[] ','li.task'],['**粗体**','strong'],['~~删除~~','s'],['==高亮==','mark'],['\x60abc\x60','code'],['[链接](x.md)','a']]){
        await load('')
        for(const c of trigger)await type(c)
        await has(sel)
        const formatted=await source()
        await key('Meta+z')
        await has(sel,0)
        assert.equal(await current(),trigger)
        const literal=await source()
        await key('Meta+Shift+z')
        assert.equal(await source(),formatted)
        await has(sel)
        await key('Meta+z')
        await type('续')
        assert.equal(await current(),trigger+'续')
        await load(literal)
        await has(sel,0)
        assert.equal(await page.locator('#paper p').first().textContent(),trigger)
      }
    })
    await check('跨标题、列表、表格、段落移动与退格',async()=>{
      await load('# 标题\n段落')
      await spot('p');await key('Backspace');await type('和')
      assert.equal(await source(),'# 标题和段落')
      await load('# 标题 ##\n\n段落');await spot('h1');await key('Backspace')
      assert.equal(await source(),'标题\n\n段落')
      await load('前文[链接](doc.md)\n\n后文')
      await spot('p',1);await key('Backspace');await type('接')
      assert.equal(await source(),'前文[链接](doc.md)接后文')
      await load('开头\n\n- 一\n  - 二\n- 三\n\n> 末尾')
      await spot('p',0,2)
      for(const word of ['一','二','三','末尾']){
        await key('ArrowRight');assert.equal(await current(),word)
        if(word!=='末尾')await key('ArrowRight')
      }
      await key('ArrowLeft');assert.equal(await current(),'三')
      await load('| 甲 | 乙 |\n| --- | --- |\n| 一 | 二 |\n\n下文')
      await spot('th',1);await key('ArrowDown');assert.equal(await current(),'二')
      await key('ArrowDown');assert.equal(await current(),'下文')
      await load('尾段');await click(450,430);await key('Backspace')
      assert.equal(await eventCount(),0);assert.equal(await current(),'尾段')
      await click(450,430);await key('Tab');await type('新内容')
      assert.equal(await source(),'尾段\n\n　　新内容')
      await load('- 目录\n  - [ ] 事项');await spot('li.task',0,2)
      await key('Enter');await key('Enter');await type('外层')
      assert.equal(await source(),'- 目录\n  - [ ] 事项\n- [ ] 外层')
    })
    await check('已有格式前输入语法、重开空任务、粘贴整表后续写',async()=>{
      for(const [marker,prefix,selector] of [['## ','## ','h2'],['> ','> ','blockquote'],['[] ','- [ ] ','li.task']]){
        await load('**原文**与[链接](a.md)')
        await spot('p',0)
        for(const c of marker)await type(c)
        assert.equal(await source(),prefix+'**原文**与[链接](a.md)')
        await has(selector+' strong')
        await key('Meta+z')
        assert.equal(await page.locator('#paper p').first().textContent(),marker+'原文与链接')
        await has('strong')
      }
      await load('- [ ]\n- [x] 乙');await spot('li.task',0);await type('甲')
      assert.equal(await source(),'- [ ] 甲\n- [x] 乙')
      const grid='| 列 | 值 |\n| --- | --- |\n| 第一行 | **一**<br>二 |'
      await load();await paste(grid);await has('table td strong')
      assert.equal(await source(),grid)
      await type('下一段')
      assert.equal(await source(),grid+'\n\n下一段')
      await key('Meta+z');assert.equal(await source(),grid)
      await key('Meta+z');assert.equal(await source(),'')
    })
    await check('矮窗口插入菜单避开光标，键盘可到达末项',async()=>{
      // The resize event dismisses menus. Finish both resizes before typing
      // so the next case doesn't receive a late resize from this one.
      const resize=async(width,height)=>{
        await page.setViewportSize({width,height})
        await page.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(()=>done()))))
      }
      try{
        await resize(385,314)
        for(const content of ['','# 标题\n\n这一段\n\n下一段\n\n尾段']){
          await load(content)
          if(content)await spot('p',2,2)
          await type(content?' /':'/')
          await key('ArrowUp')
          const fits=await page.evaluate(()=>{
            const menu=document.querySelector('.reading-tools:not([hidden])')
            if(!menu)return 'not open'
            const m=menu.getBoundingClientRect()
            const item=menu.querySelector('.current').getBoundingClientRect()
            const line=getSelection().getRangeAt(0).getBoundingClientRect()
            const ok=m.left>=0 && m.right<=innerWidth && m.top>=0 && m.bottom<=innerHeight &&
              (m.bottom<line.top || m.top>line.bottom) &&
              item.top>=m.top-1 && item.bottom<=m.bottom+1 && item.width>0
            return ok || [m.left,m.right,m.top,m.bottom,line.top,line.bottom,item.top,item.bottom]
          })
          assert.equal(fits,true)
        }
      }finally{await resize(920,656)}
    })
    const menu=async(sel,index,title)=>{
      await page.locator('#paper '+sel).nth(index).hover()
      await page.locator('.block-handle').click()
      await page.locator('.reading-tools button[title="'+title+'"]').click()
    }
    await check('斜杠插入、空行加号、中文过滤和取消',async()=>{
      for(const trigger of ['/表格','/table','/bg']){
        await load();await type(trigger);await key('Enter')
        await has('table')
        await type('姓名');await key('Tab');await type('专业')
        assert.deepEqual(await page.locator('th').allTextContents(),['姓名','专业',''])
        await key('Meta+Enter');await type('下一段')
        assert.ok((await source()).endsWith('|\n\n下一段'))
      }
      await load();await menu('p',0,'任务列表');await type('新建')
      assert.equal(await source(),'- [ ] 新建')
      await load('保留**粗体**');await spot('p',0,4)
      await key('Enter');await type('结论 /fgx');await key('Enter');await type('继续')
      assert.equal(await source(),'保留**粗体**\n\n结论\n\n---\n\n继续')
      await load('末段');await click(330,400)
      await menu('p',1,'二级标题');await type('小标题')
      assert.equal(await source(),'末段\n\n## 小标题')
      await load();await type('正文 /bg');await key('Escape');await type('保留')
      assert.equal(await source(),'正文 /bg保留')
      await load();await type('/table');await key('Enter');await key('Meta+z')
      assert.equal(await source(),'/table')
    })
    await check('表格选格与键盘预览的尺寸一致，取消不改变原文',async()=>{
      await load();await menu('p',0,'表格')
      const grid=page.locator('.size-grid button')
      await grid.nth(11).hover()
      assert.equal(await page.locator('.table-size output').textContent(),'2 行 × 4 列')
      assert.equal(await page.locator('.size-grid .picked').count(),8)
      await grid.nth(11).click()
      await has('tr',2);await has('th',4)
      await type('日期');assert.ok((await source()).startsWith('| 日期'))
      await load();await type('/bg');await key('ArrowRight');await key('ArrowDown');await key('ArrowLeft')
      await key('Enter');await has('tr',4);await has('th',2)
      await key('Meta+z');assert.equal(await source(),'/bg')
      await load();await type('/表格');await key('ArrowRight');await key('Escape');await key('Escape')
      assert.equal(await source(),'/表格')
      await load();await menu('p',0,'表格');await grid.first().click()
      await has('th',1);await has('tr',1)
      await type('首列');await key('Tab');await type('第二行')
      assert.deepEqual(await page.locator('td').allTextContents(),['第二行'])
    })
    await check('在块前后插入、任务和有序列表保留子项',async()=>{
      await load('# 标题\n\n末段')
      await menu('h1',0,'在上方插入');await type('序言')
      assert.equal(await source(),'序言\n\n# 标题\n\n末段')
      await menu('h1',0,'在下方插入');await type('内容')
      assert.equal(await source(),'序言\n\n# 标题\n\n内容\n\n末段')
      await load('前言\n\n- [x] 已办\n- [ ] 计划')
      await menu('li',0,'在下方插入');await type('新增')
      assert.equal(await source(),'前言\n\n- [x] 已办\n- [ ] 新增\n- [ ] 计划')
      await load('1. 第一项\n   - 子项\n2. 第二项')
      await menu('ol > li',1,'在上方插入');await type('新增')
      assert.equal(await source(),'1. 第一项\n   - 子项\n2. 新增\n3. 第二项')
      await load('---\n\n后面')
      await menu('hr',0,'在下方插入');await type('前面')
      assert.equal(await source(),'---\n\n前面\n\n后面')
    })
    await check('向前和向后跨段拖选、替换、删除与一次撤销',async()=>{
      const s='春天来了\n\n- 这是中间项\n- 和另一个\n\n夏天到了\n\n尾段'
      for(const reverse of [false,true]){
        await load(s)
        const a=[0,2],b=[3,2]
        await drag(reverse?b:a,reverse?a:b)
        assert.equal(await page.evaluate(()=>!!document.querySelector('[data-wide-selection]')),true)
        if(reverse)await key('Backspace')
        else await type('马上')
        assert.equal(await source(),(reverse?'春天到了':'春天马上到了')+'\n\n尾段')
        assert.equal(await eventCount(),1)
        await key('Meta+z');assert.equal(await source(),s)
      }
    })
    await check('跨段格式和缩进保留选区',async()=>{
      await load('第一段\n\n第二段\n\n第三段')
      await drag([0,1],[1,2])
      await page.evaluate(()=>paperAPI.format('**'))
      assert.equal(await source(),'第**一段**\n\n**第二**段\n\n第三段')
      assert.equal(await page.evaluate(()=>getSelection().toString().replace(/\s/g,'')),'一段第二')
      await key('Tab')
      assert.equal(await source(),'　　第**一段**\n\n　　**第二**段\n\n第三段')
      await key('Shift+Tab')
      await key('Meta+b')
      assert.equal(await source(),'第一段\n\n第二段\n\n第三段')
    })
    await check('键盘跨段、剪切、粘贴与输入法组字',async()=>{
      const original='甲乙丙\n\n丁戊己\n\n庚辛壬'
      const selected=()=>page.evaluate(()=>getSelection().toString().replace(/\s/g,''))
      await load(original);await spot('p',0,2)
      await key('Shift+ArrowDown')
      assert.equal(await selected(),'丙丁戊')
      await key('Shift+ArrowRight')
      assert.equal(await selected(),'丙丁戊己')
      await key('Shift+ArrowLeft')
      await paste('新');assert.equal(await source(),'甲乙新己\n\n庚辛壬')
      await load(original);await spot('p',1)
      await key('Shift+ArrowLeft');await key('Shift+ArrowLeft')
      assert.equal(await selected(),'丙');await key('Delete')
      assert.equal(await source(),'甲乙丁戊己\n\n庚辛壬')
      await load(original);await drag([0,1],[1,2])
      const cut=await page.evaluate(()=>{
        const e=new Event('cut',{bubbles:true,cancelable:true})
        const data=new DataTransfer()
        Object.defineProperty(e,'clipboardData',{value:data})
        document.activeElement.dispatchEvent(e)
        return data.getData('text/plain').replace(/\s/g,'')
      })
      assert.equal(cut,'乙丙丁戊');assert.equal(await source(),'甲己\n\n庚辛壬')
      await load(original);await drag([0,1],[1,2])
      await page.evaluate(()=>{
        const el=document.activeElement
        el.dispatchEvent(new CompositionEvent('compositionstart',{bubbles:true}))
        const s=getSelection(),r=s.getRangeAt(0)
        r.deleteContents();r.insertNode(document.createTextNode('hàn'))
        el.dispatchEvent(new InputEvent('input',{bubbles:true,isComposing:true,inputType:'insertCompositionText',data:'hàn'}))
      })
      assert.equal(await eventCount(),0)
      await page.evaluate(()=>document.activeElement.dispatchEvent(new CompositionEvent('compositionend',{bubbles:true,data:'汉字'})))
      assert.equal(await source(),'甲汉字己\n\n庚辛壬');assert.equal(await eventCount(),1)
    })
    await check('选中多块一起拖动，整组撤销，取消不改文件',async()=>{
      async function move(sel,i,to,j,after,cancel=false){
        await page.locator('#paper '+sel).nth(i).hover()
        const handle=page.locator('.block-handle')
        await handle.hover()
        const h=await handle.boundingBox()
        const r=await page.locator('#paper '+to).nth(j).boundingBox()
        await page.mouse.down()
        await page.mouse.move(h.x+h.width+4,h.y+h.height*.5)
        assert.equal(await page.locator('.block-moving').count(),2)
        await page.mouse.move(r.x+9,r.y+r.height*(after?.90:.1),{steps:9})
        assert.ok(await page.locator('.block-drop').isVisible())
        assert.doesNotMatch(await markup(),/block-moving|contenteditable/)
        if(cancel)await key('Escape')
        await page.mouse.up()
      }
      const source1='序言\n\n第一段\n\n第二段\n\n结尾\n'
      await load(source1);await drag([1,1],[2,2])
      await move('p',1,'p',3,true,true)
      assert.equal(await eventCount(),0)
      await move('p',2,'p',3,true)
      assert.equal(await source(),'序言\n\n结尾\n\n第一段\n\n第二段\n')
      assert.equal(await eventCount(),1)
      await key('Meta+z');assert.equal(await source(),source1)
      const items='1. 第一\n2. 第二\n   - 子项\n3. 第三\n4. 第四'
      await load(items);await drag([3,2],[1,1])
      await move('ol > li',2,'ol > li',0,false)
      assert.equal(await source(),'1. 第二\n   - 子项\n2. 第三\n3. 第一\n4. 第四')
      await load('第一段\n\n第二段\n\n- 一项\n- 二项')
      await drag([0,1],[1,2]);await move('p',0,'li',0,true)
      assert.equal(await source(),'- 一项\n\n第一段\n\n第二段\n\n- 二项')
    })
    await check('撤销分隔线与代码围栏，空缺表格列，键盘恢复格式',async()=>{
      for(const [s,sel] of [['---','hr'],['\x60\x60\x60swift','pre'],['~~~','pre']]){
        await load()
        for(const c of s)await type(c)
        await key('Enter');await has(sel)
        await key('Meta+z');await has(sel,0);assert.equal(await current(),s)
      }
      await load('| 甲 | 乙 | 丙 |\n| --- | --- | --- |\n| 姓名 |')
      await page.locator('td').last().click();await type('补足')
      assert.deepEqual(await page.locator('td').allTextContents(),['姓名','','补足'])
      await load(await source())
      assert.deepEqual(await page.locator('td').allTextContents(),['姓名','','补足'])
      await load('测试');await page.evaluate(()=>paperAPI.format('**',2,0))
      await type('新增');assert.equal(await source(),'测试**新增**')
    })
    await check('阅读替换保留格式、链接目标、代码和表格',async()=>{
      const input='甲**甲**甲[甲](甲.md)\n\n~~~js\n甲\n~~~\n\n| 项 | 名 |\n| --- | --- |\n| 甲 | 乙 |'
      const replace=(text,all=true)=>page.evaluate(([t,all])=>paperAPI.replaceFound('甲',true,t,all),[text,all])
      await load(input)
      const result=await replace('试')
      assert.equal(result.count,5)
      assert.equal(result.skipped,1)
      assert.equal(result.status,'1 / 1')
      assert.equal(await source(),input.replaceAll('甲','试').replace('[试](试.md)','[甲](甲.md)'))
      await whole();await key('Meta+z');assert.equal(await source(),input)
      await load('甲乙甲丙甲')
      assert.equal((await replace('第',false)).status,'1 / 2')
      assert.equal((await replace('次',false)).status,'1 / 1')
      assert.equal(await source(),'第乙次丙甲')
      await load('甲乙甲',{editable:false});await replace('试')
      assert.equal(await source(),'甲乙甲')
    })
    await check('全选清空、继续输入和撤销',async()=>{
      const s='## 题目\n\n前文\n\n- 事项\n- 尾项'
      await load(s);await spot('p',0,1);await whole();await whole()
      await key('Backspace');assert.equal(await source(),'')
      await type('重新写');assert.equal(await source(),'重新写')
      await key('Meta+z');assert.equal(await source(),'')
      await key('Meta+z');assert.equal(await source(),s)
    })
  } finally {await browser.close()}
}
if(failures.length){console.error(failures.length+' failures');process.exitCode=1}
