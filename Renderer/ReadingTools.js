// SwiftUI owns the shared FormattingBar. WebKit only supplies its anchor
// and manages the slash / paragraph command menu beside the text.
const commands=[
  ['# ','H1','一级标题','h1 bt1'],['## ','H2','二级标题','h2 bt2'],['### ','H3','三级标题','h3 bt3'],
  ['','¶','正文','p zw text'],['- ','•','无序列表','ul wxlb list'],['1. ','1.','有序列表','ol yxlb'],
  ['- [ ] ','☐','任务列表','todo task rw'],['> ','❝','引用','quote yy'],['code','‹›','代码块','code dmk']
]
function button(label,title){
  const el=document.createElement('button')
  el.type='button'
  el.tabIndex=-1
  el.textContent=label
  el.title=title
  el.setAttribute('aria-label',title)
  return el
}
function movable(el){
  return el?.matches('#paper > :is(p,h1,h2,h3,h4,h5,h6) > [data-write]:only-child')
}
export function readingTools(article,editor){
  const popup=document.createElement('div')
  popup.className='reading-tools blocks'
  popup.setAttribute('role','menu')
  popup.setAttribute('aria-label','转换段落格式')
  const handle=button('⠿','转换段落格式')
  handle.className='block-handle'
  handle.hidden=popup.hidden=true
  document.body.append(handle,popup)
  let hovered=null,mode='',index=0,query='',trigger=0,dragging=false,dismissed=false
  const hide=()=>{
    if(mode==='inline')editor.anchor(null)
    popup.hidden=true;mode='';trigger=0;query='';index=0
  }
  function close(){hide();handle.hidden=true;hovered=null}
  function position(rect){
    popup.hidden=false
    const gap=8,w=popup.offsetWidth,h=popup.offsetHeight
    const x=rect.left
    const y=rect.bottom+h+gap>innerHeight?rect.top-h-gap:rect.bottom+gap
    popup.style.left=Math.max(gap,Math.min(innerWidth-w-gap,x))+'px'
    popup.style.top=Math.max(gap,Math.min(innerHeight-h-gap,y))+'px'
  }
  function mark(){
    for(const [i,b] of [...popup.children].entries()){
      b.classList.toggle('current',i===index)
      if(index===i)b.scrollIntoView({block:'nearest'})
    }
  }
  function blocks(term,offset,rect){
    const rows=commands.filter(([,icon,title,alias])=>(icon+title+alias).toLowerCase().includes(term.toLowerCase()))
    if(!rows.length)return hide()
    if(term!==query || mode!=='blocks')index=0
    query=term;trigger=offset
    mode='blocks'
    handle.hidden=true
    popup.replaceChildren()
    for(const [prefix,icon,title] of rows){
      const b=button('',title),symbol=document.createElement('span')
      symbol.textContent=icon
      b.append(symbol,title)
      b.onpointerenter=()=>{index=[...popup.children].indexOf(b);mark()}
      b.onclick=()=>{
        const count=trigger
        close()
        editor.convert(prefix,count)
      }
      popup.append(b)
    }
    position(rect)
    mark()
  }
  function update(typed=false){
    if(dragging || dismissed || !editor.enabled())return hide()
    const ctx=editor.context()
    if(!ctx || ctx.run.code)return hide()
    const el=document.activeElement
    const range=getSelection().getRangeAt(0)
    if(ctx.start===ctx.end){
      if(mode==='blocks' && !trigger)return
      const text=el.textContent
      if((typed===true || trigger) && movable(el) && ctx.start===text.length && /^\/[\p{L}\d]{0,14}$/u.test(text)){
        return blocks(text.slice(1),text.length,range.getBoundingClientRect())
      }
      return hide()
    }
    const rect=range.getBoundingClientRect()
    if(!rect.height)return hide()
    if(mode!=='inline')close()
    mode='inline'
    editor.anchor({x:rect.x,y:rect.y,width:rect.width,height:rect.height})
  }
  for(const el of [popup,handle]){
    el.addEventListener('mousedown',e=>e.preventDefault())
  }
  handle.onclick=()=>{
    if(!hovered?.isConnected)return close()
    const el=hovered
    el.focus({preventScroll:true})
    getSelection().collapse(el,0)
    blocks('',0,el.getBoundingClientRect())
  }
  document.addEventListener('pointermove',e=>{
    if(e.buttons || !editor.enabled() || mode || handle.contains(e.target))return
    const el=e.target.closest?.('[data-write]')
    if(movable(el)){
      const rect=el.getBoundingClientRect()
      hovered=el
      handle.hidden=false
      handle.style.left=Math.max(0,rect.left-handle.offsetWidth-2)+'px'
      handle.style.top=rect.top+Math.max(0,(parseFloat(getComputedStyle(el).lineHeight)-handle.offsetHeight)/2)+'px'
    }else if(hovered){
      const r=hovered.getBoundingClientRect()
      if(e.clientX<r.left-handle.offsetWidth-4 || e.clientX>r.right || e.clientY<r.top || e.clientY>r.bottom){
        handle.hidden=true;hovered=null
      }
    }
  })
  document.addEventListener('pointerdown',e=>{
    if(popup.contains(e.target)||handle.contains(e.target))return
    dragging=true;dismissed=false;close()
  })
  document.addEventListener('pointerup',()=>{
    if(dragging){dragging=false;update()}
  })
  document.addEventListener('pointercancel',()=>{dragging=false;close()})
  document.addEventListener('selectionchange',update)
  article.addEventListener('focusout',close)
  article.addEventListener('compositionstart',close)
  window.addEventListener('resize',close)
  window.addEventListener('scroll',close)
  window.addEventListener('blur',close)
  function key(event){
    if(!mode){dismissed=false;return false}
    if(event.key==='Escape'){
      dismissed=true;close()
      return true
    }
    if(mode!=='blocks')return false
    if(event.key==='Enter' && !event.shiftKey){popup.children[index]?.click();return true}
    if(['ArrowUp','ArrowDown'].includes(event.key)){
      const n=popup.children.length
      index=(index+n+(event.key==='ArrowDown'?1:-1))%n
      mark()
      return true
    }
    if(!trigger)hide()
    return false
  }
  return {key,reset(){dismissed=dragging=false;close()},changed(typed){dismissed=false;update(typed)}}
}
