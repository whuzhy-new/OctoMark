import {readingIcon} from './ReadingIcons.js'
import {tableMenu} from './TableMenu.js'
import {tableDrag} from './TableDrag.js'

const clamp=(n,low,high)=>Math.max(low,Math.min(high,n))
function inside(rect,x,y,padding){
  return x>=rect.left-padding && y>=rect.top-padding && x<=rect.right+padding && y<=rect.bottom+padding
}
function frame(el,x,y,width,height){
  Object.assign(el.style,{left:Math.round(x)+'px',top:Math.round(y)+'px',width:width+'px',height:height+'px'})
  el.hidden=false
}

// A single set of controls follows the pointed cell or keyboard focus.
// Keep it out of #paper, including temporary highlights and drag targets.
export function tableTools(article,editor){
  const root=document.documentElement
  const layer=document.createElement('div')
  layer.className='table-tools'
  layer.hidden=true
  document.body.append(layer)
  let cell=null,gap=null,scheduled=0,outline=null,selectedText=false
  function element(tag,cls){
    const el=document.createElement(tag)
    el.className=cls
    el.hidden=true
    layer.append(el)
    return el
  }
  function control(cls,icon,title,action){
    const b=element('button',cls)
    b.type='button';b.tabIndex=-1
    b.title=title
    b.setAttribute('aria-label',title)
    b.append(readingIcon(icon))
    if(action)b.onclick=()=>perform(action)
    return b
  }
  const shade=element('div','table-highlight')
  const line=element('div','table-marker')
  const row=control('row-grip','rowGrip','行操作，拖动移动行')
  const col=control('col-grip','colGrip','列操作，拖动移动列')
  const moreRow=control('add-row','add','在末尾添加行','row-end')
  const moreCol=control('add-col','add','在末尾添加列','col-end')
  const between=control('table-between','add','插入')
  const menu=tableMenu(perform,highlight)
  const drag=tableDrag({
    cell:()=>cell,open,perform,marker,highlight,refresh,
    start(){editor.closeOthers();gap=null;between.hidden=true}
  })
  for(const [grip,axis] of [[row,'row'],[col,'col']]){
    grip.setAttribute('aria-haspopup','menu')
    drag.bind(grip,axis)
    grip.onpointerenter=()=>{if(!menu.visible() && !drag.active())highlight(axis)}
    grip.onpointerleave=()=>{if(!menu.visible() && !drag.active())highlight(null)}
  }
  between.onclick=()=>{if(gap)perform(gap.action)}
  layer.onmousedown=e=>e.preventDefault()
  const focused=()=>document.activeElement?.closest('td,th')
  function close(){
    menu.close()
    highlight(null)
    marker(null)
    row.setAttribute('aria-expanded','false')
    col.setAttribute('aria-expanded','false')
  }
  const observer=new ResizeObserver(()=>{if(!drag.active())schedule()})
  function reset(){
    cancelAnimationFrame(scheduled);scheduled=0
    observer.disconnect()
    drag.cancel()
    close()
    cell=gap=null
    layer.hidden=true
  }
  function perform(action,value){
    const target=cell
    close()
    gap=null
    if(!target?.isConnected || !editor.enabled())return reset()
    if(!editor.perform(target,action,value))refresh()
  }
  function open(axis,button,point,keyboard){
    if(!cell?.isConnected || !editor.enabled())return
    editor.closeOthers()
    close()
    gap=null;between.hidden=true
    if(button){
      const r=button.getBoundingClientRect()
      point={x:axis==='row'?r.right+4:r.left,y:axis==='row'?r.top:r.bottom+4}
      button.setAttribute('aria-expanded','true')
    }
    menu.open(cell,axis,point,keyboard)
  }
  function highlight(axis){
    outline=axis
    if(!axis || !cell?.isConnected){shade.hidden=true;return}
    const box=cell.closest('.table-wrap').getBoundingClientRect(),rect=cell.getBoundingClientRect()
    const x=axis==='col'||axis==='cell',y=axis==='row'||axis==='cell'
    const left=x?Math.max(box.left,rect.left):box.left,top=Math.max(0,y?rect.top:box.top)
    const right=x?Math.min(box.right,rect.right):box.right,bottom=Math.min(innerHeight,y?rect.bottom:box.bottom)
    frame(shade,left,top,Math.max(0,right-left),Math.max(0,bottom-top))
  }
  function marker(axis,index){
    if(!axis || !cell?.isConnected){line.hidden=true;return}
    const table=cell.closest('table'),box=table.parentElement.getBoundingClientRect()
    if(axis==='row'){
      const y=index===table.rows.length?box.bottom:table.rows[index].getBoundingClientRect().top
      frame(line,box.left,y-1,box.width,2)
    }else{
      const cells=table.rows[0].cells
      const x=index===cells.length?cells[index-1].getBoundingClientRect().right:cells[index].getBoundingClientRect().left
      const top=Math.max(0,box.top)
      frame(line,clamp(x,box.left,box.right)-1,top,2,Math.min(innerHeight,box.bottom)-top)
    }
  }
  function show(target){
    if(!target || !editor.enabled() || !article.contains(target))return reset()
    if(cell!==target){
      if(cell?.closest('table')!==target.closest('table')){
        observer.disconnect()
        observer.observe(target.closest('table'))
      }
      cell=target
      gap=null
      marker(null)
      highlight(null)
    }
    refresh()
  }
  function refresh(){
    if(!cell?.isConnected || !editor.enabled())return reset()
    const rect=cell.getBoundingClientRect(),box=cell.closest('.table-wrap').getBoundingClientRect()
    layer.hidden=box.bottom<8 || box.top>innerHeight-8
    if(layer.hidden)return
    const top=Math.max(0,box.top),bottom=Math.min(innerHeight,box.bottom)
    const cx=(Math.max(rect.left,box.left)+Math.min(rect.right,box.right))/2
    const cy=(Math.max(rect.top,top)+Math.min(rect.bottom,bottom))/2
    const left=Math.max(0,box.left-20)
    const above=Math.max(1,box.top-20)
    frame(row,left,clamp(cy-14,top,bottom-28),18,28)
    frame(col,clamp(cx-14,box.left,box.right-28),above,28,18)
    row.hidden=rect.bottom<0 || rect.top>innerHeight
    col.hidden=rect.right<box.left || rect.left>box.right
    frame(moreCol,Math.min(innerWidth-20,box.right+1),(top+bottom)/2-10,20,20)
    frame(moreRow,box.left+(box.width-20)/2,box.bottom+1,20,20)
    moreRow.hidden=box.bottom>innerHeight-16
    between.hidden=!gap
    if(gap){
      const vertical=gap.axis==='row'
      frame(between,vertical?left:gap.at-10,vertical?gap.at-10:above,20,20)
      between.title=vertical?'在此插入行':'在此插入列'
      between.setAttribute('aria-label',between.title)
      if(vertical)row.hidden=true
      else col.hidden=true
    }
    if(outline)highlight(outline)
  }
  function schedule(){
    if(!scheduled && cell)scheduled=requestAnimationFrame(()=>{scheduled=0;refresh()})
  }

  // A plus at the actual seam adds a row/column there in one click.
  // Keep the entire cell interior available for text selection.
  function nearEdge(x,y){
    const rect=cell.getBoundingClientRect(),box=cell.closest('.table-wrap').getBoundingClientRect()
    let next=null
    if(x<box.left+24 && x>=box.left-22){
      const above=Math.abs(rect.top-y)<10,below=Math.abs(rect.bottom-y)<10
      if(above || below)next={axis:'row',at:above?rect.top:rect.bottom,
        index:cell.parentElement.rowIndex+Number(!above),action:above?'row-above':'row-below'}
    }
    if(!next && y<box.top+22 && y>=box.top-22){
      const left=Math.abs(rect.left-x)<10,right=Math.abs(rect.right-x)<10
      if(left || right)next={axis:'col',at:left?rect.left:rect.right,
        index:cell.cellIndex+Number(!left),action:left?'col-left':'col-right'}
    }
    if(next?.axis===gap?.axis && next?.index===gap?.index)return
    gap=next
    marker(gap?.axis,gap?.index)
    refresh()
  }
  function track(e){
    if(menu.visible() || drag.active() || layer.contains(e.target))return
    if(!editor.enabled() || root.hasAttribute('data-moving'))return reset()
    if(e.buttons)return
    const target=e.target.closest('td,th')
    if(target && article.contains(target)){
      if(cell!==target)show(target)
      nearEdge(e.clientX,e.clientY)
      return
    }
    if(cell?.isConnected && inside(cell.closest('.table-wrap').getBoundingClientRect(),e.clientX,e.clientY,25)){
      nearEdge(e.clientX,e.clientY)
      return
    }
    if(cell!==focused() || gap){marker(null);gap=null;show(focused())}
  }
  document.addEventListener('pointermove',track)
  document.addEventListener('pointerdown',e=>{
    // WebKit can extend the selection to the word under the pointer
    // before contextmenu. Only a pre-existing selection needs Copy etc.
    const target=e.target.closest('td,th')
    selectedText=!!target && !getSelection().isCollapsed && target.contains(getSelection().anchorNode)
    if(layer.contains(e.target) || menu.contains(e.target))return
    if(menu.visible() || drag.active())reset()
    if(cell && !e.target.closest('td,th'))reset()
  })
  article.addEventListener('focusin',e=>show(e.target.closest('td,th')))
  article.addEventListener('focusout',()=>{if(!menu.visible() && !drag.active())reset()})
  article.addEventListener('compositionstart',reset)
  article.addEventListener('compositionend',()=>queueMicrotask(()=>show(focused())))
  article.addEventListener('contextmenu',e=>{
    const target=e.target.closest('td,th')
    if(!target || !editor.enabled() || e.target.closest('a,img') || selectedText)return
    e.preventDefault()
    if(!getSelection().isCollapsed && target.contains(getSelection().anchorNode))getSelection().collapseToEnd()
    show(target)
    open('cell',null,{x:e.clientX,y:e.clientY})
  })
  window.addEventListener('keydown',e=>{
    if(e.isComposing || e.keyCode===229 || !editor.enabled())return
    if(menu.visible()){
      if(!menu.key(e)){
        close();refresh()
        if(e.key!=='Escape')return
      }
    }else if(e.key==='Escape' && drag.active()){
      drag.cancel();refresh()
    }else if((e.key==='Enter' && e.altKey && !e.ctrlKey && !e.metaKey || e.key==='F10' && e.shiftKey) && focused()){
      show(focused())
      const rect=cell.getBoundingClientRect()
      open('cell',null,{x:rect.left+8,y:rect.bottom},true)
    }else return
    e.preventDefault()
    e.stopImmediatePropagation()
  },true)
  function changed(e){
    if(drag.active() || e.target instanceof Node && menu.contains(e.target))return
    if(menu.visible())close()
    if(gap){gap=null;marker(null)}
    schedule()
  }
  window.addEventListener('scroll',changed,true)
  window.addEventListener('resize',changed)
  window.addEventListener('blur',reset)
  window.addEventListener('focus',()=>{if(focused())show(focused())})
  return {reset}
}
