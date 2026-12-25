import MarkdownIt from 'markdown-it'
import {emptyChildren} from './Indent.js'
import {plain,tags} from './ReadingModel.js'
import {mapReading} from './ReadingMap.js'
import {restoreSpaces,renderSpace} from './ReadingSpaces.js'
import footnote from 'markdown-it-footnote'
import mark from 'markdown-it-mark'
import katex from 'katex'
import {renderMermaidSVG} from 'beautiful-mermaid'
import purify from 'dompurify'
import hljs from 'highlight.js/lib/core'
import js from 'highlight.js/lib/languages/javascript'
import ts from 'highlight.js/lib/languages/typescript'
import swift from 'highlight.js/lib/languages/swift'
import python from 'highlight.js/lib/languages/python'
import go from 'highlight.js/lib/languages/go'
import java from 'highlight.js/lib/languages/java'
import cpp from 'highlight.js/lib/languages/cpp'
import c from 'highlight.js/lib/languages/c'
import rust from 'highlight.js/lib/languages/rust'
import kotlin from 'highlight.js/lib/languages/kotlin'
import bash from 'highlight.js/lib/languages/bash'
import css from 'highlight.js/lib/languages/css'
import xml from 'highlight.js/lib/languages/xml'
import json from 'highlight.js/lib/languages/json'
import yaml from 'highlight.js/lib/languages/yaml'
import sql from 'highlight.js/lib/languages/sql'
import markdown from 'highlight.js/lib/languages/markdown'
import diff from 'highlight.js/lib/languages/diff'
import ruby from 'highlight.js/lib/languages/ruby'
import php from 'highlight.js/lib/languages/php'
import csharp from 'highlight.js/lib/languages/csharp'
for(const [lang,grammar] of Object.entries({javascript:js,typescript:ts,swift,python,go,java,cpp,c,rust,kotlin,bash,css,xml,json,yaml,sql,markdown,diff,ruby,php,csharp})) hljs.registerLanguage(lang,grammar)
hljs.registerAliases(['shell','zsh'],{languageName:'bash'})

const md = new MarkdownIt({html:false,linkify:true,breaks:false,typographer:false}).use(footnote).use(mark).use(emptyChildren)
const esc = md.utils.escapeHtml
const types = {NOTE:'备注',TIP:'提示',IMPORTANT:'重要',WARNING:'注意',CAUTION:'警告'}
const math = (s,displayMode=false)=>{
  try {
    if(s.length>20000)throw Error()
    return katex.renderToString(s.trim(),{throwOnError:true,strict:'ignore',trust:false,maxExpand:500,maxSize:30,displayMode,output:'htmlAndMathml'})
  } catch {
    return '<code class="math-error" title="公式语法有误">'+esc(s)+'</code>'
  }
}

md.inline.ruler.before('escape','math_inline',(state,silent)=>{
  const start=state.pos
  if(state.src[start]!=='$'||state.src[start+1]==='$'||/\s/.test(state.src[start+1])) return false
  let end=state.src.indexOf('$',start+1)
  while(end>=0 && state.src[end-1]==='\\') end=state.src.indexOf('$',end+1)
  if(end<0||end>=state.posMax||/\s/.test(state.src[end-1])||/\d/.test(state.src[end+1])) return false
  const inner=state.src.slice(start+1,end)
  if(!inner||inner.includes('\n'))return false
  if(!silent)state.push('formula','math',0).content=inner
  state.pos=end+1
  return true
})
md.renderer.rules.formula=(tokens,i)=>math(tokens[i].content)

md.inline.ruler.before('link','wiki',(state,silent)=>{
  if(!state.src.startsWith('[[',state.pos) || state.linkLevel>0)return false
  const end=state.src.indexOf(']]',state.pos+2)
  if(end<0||end+2>state.posMax)return false
  const val=state.src.slice(state.pos+2,end)
  if(!val||val.includes('\n'))return false
  if(!silent)state.push('wiki','a',0).content=val
  state.pos=end+2
  return true
})
md.renderer.rules.wiki=(tokens,i)=>{
  const [link,label]=tokens[i].content.split('|')
  const [raw,...tail]=link.trim().split('#')
  const file=raw && !/\.(?:md|markdown|mdown|mkdn?|mdx|txt)$/i.test(raw) ? raw+'.md' : raw
  const slug=tail.join('#').trim().toLowerCase().replace(/[^\p{L}\p{N}\s_-]/gu,'').replace(/\s/g,'-')
  const href=file.split('/').map(encodeURIComponent).join('/')+(slug?'#'+encodeURIComponent(slug):'')
  return '<a href="'+esc(href)+'" data-wiki="'+esc(link.trim())+'">'+esc(label||link)+'</a>'
}

