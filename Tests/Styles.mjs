import assert from 'node:assert/strict'
import fs from 'node:fs'
import {pathToFileURL} from 'node:url'
import {engines,options} from './Browser.mjs'

const catalog=JSON.parse(fs.readFileSync('Resources/ReadingStyles.json'))
const palettes=JSON.parse(fs.readFileSync('Resources/Palette.json'))
assert.equal(catalog.length,21)
assert.equal(catalog[0].id,'octomark')
assert.equal(new Set(catalog.map(style=>style.id)).size,21)
assert.equal(new Set(catalog.map(style=>style.title)).size,21)

const value=[
  '# 阅读与排版 Typography','','参考 [链接](#笔记) 和 `Markdown`。','','## 笔记','',
  '> 引用文字和 [出处](#笔记)','','> [!NOTE]','> 阅读提示','','- [x] 已处理','- [ ] 草稿','',
  '| 字段 | 值 |','|---|---:|','| 内容 | 42 |','','```swift','let source = "Markdown"','```','',
  ...Array.from({length:15},(_,i)=>'## 章节 '+i+'\n\n'+('章内文字。'.repeat(12))+'\n')
].join('\n')
for(const engine of engines){
  const browser=await engine.launch()
  try {
    const page=await browser.newPage({reducedMotion:'reduce'})
    const errors=[]
    page.on('pageerror',error=>errors.push(error.message))
    page.on('request',r=>{if(/^https?:/.test(r.url()))errors.push(r.url())})
    await page.goto(pathToFileURL('Resources/Reader/index.html').href)
    for(const compact of [false,true]){
      await page.setViewportSize({width:compact?320:868,height:710})
      for(const [paper,colors] of Object.entries(palettes)){
        const results=await page.evaluate(async({settings,value,catalog})=>{
          const el=s=>document.querySelector(s)
          const css=s=>getComputedStyle(el(s))
          // Resolve color-mix with the engine's own sRGB conversion.
          const ctx=document.createElement('canvas').getContext('2d',{willReadFrequently:true})
          function luminance(color){
            ctx.fillStyle=color
            ctx.fillRect(0,0,1,1)
            const [r,g,b]=ctx.getImageData(0,0,1,1).data
            return [r,g,b].reduce((sum,c,i)=>{
              c/=255
              return sum+[.2126,.7152,.0722][i]*(c<=.04045?c/12.92:((c+.055)/1.055)**2.4)
            },0)
          }
          function contrast(s){
            let node=el(s)
            while(getComputedStyle(node).backgroundColor==='rgba(0, 0, 0, 0)')node=node.parentElement
            const bg=luminance(getComputedStyle(node).backgroundColor),fg=luminance(css(s).color)
            return (Math.max(fg,bg)+.05)/(Math.min(fg,bg)+.05)
          }
          paperAPI.load(value,settings,{line:0,progress:0,fraction:0},1)
          await document.fonts.ready
          paperAPI.search('字段',false,0)
          paperAPI.move({line:38,fraction:.2,progress:.4})
          const first=el('h1'),match=el('.search-hit')
          const results=[]
          for(const {id} of catalog){
            paperAPI.setStyle(id)
            const html=paperAPI.exportBody()
            const ratios=['p','a','blockquote:not(.alert) p','blockquote a','p code','th','th mark','figcaption','.hljs-keyword','.hljs-string','.copy'].map(s=>[s,contrast(s)])
            results.push({id,ratios,scroll:paperAPI.position().line,
              alignment:['p','li','blockquote p','th','td','td:last-child'].map(s=>css(s).textAlign),
              lastLine:css('p').textAlignLast,code:css('pre').textAlign,
              intact:first===el('h1')&&match===el('.search-hit')&&!!match&&!!el('.task input:checked'),
              exported:html.includes('data-style="'+id+'"')&&!/search-hit|contenteditable|data-write|<script/.test(html),
              overflow:document.documentElement.scrollWidth-innerWidth,
              layout:[css('h1').fontSize,css('h1').letterSpacing,css('h1').textAlign,css('h2').color,
                css('h2').borderLeft,css('h2').borderBottom,css('h2').backgroundColor,css('blockquote').padding,
                css('blockquote').border,css('p').fontFamily,css('p').margin,css('pre').padding].join('|')})
          }
          // Native blue keyboard outlines must not leak into the article.
          const probe=document.createElement('span')
          probe.style.color=settings.colors.focus
          document.body.append(probe)
          const expected=getComputedStyle(probe).color
          probe.remove()
          for(const {id} of catalog){
            paperAPI.setStyle(id)
            for(const selector of ['a','.task input','.copy','.wrap']){
              const node=el(selector)
              node.focus({preventScroll:true})
              if(document.activeElement!==node || css(selector).outlineStyle!=='solid' || css(selector).outlineColor!==expected)
                throw Error(id+' '+selector+' 键盘焦点样式不匹配 '+css(selector).outline)
            }
          }
          if(settings.editable){
            const host=el('[data-write][contenteditable]')
            host.focus({preventScroll:true})
            if(getComputedStyle(host).outlineStyle!=='none')throw Error('正文编辑区出现额外边框')
          }
          return results
        },{settings:{...options,typeface:"preset",colors,compact,editable:!compact,dark:paper==='dark'},value,catalog})
        assert.equal(new Set(results.map(r=>r.layout)).size,catalog.length,'All styles have distinct layouts')
        for(const result of results){
          const key=[engine.name,paper,compact,result.id].join('/')
          assert.deepEqual(result.alignment,['justify','justify','justify','justify','justify','right'],key+' 默认两端对齐，保留指定列对齐')
          assert.notEqual(result.lastLine,'justify',key+' 段末不拉伸')
          assert.notEqual(result.code,'justify',key+' 代码不拉伸')
          assert.ok(result.intact&&result.exported,key+' DOM and export')
          assert.ok(result.overflow<=0,key+' overflow')
          assert.ok(Math.abs(result.scroll-38)<=1,key+' scroll '+result.scroll)
          for(const [selector,ratio] of result.ratios)if(ratio<4.5)errors.push([key,selector,ratio.toFixed(2)])
        }
      }
    }
    const fonts=await page.evaluate(({options,value,catalog,colors})=>{
      const result={}
      for(const typeface of ['preset','system','serif','mono']){
        paperAPI.load(value,{...options,style:'terminal',typeface,colors,editable:true},{line:0,fraction:0,progress:0},1)
        const heading=document.querySelector('h1 [data-write]')
        heading.focus()
        getSelection().setBaseAndExtent(heading.firstChild,0,heading.firstChild,2)
        const families=new Set()
        for(const {id} of catalog){
          paperAPI.setStyle(id)
          families.add(getComputedStyle(document.querySelector('p')).fontFamily)
          if(getSelection().toString()!=='阅读')throw Error(id+' 切换后选区变化')
        }
        result[typeface]=families.size
      }
      return result
    },{options,value,catalog,colors:palettes.light})
    assert.ok(fonts.preset>1 && fonts.system===1 && fonts.serif===1 && fonts.mono===1,'正文字体选择优先于风格')
    assert.deepEqual(errors,[])
    console.log(engine.name+' 21 种风格 × 3 种纸色 × 阅读与分屏通过，含键盘焦点、对比度、滚动、排版、查找和 HTML 导出')
  } finally {await browser.close()}
}
