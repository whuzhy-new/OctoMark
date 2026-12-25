import {readingEditor} from './ReadingEditor.js'
import {render,compatible} from './Markdown.js'
import {pageLayout} from './Print.js'

const article=document.querySelector('#paper')
const root=document.documentElement
const send=(type,payload={})=>window.webkit?.messageHandlers?.documentEvent?.postMessage({type,...payload})
let version=0, options={}, imageCache=Object.create(null), source='', positions=[], dirty=true, frame=0
let matches=[], current=-1, lastQuery='', suppress=0, waiter=0
let previous={line:0,fraction:0,progress:0}, anchor=null, resizeEnd=0, navigation=0
const clamp=(x,min,max)=>Math.max(min,Math.min(x,max))
const maxY=()=>Math.max(0,root.scrollHeight-innerHeight)
const row=(e)=>Number(e.dataset.line)
function measure(){
  if(!dirty)return
  const data=[]
  for(const el of article.querySelectorAll('[data-line]')){
    if(!el.getClientRects().length)continue
    const line=row(el),y=el.getBoundingClientRect().top+scrollY
    const last=data.at(-1)
    if(!last || (last.line<line && last.y<y))data.push({line,y,el})
  }
  positions=data
  dirty=false
}
function position(){
  measure()
  const progress=maxY()===0 ? 0 : scrollY/maxY()
  if(scrollY<=1)return {line:0,fraction:0,progress:0}
  const y=scrollY+20
  let ix=0
  while(ix+1<positions.length && positions[ix+1].y<=y)ix++
  const a=positions[ix],b=positions[ix+1]
  if(!a)return {line:0,fraction:0,progress}
  const span=(b?.y||root.scrollHeight)-a.y
  const lines=(b?.line??a.line+1)-a.line
  const offset=clamp((y-a.y)/Math.max(1,span),0,0.99999)*lines
  // Scrolling rounds fractional positions. A subpixel difference at a block
  // boundary must not move the editor to the previous Markdown line.
  const nearest=Math.round(offset)
  const resolved=b && Math.abs(offset-nearest)*span/lines<1?nearest:offset
  return {line:a.line+Math.floor(resolved),fraction:resolved%1,progress:clamp(progress,0,1)}
}
// Cache the two source blocks bracketing the current line. During an animated
// resize, only their live coordinates are needed, even in a long article.
function anchorFor(pos){
  const index=positions.findIndex(it=>it.line>pos.line)
  const left=positions[(index<0?positions.length:index)-1]
  const right=positions[index]
  const factor=left?clamp((pos.line+pos.fraction-left.line)/((right?.line??left.line+1)-left.line),0,1):0
  return {pos,left:left?.el,right:right?.el,factor}
}
function align({pos,left,right,factor}){
  const lim=maxY()
  let y=0
  if(pos.progress>=.9999)y=lim
  else if(left && (pos.line || pos.fraction)){
    const top=left.getBoundingClientRect().top+scrollY
    const bottom=right?right.getBoundingClientRect().top+scrollY:root.scrollHeight
    y=top+factor*(bottom-top)-20
  }
  suppress=performance.now()+105
  scrollTo(0,clamp(y,0,lim))
}
function reportPosition(){
  previous=position()
  send("positioned",{version,...previous})
}
function move(pos){
  navigation++
  clearTimeout(resizeEnd)
  measure()
  anchor=anchorFor(pos)
  align(anchor)
  reportPosition()
}
function update(){
  if(frame)return
  frame=setTimeout(()=>{
    frame=0
    if(performance.now()<suppress)return
    previous=position()
    anchor=anchorFor(previous)
    send('position',{...previous,version})
  },16)
}
function userScroll(){
  navigation++
  clearTimeout(resizeEnd)
  anchor=null
  suppress=0
  update()
}
addEventListener('scroll',update,{passive:true})
for(const name of ['wheel','touchstart','pointerdown','keydown'])addEventListener(name,userScroll,{passive:true})
addEventListener('resize',()=>{
  dirty=true
  if(!anchor || root.dataset.export || !anchor.left?.isConnected)return
  align(anchor)
  clearTimeout(resizeEnd)
  resizeEnd=setTimeout(reportPosition,50)
})
new ResizeObserver(()=>{dirty=true}).observe(article)

function installImages(){
  const local=new Set()
  for(const el of article.querySelectorAll('img')){
    if(el.closest('p')?.childNodes.length===1)el.closest('p').classList.add('illustration')
    if(el.dataset.blocked){
      placeholder(el,el.dataset.blocked)
      continue
    }
    if(el.dataset.path && !el.hasAttribute('src'))local.add(el.dataset.path)
    el.onerror=()=>placeholder(el,'无法加载图片')
    el.onload=()=>{dirty=true}
  }
  if(local.size)send('images',{paths:[...local],version})
}
function placeholder(el,hint){
  const span=document.createElement('span')
  span.className='missing'
  span.textContent=[el.alt,hint].filter(Boolean).join(' · ')
  el.replaceWith(span)
}

