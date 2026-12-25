// A list contributes one position per visible item. Its first paragraph and
// the marker represent the same source row. Tables keep their scrolling box.
function unit(el){
  if(el.matches('.table-wrap'))return el.firstElementChild
  if(!el.hasAttribute('data-line') || el.matches('ul,ol'))return
  const parent=el.parentElement
  if(el.matches('li')){
    const container=parent.parentElement
    if(container?.dataset.line===el.dataset.line)return
    return el
  }
  if(parent.matches('#paper,.table-wrap'))return el
  if(parent.matches('li,blockquote') && el.dataset.line!==parent.dataset.line)return el
}
export function blockAt(node,article){
  for(let el=node;el && el!==article;el=el.parentElement){
    const block=unit(el)
    if(block)return block
  }
}
const frameOf=el=>el.matches('table')?el.parentElement:el
export function blockRect(el){
  const box=frameOf(el).getBoundingClientRect()
  const left=el.matches('li')?el.parentElement.getBoundingClientRect().left:box.left
  return {left,right:box.right,top:box.top,bottom:box.bottom}
}

function layout(article){
  const blocks=[]
  for(const el of article.querySelectorAll('[data-line]')){
    if(unit(el)!==el || !el.getClientRects().length)continue
    const prev=blocks.at(-1)
    if(prev?.el.contains(el) && prev.el.dataset.line===el.dataset.line)continue
    const {left,top,bottom}=blockRect(el)
    // Container boxes include their descendants. Count just the visible
    // lead-in above the next child for hit testing, but move the whole subtree.
    if(prev?.el.contains(el)){
      const lead=prev.el.firstElementChild
      const end=lead?.matches('p')?lead.getBoundingClientRect().bottom:top
      prev.bottom=Math.min(prev.bottom,top+scrollY,end+scrollY)
    }
    blocks.push({el,left,top:top+scrollY,bottom:bottom+scrollY})
  }
  return blocks
}

// Keep the source and selection untouched until the pointer is released.
// Pointer capture also lets the gutter and the space below the paper be targets.
export function readingDrag(article,handle,editor,hovered,close){
  const line=document.createElement('div')
  const preview=document.createElement('div')
  line.className='block-drop'
  preview.className='block-preview'
  for(const el of [line,preview]){
    el.setAttribute('aria-hidden','true')
    el.hidden=true
    document.body.append(el)
  }
  let press=null,frame=0,swallow=false
  function locate(){
    const {blocks,origin,x,y}=press
    let a=0,b=blocks.length
    while(a<b){
      const mid=(a+b)>>1,rect=blocks[mid]
      if(y+scrollY<(rect.top+rect.bottom)/2)b=mid
      else a=mid+1
    }
    const above=blocks[a-1],below=blocks[a]
    const adjacent=press.members.some(el=>above && el.contains(above.el) || below && el.contains(below.el))
    const outside=x<0 || x>=innerWidth || y<0 || y>=innerHeight
    press.drop=outside || adjacent?null:{above:above?.el,below:below?.el}
    line.hidden=!press.drop
    if(press.drop){
      const pos=!above?below.top-7:!below?above.bottom+7:(above.bottom+below.top)/2
      const sameList=origin.matches('li') && above?.el.parentElement===origin.parentElement
      const left=Math.max(below?.left??press.paper.left,sameList?above.left:press.paper.left)
      line.style.left=left+'px'
      line.style.width=press.paper.right-left+'px'
      line.style.top=Math.round(pos-scrollY-1)+'px'
    }
    const left=Math.max(4,Math.min(innerWidth-preview.offsetWidth-4,x+14))
    const top=y+preview.offsetHeight+20<innerHeight?y+14:y-preview.offsetHeight-14
    preview.style.transform='translate('+left+'px,'+top+'px)'
  }
  function scroll(){
    frame=0
    const {x,y}=press
    if(x<0 || x>=innerWidth || y<0 || y>=innerHeight)return
    const edge=Math.min(44,innerHeight/6)
    const dy=Math.min(0,y-edge)+Math.max(0,y-innerHeight+edge)
    if(!dy)return
    const before=scrollY
    window.scrollBy(0,Math.sign(dy)*Math.ceil(Math.abs(dy)*.4))
    if(scrollY!==before){
      locate()
      frame=requestAnimationFrame(scroll)
    }
  }
  function start(){
    const origin=press.el,blocks=layout(article)
    if(!blocks.some(b=>b.el===origin))return cancel()
    const members=editor.dragGroup(origin)
    Object.assign(press,{blocks,origin,members,paper:article.getBoundingClientRect()})
    swallow=true
    for(const el of members)frameOf(el).classList.add('block-moving')
    document.documentElement.dataset.moving=''
    close()
    const body=origin.matches('figure')?origin.querySelector('code'):origin
    preview.textContent=members.length>1?members.length+' 个内容块':body?.textContent.trim().slice(0,100) || origin.querySelector('img')?.alt ||
      (origin.matches('hr')?'────':origin.querySelector('img')?'图片':'空段落')
    preview.hidden=false
  }
  function cancel(){
    if(!press)return
    const {id,members,blocks}=press
    press=null
    cancelAnimationFrame(frame)
    frame=0
    if(handle.hasPointerCapture(id))handle.releasePointerCapture(id)
    if(blocks){
      for(const el of members)frameOf(el)?.classList.remove('block-moving')
      delete document.documentElement.dataset.moving
      line.hidden=preview.hidden=true
      preview.textContent=''
    }
  }
  handle.addEventListener('pointerdown',e=>{
    if(e.button!==0 || !e.isPrimary || press)return
    swallow=false
    const el=hovered()
    if(!el?.isConnected || el.hasAttribute('data-draft') || !editor.enabled())return
    press={el,id:e.pointerId,x:e.clientX,y:e.clientY}
    handle.setPointerCapture(e.pointerId)
  })
  handle.addEventListener('pointermove',e=>{
    if(e.pointerId!==press?.id)return
    if(!press.blocks){
      if(Math.hypot(e.clientX-press.x,e.clientY-press.y)<4)return
      start()
      if(!press)return
    }
    press.x=e.clientX
    press.y=e.clientY
    locate()
    if(!frame)frame=requestAnimationFrame(scroll)
  })
  handle.addEventListener('pointerup',e=>{
    if(e.pointerId!==press?.id)return
    if(press.blocks){
      press.x=e.clientX
      press.y=e.clientY
      locate()
    }
    const {members,drop}=press
    cancel()
    if(drop && editor.enabled())editor.moveBlock(members[0],drop.above,drop.below,members.at(-1))
  })
  handle.addEventListener('click',e=>{
    if(swallow && e.detail){e.preventDefault();e.stopImmediatePropagation()}
  },true)
  handle.addEventListener('lostpointercapture',cancel)
  handle.addEventListener('pointercancel',cancel)
  document.addEventListener('keydown',e=>{
    if(!press)return
    if(e.key==='Escape'){
      swallow=true
      e.preventDefault()
      e.stopImmediatePropagation()
    }
    cancel()
  },true)
  window.addEventListener('scroll',()=>{if(press?.blocks)locate()},{passive:true})
  return {cancel,active:()=>!!press}
}