md.block.ruler.before('fence','equation',(state,start,end,silent)=>{
  const row=n=>state.src.slice(state.bMarks[n]+state.tShift[n],state.eMarks[n]).trim()
  if(!row(start).startsWith('$$'))return false
  let last=start
  if(row(start).length<4||!row(start).endsWith('$$')){
    last++
    while(last<end&&!row(last).endsWith('$$'))last++
    if(last>=end)return false
  }
  if(silent)return true
  const token=state.push('equation','math',0)
  token.map=[start,last+1]
  token.content=state.getLines(start,last+1,0,false).trim().slice(2,-2)
  state.line=last+1
  return true
},{alt:['paragraph','reference','blockquote','list']})
md.renderer.rules.equation=(t,i)=>'<div class="equation" data-line="'+t[i].map[0]+'">'+math(t[i].content,true)+'</div>'

const baseImg=md.renderer.rules.image
md.renderer.rules.image=(tokens,i,opts,env,self)=>{
  const t=tokens[i], src=t.attrGet('src')||''
  t.attrs=t.attrs?.filter(([k])=>k!=='src')||[]
  if(/^https:\/\//i.test(src)){
    if(env.remote)t.attrSet('src',src)
    else t.attrSet('data-blocked','网络图片未加载，可在设置中开启')
    t.attrSet('referrerpolicy','no-referrer')
  }else if(/^data:image\/(?:png|gif|jpe?g|webp);base64,/i.test(src)){
    t.attrSet('src',src)
  }else if(!/^(?:[a-z][a-z0-9+.-]*:|\/)/i.test(src)){
    t.attrSet('data-path',src)
    if(env.images[src])t.attrSet('src',env.images[src])
  }else t.attrSet('data-blocked','仅支持相对路径或 HTTPS 图片')
  return baseImg(tokens,i,opts,env,self)
}

function fenced(tokens,i,opts,env){
  const t=tokens[i], lines=' data-line="'+t.map[0]+'"'
  const lang=t.info.trim().split(/\s+/)[0].toLowerCase()
  const source=t.content
  if(['math','latex'].includes(lang))return '<div class="equation"'+lines+'>'+math(source,true)+'</div>'
  let message=''
  if(lang==='mermaid'){
    try {
      if(source.length>12000||source.split('\n').length>250)throw Error()
      const svg=renderMermaidSVG(source,{font:'Helvetica Neue',padding:20,transparent:true,fg:env.colors.ink,bg:env.colors.bg,accent:env.colors.primary,surface:env.colors.surface,border:env.colors.border})
        .replace(/@import\s+[^;]+;/g,'')
      const clean=purify.sanitize(svg,{USE_PROFILES:{svg:true,svgFilters:true},FORBID_TAGS:['foreignObject','script','a','image','use','animate','set']})
      return '<div class="diagram"'+lines+'>'+clean+'</div>'
    } catch { message='图表暂时无法渲染，已保留源码' }
  }
  const highlight=value=>lang && value.length<130000 && hljs.getLanguage(lang)
    ?hljs.highlight(value,{language:lang,ignoreIllegals:true}).value:esc(value)
  const run=t.meta
  let write=''
  if(run && env.segments){
    run.highlight=highlight
    write=' data-write="'+env.segments.length+'"'
    env.segments.push(run)
  }
  const text=highlight(run?.text??source)
  return '<figure class="listing"'+lines+'><figcaption>'+esc(message||lang||'代码')+
    '<span class="code-actions"><button class="wrap" type="button" aria-pressed="false" aria-label="代码自动换行">自动换行</button>'+
    '<button class="copy" type="button" aria-label="复制代码">复制</button></span></figcaption><pre><code'+write+'>'+text+'</code></pre></figure>'
}
md.renderer.rules.fence=fenced
md.renderer.rules.code_block=fenced

md.core.ruler.after('block','reading_spaces',restoreSpaces)
md.renderer.rules.reading_space=renderSpace