// Keep the style on the article so standalone HTML carries it too.
function setStyle(id){
  if(article.dataset.style===id)return
  const at=position()
  options.style=id
  article.dataset.style=id
  dirty=true
  move(at)
}
function colorize(settings){
  for(const [key,value] of Object.entries(settings.colors)) root.style.setProperty('--'+key,value)
  root.style.setProperty('--measure',settings.measure+'px')
  root.style.setProperty('--size',settings.size+'px')
  root.style.setProperty('--leading',String(settings.leading))
  article.dataset.type=settings.typeface
  article.dataset.style=settings.style||'octomark'
  // Commit the initial palette before enabling transitions. A covered
  // WKWebView can pause the first frame until the window becomes visible.
  if(document.hidden)delete root.dataset.appearance
  if(!root.dataset.appearance)void getComputedStyle(root).backgroundColor
  root.dataset.appearance=settings.dark?'dark':'light'
  root.dataset.compact=settings.compact?'yes':'no'
}

const editor=readingEditor(article,send,(base,before,raw)=>{
  source=source.slice(0,base)+raw+source.slice(base+before.length)
  dirty=true
  anchor=null
  lastQuery=''
  clearTimeout(resizeEnd)
},compatible,(caret,length)=>typeset(caret,true,length),()=>source)
// Only structural edits need a new block tree. Preserve the active revision
// and the edit sequence for the very next keystroke after a shortcut.
function typeset(caret,live=false,length=0){
  const settings=options
  matches=[];current=-1;lastQuery=''
  const segments=settings.editable && !settings.compact?[]:null
  const html=render(source,{...settings,images:imageCache,segments,caret})
  // An edit updates the current DOM before the native document is reloaded.
  // Keep each wrap choice only while its code is still at the same location.
  const wrapped=new Map([...article.querySelectorAll('.listing pre.wrapped code')].map(code=>
    [row(code.closest('figure')),code.textContent]))
  article.innerHTML=html
  if(wrapped.size)for(const figure of article.querySelectorAll('.listing')){
    if(wrapped.get(row(figure))===figure.querySelector('code').textContent)setWrap(figure,true)
  }
  const paths=new Set([...article.querySelectorAll('[data-path]')].map(el=>el.dataset.path))
  for(const key in imageCache)if(!paths.has(key))delete imageCache[key]
  for(const table of article.querySelectorAll('table')){
    const box=document.createElement('div')
    box.className='table-wrap'
    table.before(box);box.append(table)
  }
  editor.mount(segments,version,caret,source,live,length,settings.focusEmpty!==false)
  installImages()
  dirty=true
}
function load(text,settings,at,rev,caret=null,length=0){
  version=rev
  clearTimeout(waiter)
  const prior=!settings.editable && source===text && JSON.stringify(options)===JSON.stringify(settings)
  source=text
  options=settings
  colorize(settings)
  if(!prior)typeset(caret,false,length)
  move(at)
  const initialMove=navigation
  waiter=setTimeout(()=>{
    if(rev!==version)return
    // A search, scroll or explicit jump takes precedence over the delayed
    // adjustment for fonts installed during the initial layout.
    if(navigation===initialMove && performance.now()<suppress){ dirty=true; move(at) }
    send('ready',{version,...position()})
  },50)
}
async function fillImages(map,rev){
  if(rev!==version)return
  const at=previous
  let pending=[]
  for(const el of article.querySelectorAll('img[data-path]')){
    const key=el.dataset.path
    if(!Object.hasOwn(map,key))continue
    if(map[key]){
      el.src=imageCache[key]=map[key]
      pending.push(el.decode().catch(()=>{}))
    }else placeholder(el,'未在文稿目录中找到图片')
  }
  await Promise.allSettled(pending)
  if(rev!==version)return
  dirty=true
  if(at.line===previous.line && (at.line>0||at.fraction>0))move(at)
  send('imagesReady',{version})
}

function focusAnchor(id){
  const el=document.getElementById(id)
  if(!el||!article.contains(el))return false
  userScroll()
  el.scrollIntoView({block:'start'})
  return true
}

function setWrap(figure,wrap){
  const button=figure.querySelector('.wrap')
  figure.querySelector('pre').classList.toggle('wrapped',wrap)
  button.setAttribute('aria-pressed',String(wrap))
  button.textContent=wrap?'取消换行':'自动换行'
  dirty=true
}
article.addEventListener('mousedown',event=>{
  if(event.target.closest('.code-actions') && event.target.closest('figure')?.contains(document.activeElement)){
    event.preventDefault()
  }
})
article.addEventListener('click',event=>{
  const el=event.target.closest('a,button,input,img')
  if(!el)return
  if(el.matches('[data-task]')){
    send('task',{line:Number(el.dataset.task),version,checked:el.checked})
  }else if(el.matches('.wrap')){
    setWrap(el.closest('figure'),el.getAttribute('aria-pressed')!=='true')
  }else if(el.matches('.copy')){
    send('copy',{value:el.closest('figure').querySelector('code').textContent})
  }else if(el.matches('a')){
    event.preventDefault()
    const value=el.dataset.wiki||el.getAttribute('href')||''
    if(value.startsWith('#')){
      try{ if(focusAnchor(decodeURIComponent(value.slice(1))))return }catch{}
    }
    if(value)send('link',{value,wiki:!!el.dataset.wiki})
  }else if(el.tagName==='IMG' && el.src.startsWith('data:image/'))send('image',{value:el.src,alt:el.alt})
})
article.addEventListener('dblclick',event=>{
  if(event.target.closest('a,input,button,img')||!options.compact)return
  const el=event.target.closest('[data-line]')
  if(el)send('edit',{line:row(el)})
})

