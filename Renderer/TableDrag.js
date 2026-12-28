// A grip is also a menu button. Delay the move until the pointer has
// travelled four points. A cancelled drag must not turn into a click.
export function tableDrag(editor){
  let press,frame=0
  function target(){
    if(!press?.moving)return
    const {x,y,axis,cell}=press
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
    const to=lo>from?lo-1:lo
    const outside=x<0 || x>=innerWidth || y<0 || y>=innerHeight ||
      (vertical?(x<box.left-44 || x>box.right+44):(y<box.top-44 || y>box.bottom+44) && box.top>=0)
    press.to=outside || to===from?null:to
    editor.highlight(axis)
    editor.marker(press.to===null?null:axis,lo)
  }
  function scroll(){
    frame=0
    if(!press?.moving)return
    const {x,y,cell,axis}=press
    if(x<0 || x>=innerWidth || y<0 || y>=innerHeight)return
    const area=cell.closest('.table-wrap')
    const rect=area.getBoundingClientRect()
    const vertical=axis==='row'
    const offset=vertical?y:x-rect.left
    const size=vertical?innerHeight:rect.width
    const edge=Math.min(36,size/5)
    const delta=Math.min(0,offset-edge)+Math.max(0,offset-size+edge)
    if(!delta)return
    const before=vertical?scrollY:area.scrollLeft
    const amount=Math.sign(delta)*Math.min(20,Math.ceil(Math.abs(delta)/2))
    if(vertical)window.scrollBy(0,amount)
    else area.scrollLeft+=amount
    if((vertical?scrollY:area.scrollLeft)!==before){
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
      press={id:e.pointerId,x:e.clientX,y:e.clientY,axis,button,cell}
      button.setPointerCapture(press.id)
    }
    button.onpointermove=e=>{
      if(press?.id!==e.pointerId)return
      if(!press.moving){
        if(Math.hypot(e.clientX-press.x,e.clientY-press.y)<4)return
        document.documentElement.dataset.moving='table'
        press.moving=true
        editor.start()
      }
      press.x=e.clientX;press.y=e.clientY
      target()
      if(!frame)frame=requestAnimationFrame(scroll)
    }
    button.onpointerup=e=>{
      if(press?.id!==e.pointerId)return
      const {moving,to}=press
      cancel()
      if(!moving)editor.open(axis,button)
      else if(to!=null)editor.perform(axis+'-move',to)
      else editor.refresh()
    }
    button.onpointercancel=button.onlostpointercapture=()=>{
      if(press){cancel();editor.refresh()}
    }
    button.onclick=e=>{if(e.detail===0)editor.open(axis,button)}
  }
  return {bind,cancel,active:()=>!!press,moving:()=>!!press?.moving}
}
