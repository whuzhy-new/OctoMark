import {scrollTable} from './TableDrag.js'

// Pointer capture, embedded links and the edge controls can all change the
// event target. Use the actual grid boundaries, including variable row heights.
function hit(items,coordinate,edge){
  let lo=0,hi=items.length-1
  while(lo<hi){
    const mid=(lo+hi)>>1
    if(coordinate<items[mid].getBoundingClientRect()[edge])hi=mid
    else lo=mid+1
  }
  return items[lo]
}
function cellAt({table,area,x,y}){
  const box=area.getBoundingClientRect()
  const px=Math.max(box.left+1,Math.min(box.right-1,x))
  const py=Math.max(0,Math.min(innerHeight-1,y))
  return hit(hit(table.rows,py,'bottom').cells,px,'right')
}

export function tableSelectionDrag(editor){
  const root=document.documentElement
  let press=null,frame=0,ignoreClick=false
  function start(e,cell,anchor=cell,adjust){
    const table=cell.closest('table')
    press={id:e.pointerId,table,area:table.parentElement,anchor,cell,x:e.clientX,y:e.clientY,adjust}
    if(adjust)ignoreClick=true
  }
  function end(){
    const last=press
    press=null
    cancelAnimationFrame(frame);frame=0
    if(!last?.moving)return
    root.removeAttribute('data-selecting-cells')
    if(last.table.hasPointerCapture(last.id))last.table.releasePointerCapture(last.id)
  }
  function cancel(){
    const active=press?.moving
    end()
    if(active)editor.reset()
  }
  function update(head=cellAt(press)){
    if(head===press.head)return
    press.head=head
    editor.select(press.anchor,head,press.adjust)
  }
  function scroll(){
    frame=0
    if(!press?.moving)return
    if(!press.table.isConnected)return cancel()
    const moved=scrollTable(press.area,press.x,press.y)
    // WebKit can finish scrolling the original text selection between
    // animation frames. Hit-test again even at the final scroll position.
    update()
    if(moved)frame=requestAnimationFrame(scroll)
  }
  function move(e){
    if(!press || e.pointerId!==press.id)return
    if(!press.table.isConnected || !editor.writable())return cancel()
    const x=e.clientX,y=e.clientY
    if(!press.moving){
      if(Math.hypot(x-press.x,y-press.y)<4)return
      const head=cellAt({...press,x,y})
      // A drag within one cell remains a normal text selection. Once the
      // pointer crosses a grid line it can shrink back to a one-cell range.
      if(head===press.cell)return
      press.moving=true
      ignoreClick=true
      root.setAttribute('data-selecting-cells','')
      press.table.setPointerCapture(press.id)
      if(!press.adjust)editor.begin(press.anchor)
    }
    e.preventDefault()
    e.stopImmediatePropagation()
    press.x=x;press.y=y
    update()
    if(!frame)frame=requestAnimationFrame(scroll)
  }
  window.addEventListener('pointerdown',()=>{ignoreClick=false;end()},true)
  window.addEventListener('pointermove',move,true)
  window.addEventListener('pointerup',e=>{
    if(press?.id!==e.pointerId)return
    if(press.moving)move(e)
    end()
  },true)
  window.addEventListener('pointercancel',cancel,true)
  window.addEventListener('scroll',()=>{
    if(press?.moving && !frame)frame=requestAnimationFrame(scroll)
  },true)
  window.addEventListener('lostpointercapture',e=>{
    if(press?.moving && e.target===press.table && e.pointerId===press.id)cancel()
  },true)
  window.addEventListener('blur',cancel)
  window.addEventListener('dragstart',e=>{
    if(press?.table.contains(e.target))e.preventDefault()
  },true)
  for(const name of ['mousemove','selectstart','click']){
    window.addEventListener(name,e=>{
      if(name==='click'?ignoreClick && e.detail>0:press?.moving){
        e.preventDefault()
        e.stopImmediatePropagation()
      }
    },true)
  }
  return {start,end}
}
