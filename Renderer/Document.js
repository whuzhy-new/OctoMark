import {render} from './Markdown.js'
import {pageLayout} from './Print.js'

const article=document.querySelector('#paper')
const root=document.documentElement
const send=(type,payload={})=>window.webkit?.messageHandlers?.documentEvent?.postMessage({type,...payload})
let version=0, options={}, imageCache=Object.create(null), source='', positions=[], dirty=true, frame=0
let matches=[], current=-1, lastQuery='', suppress=0, waiter=0
let previous={line:0,fraction:0,progress:0}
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
    if(!last || (last.line<line && last.y<y))data.push({line,y})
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
  const offset=clamp((y-a.y)/Math.max(1,span),0,0.99999)*((b?.line??a.line+1)-a.line)
  return {line:a.line+Math.floor(offset),fraction:offset%1,progress:clamp(progress,0,1)}
}
function move(pos){
  measure()
  const lim=maxY()
  const index=Math.max(0,positions.findIndex(it=>it.line>pos.line))
  const left=positions[(index||positions.length)-1]
  const right=index?positions[index]:null
  let y=0
  if(pos.progress>=.9999)y=lim
  else if(pos.line===0 && !pos.fraction)y=0
  else if(left && left.line<=pos.line){
    const factor=clamp((pos.line+pos.fraction-left.line)/((right?.line??left.line+1)-left.line),0,1)
    y=left.y+factor*((right?.y??root.scrollHeight)-left.y)-20
  }
  suppress=performance.now()+105
  scrollTo(0,clamp(y,0,lim))
  previous=position()
  send("positioned",{version,...previous})
}
function update(){
  if(frame)return
  frame=setTimeout(()=>{
    frame=0
    previous=position()
    if(performance.now()>=suppress)send('position',{...previous,version})
  },16)
}
addEventListener('scroll',update,{passive:true})
for(const name of ['wheel','touchstart','pointerdown','keydown'])addEventListener(name,()=>{suppress=0;update()},{passive:true})
addEventListener('resize',()=>{dirty=true})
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

function colorize(settings){
  for(const [key,value] of Object.entries(settings.colors)) root.style.setProperty('--'+key,value)
  root.style.setProperty('--measure',settings.measure+'px')
  root.style.setProperty('--size',settings.size+'px')
  root.style.setProperty('--leading',String(settings.leading))
  root.dataset.type=settings.typeface
  root.dataset.appearance=settings.dark?'dark':'light'
  root.dataset.compact=settings.compact?'yes':'no'
}

function load(text,settings,at,rev){
  version=rev
  clearTimeout(waiter)
  const prior=source===text && JSON.stringify(options)===JSON.stringify(settings)
  source=text
  options=settings
  colorize(settings)
  if(!prior){
    matches=[];current=-1;lastQuery=''
    const html=render(source,{...settings,images:imageCache})
    article.innerHTML=html
    const paths=new Set([...article.querySelectorAll('[data-path]')].map(el=>el.dataset.path))
    for(const key in imageCache)if(!paths.has(key))delete imageCache[key]
    for(const table of article.querySelectorAll('table')){
      const box=document.createElement('div')
      box.className='table-wrap'
      table.before(box);box.append(table)
    }
    installImages()
    dirty=true
  }
  move(at)
  waiter=setTimeout(()=>{
    if(rev!==version)return
    if(performance.now()<suppress){ dirty=true; move(at) }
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
  suppress=0
  el.scrollIntoView({block:'start'})
  update()
  return true
}

article.addEventListener('click',event=>{
  const el=event.target.closest('a,button,input,img')
  if(!el)return
  if(el.matches('[data-task]')){
    send('task',{line:Number(el.dataset.task),version,checked:el.checked})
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
  suppress=0
  mark.scrollIntoView({block:'center'})
  return (current+1)+' / '+matches.length+(matches.length===5000?'+':'')
}

function exportBody(){
  const clone=article.cloneNode(true)
  for(const el of clone.querySelectorAll('button'))el.remove()
  for(const el of clone.querySelectorAll('.search-hit'))el.replaceWith(...el.childNodes)
  for(const el of clone.querySelectorAll('input'))el.disabled=true
  for(const el of clone.querySelectorAll('[data-line],[data-path],[data-check],[data-task],[data-wiki]')){
    for(const key of Object.keys(el.dataset))delete el.dataset[key]
  }
  return clone.outerHTML
}

window.paperAPI={pageLayout,load,move,position,focusAnchor,search,clearSearch,fillImages,exportBody}
send('initialized')