function clearSearch(){
  for(const mark of article.querySelectorAll('.search-hit')){
    const parent=mark.parentNode
    mark.replaceWith(...mark.childNodes)
    parent.normalize()
  }
  matches=[];current=-1;lastQuery=''
  dirty=true
}
function search(query,matchCase,delta){
  const key=JSON.stringify([query,matchCase])
  if(!query){clearSearch();return '0 / 0'}
  if(key!==lastQuery){
    clearSearch();lastQuery=key
    const walker=document.createTreeWalker(article,NodeFilter.SHOW_TEXT)
    const nodes=[]
    while(walker.nextNode())if(!walker.currentNode.parentElement.closest('button,svg,style,.katex,.math-error'))nodes.push(walker.currentNode)
    const escaped=query.replace(/[.*+?^$`{}()|[\]\\]/g,'\\$&')
    const pattern=new RegExp(escaped,matchCase?'gu':'giu')
    for(const node of nodes){
      let cursor=0
      const frag=document.createDocumentFragment()
      for(const m of node.nodeValue.matchAll(pattern)){
        const mark=document.createElement('mark')
        mark.className='search-hit'
        mark.textContent=m[0]
        frag.append(node.nodeValue.substring(cursor,m.index),mark)
        cursor=m.index+m[0].length
        matches.push(mark)
        if(matches.length>=5000)break
      }
      if(cursor){
        frag.append(node.nodeValue.substring(cursor))
        node.replaceWith(frag)
      }
      if(matches.length>=5000)break
    }
    current=0
  }else if(matches.length){
    matches[current].classList.remove('current')
    current=(current+delta+matches.length)%matches.length
  }
  if(!matches.length)return '0 / 0'
  const mark=matches[current]
  mark.classList.add('current')
  userScroll()
  mark.scrollIntoView({block:'center'})
  return (current+1)+' / '+matches.length+(matches.length===5000?'+':'')
}

function replaceFound(query,exact,text,all){
  search(query,exact,0)
  if(!matches.length)return {count:0,skipped:0,status:'0 / 0'}
  const hits=all?[...matches]:[matches[current]]
  const capped=all && hits.length===5000
  const prior=current
  const count=editor.replaceHits(hits,text)
  const skipped=hits.length-count
  if(!all && !lastQuery)current=prior
  let status=search(query,exact,0)
  if(!all && matches.length){
    const next=prior+(!count || text.includes(query)?1:0)
    status=search(query,exact,next-current)
  }
  return {count,skipped,capped,status}
}
function exportBody(){
  const clone=article.cloneNode(true)
  clone.removeAttribute('contenteditable')
  for(const el of clone.querySelectorAll('.block-moving'))el.classList.remove('block-moving')
  for(const el of clone.querySelectorAll('.code-actions,button,[data-cell-end],[data-draft],[data-cell-blank]'))el.remove()
  // Removing the editing spans also removes their pre-wrap style.
  for(const span of clone.querySelectorAll('table span[data-write]')){
    const walker=document.createTreeWalker(span,NodeFilter.SHOW_TEXT)
    const nodes=[]
    while(walker.nextNode())if(walker.currentNode.data.includes('\n'))nodes.push(walker.currentNode)
    for(const node of nodes){
      const lines=node.data.split('\n')
      node.replaceWith(...lines.flatMap((line,i)=>i?[document.createElement('br'),line]:[line]))
    }
  }
  for(const el of clone.querySelectorAll('.search-hit,span[data-write]'))el.replaceWith(...el.childNodes)
  for(const el of clone.querySelectorAll('code[data-write]')){
    el.querySelector('br')?.remove()
    for(const attr of el.getAttributeNames())el.removeAttribute(attr)
  }
  for(const el of clone.querySelectorAll('input'))el.disabled=true
  for(const el of clone.querySelectorAll('[data-line],[data-path],[data-check],[data-task],[data-wiki]')){
    for(const key of Object.keys(el.dataset))delete el.dataset[key]
  }
  return clone.outerHTML
}

window.paperAPI={selectAll:editor.selectAll,format:editor.format,resume:editor.resume,endEdit:editor.blur,pageLayout,load,setStyle,move,position,focusAnchor,search,replaceFound,clearSearch,fillImages,exportBody}
send('initialized')
