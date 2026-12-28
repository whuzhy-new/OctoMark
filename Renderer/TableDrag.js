// Selection can reach both edges at once. Reordering only scrolls along
// the moving axis. Stop once the first or last grid line is in view.
export function scrollTable(area,x,y,axis){
  const box=area.getBoundingClientRect()
  function speed(offset,size){
    const edge=Math.min(36,size/5)
    const delta=Math.min(0,offset-edge)+Math.max(0,offset-size+edge)
    return Math.sign(delta)*Math.min(20,Math.ceil(Math.abs(delta)/2))
  }
  const left=area.scrollLeft,top=scrollY
  if(axis!=='row'){
    const dx=speed(x-box.left,box.width)
    if(dx)area.scrollLeft+=dx
  }
  if(axis!=='col'){
    const dy=speed(y,innerHeight)
    const amount=dy<0?Math.max(dy,Math.min(0,box.top-12)):
      Math.min(dy,Math.max(0,box.bottom-innerHeight+12))
    if(amount)window.scrollBy(0,amount)
  }
  return left!==area.scrollLeft || top!==scrollY
}

// A grip is also a menu button. Delay the move until the pointer has
// travelled four points. A cancelled drag must not turn into a click.
export function tableDrag(layer,editor){
  const card=document.createElement('div')
  card.className='table-drag-preview'
  card.setAttribute('aria-hidden','true')
  card.hidden=true
  layer.append(card)
  let press,frame=0
  function begin(){
    const {axis,count}=press
    document.documentElement.dataset.moving='table'
    press.moving=true
    editor.start()
    card.dataset.axis=axis
    card.textContent='共 '+count+(axis==='row'?' 行':' 列')
    card.hidden=false
    press.width=card.offsetWidth
    press.height=card.offsetHeight
  }
  // Track the pointer without covering the insertion line or leaving the
  // window. Only the initial appearance animates, never the tracking itself.
  function place(cursor,size,limit,line){
    const after=cursor+14,before=cursor-14-size
    const fits=p=>p>=6 && p+size<=limit-6 && (line==null || line<p-4 || line>p+size+4)
    if(fits(after))return after
    if(fits(before))return before
    const fallback=line!=null && line>cursor?line+6:before
    return Math.max(6,Math.min(limit-size-6,fallback))
  }
  function target(){
    if(!press?.moving)return
    const {x,y,axis,cell,count}=press
    if(!cell.isConnected)return cancel()
    const table=cell.closest('table'),box=table.parentElement.getBoundingClientRect()
    const vertical=axis==='row'
    const items=vertical?table.rows:table.rows[0].cells
    const coord=vertical?y:x
    const from=vertical?cell.parentElement.rowIndex:cell.cellIndex
    let lo=0,hi=items.length
    while(lo<hi){
      const mid=(lo+hi)>>1
      const r=items[mid].getBoundingClientRect()
      const edge=vertical?(r.top+r.bottom)/2:(r.left+r.right)/2
      if(coord<edge)hi=mid
      else lo=mid+1
    }
    press.outside=x<0 || x>=innerWidth || y<0 || y>=innerHeight ||
      (vertical?(x<box.left-44 || x>box.right+44):(y<box.top-44 || y>box.bottom+44))
    press.to=press.outside || (lo>=from && lo<=from+count)?null:lo>from?lo-count:lo
    editor.highlight(axis)
    const line=editor.marker(press.to===null?null:axis,lo)
    const left=place(x,press.width,innerWidth,vertical?null:line)
    const top=place(y,press.height,innerHeight,vertical?line:null)
    card.style.transform='translate3d('+Math.round(left)+'px,'+Math.round(top)+'px,0)'
    card.classList.toggle('outside',press.outside)
  }
  function scroll(){
    frame=0
    if(!press?.moving || press.outside)return
    const {x,y,cell,axis}=press
    if(cell.isConnected && scrollTable(cell.closest('.table-wrap'),x,y,axis)){
      target()
      frame=requestAnimationFrame(scroll)
    }
  }
  function cancel(){
    if(!press)return
    const {button,id,moving}=press
    press=null
    if(button.hasPointerCapture(id))button.releasePointerCapture(id)
    if(moving){
      card.hidden=true
      delete document.documentElement.dataset.moving
      editor.marker(null)
      editor.highlight(null)
    }
    cancelAnimationFrame(frame)
    frame=0
  }
  function bind(button,axis){
    button.onpointerdown=e=>{
      if(e.button!==0 || !e.isPrimary || press)return
      const cell=editor.cell()
      if(!cell)return
      press={id:e.pointerId,x:e.clientX,y:e.clientY,axis,button,cell,count:editor.count(axis)}
      button.setPointerCapture(press.id)
    }
    button.onpointermove=e=>{
      if(press?.id!==e.pointerId)return
      if(!press.moving){
        if(Math.hypot(e.clientX-press.x,e.clientY-press.y)<4)return
        begin()
      }
      press.x=e.clientX;press.y=e.clientY
      target()
      if(!frame)frame=requestAnimationFrame(scroll)
    }
    button.onpointerup=e=>{
      if(press?.id!==e.pointerId)return
      if(press.moving){
        press.x=e.clientX;press.y=e.clientY
        target()
        if(!press)return
      }
      const {moving,to,count}=press
      cancel()
      if(!moving)editor.open(axis,button)
      else if(to!=null)editor.perform(axis+'-move',{to,[axis+'s']:count})
      else editor.refresh()
    }
    button.onpointercancel=button.onlostpointercapture=()=>{
      if(press){cancel();editor.refresh()}
    }
    button.onclick=e=>{if(e.detail===0)editor.open(axis,button)}
  }
  return {bind,cancel,update:target,active:()=>!!press,moving:()=>!!press?.moving}
}