md.core.ruler.after('inline','measure',(state)=>{
  const ids=new Map()
  for (const [i,t] of state.tokens.entries()) {
    const next=state.tokens[i+1], inline=state.tokens[i+2]
    if(t.map && t.nesting!==-1)t.attrSet('data-line',String(t.map[0]))
    if(t.type==='heading_open'){
      const label=(next.children||[]).map(x=>x.content).join('').toLowerCase().trim()
      const slug=label.replace(/[^\p{L}\p{N}\s_-]/gu,'').replace(/\s/g,'-') || 'section'
      const count=ids.get(slug)||0
      t.attrSet('id',count ? slug+'-'+count : slug)
      ids.set(slug,count+1)
    }
    if(t.type==='list_item_open' && next?.type==='paragraph_open' && inline?.type==='inline'){
      const first=inline.children?.[0], match=first?.type==='text' && /^\[([xX ])\](?:\s+|$)/.exec(first.content)
      if(!match)continue
      first.content=first.content.slice(match[0].length)
      t.attrSet('class','task'+(match[1]===' '?'':' done'))
      const task=new state.Token('task','input',0)
      task.meta={line:t.map[0],checked:match[1]!==' '}
      inline.children.unshift(task)
    }
    if(t.type==='blockquote_open' && inline?.type==='inline'){
      const first=inline.children?.[0],match=first?.type==='text' && /^\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]\s*/i.exec(first.content)
      if(!match)continue
      const type=match[1].toUpperCase()
      first.content=first.content.slice(match[0].length)
      const tag=new state.Token('alert_label','strong',0)
      tag.content=types[type]
      if(!first.content && ['hardbreak','softbreak'].includes(inline.children[1]?.type))inline.children.splice(1,1)
      inline.children.unshift(tag)
      t.attrSet('class','alert '+type.toLowerCase())
    }
  }
})

// Split only unescaped text in table cells before Markdown-it merges entities
// and escapes into it. Raw HTML stays disabled, including attributes on <br>.
md.core.ruler.before('text_join','cell_breaks',state=>{
  for(const [i,t] of state.tokens.entries()){
    if(t.type!=='inline' || !t.content.includes('<'))continue
    if(!(state.inlineMode && state.env.cell) && !['td_open','th_open'].includes(state.tokens[i-1]?.type))continue
    t.children=t.children.flatMap(part=>{
      if(part.type!=='text' || !part.content.includes('<'))return part
      const parts=part.content.split(/(<br[ \t]*\/?>)/i)
      if(parts.length===1)return part
      return parts.flatMap((value,j)=>{
        if(!value)return []
        if(j%2===0)return {...part,content:value}
        const br=new state.Token('cell_break','br',0)
        br.markup=value
        br.content='\n'
        return br
      })
    })
  }
})

md.core.ruler.before('text_join','reading_map',mapReading)

md.renderer.rules.task=(tokens,i)=>{
  const t=tokens[i].meta
  return '<input type="checkbox" data-task="'+t.line+'" aria-label="切换任务状态"'+(t.checked?' checked':'')+'>'
}
md.renderer.rules.alert_label=(tokens,i)=>'<strong class="alert-label">'+esc(tokens[i].content)+'</strong>'

// Check ambiguous delimiter combinations with the same parser used for
// display. Parsing only the edited inline fragment never touches the DOM.
export function compatible(raw,chars){
  if(!/[*_~=]/.test(raw))return true
  const expected=plain(chars)
  const cell=chars.some(c=>c.ch==='\n' && c.raw.startsWith('<'))
  let offset=0
  for(const line of raw.split('\n')){
    const stack=[]
    for(const token of md.parseInline(line,{cell})[0].children){
      if(token.nesting && tags[token.markup]){
        if(token.nesting>0)stack.push(tags[token.markup])
        else stack.pop()
      }else if(token.type==='text' || token.type==='cell_break'){
        if(!expected.startsWith(token.content,offset))return false
        for(let i=0;i<token.content.length;i++){
          const c=chars[offset++]
          if(/[\p{L}\p{N}]/u.test(c.ch) &&
            (c.marks.length!==stack.length || c.marks.some(m=>!stack.includes(tags[m]))))return false
        }
      }else if(token.type!=='link_open' && token.type!=='link_close')return false
    }
    if(offset<expected.length && expected[offset]!=='\n')return false
    offset++
  }
  return offset===expected.length+1
}

// Parse just the pending text with the same tokenizer and source mapper as
// the document. Inline input must not trim leading spaces or open a fence.
export function parseReadingInput(raw){
  const segments=[]
  const tokens=md.parseInline(raw,{segments})[0].children
  const object=tokens.some(t=>['code_inline','link_open','wiki','image','formula'].includes(t.type) && t.markup!=='linkify')
  return {object,mapped:segments.length===1 && segments[0].raw===raw?segments[0]:null}
}

export function render(value,env){
  md.set({breaks:env.breaks})
  // The Markdown parser treats document HTML as literal text. Only our own renderers produce markup.
  return md.render(value,env)
}

// Re-read block boundaries at drag time. Live typing can change the number
// of lines since the last render. Inline parsing and rendering aren't needed.
export function blockTokens(source){
  const state=new md.core.State(source,md,{})
  md.block.parse(source,md,state.env,state.tokens)
  restoreSpaces(state)
  return state.tokens
}
