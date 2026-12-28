import {readingIcon} from './ReadingIcons.js'
import {tableMenu} from './TableMenu.js'
import {tableEdges} from './TableEdges.js'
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
  let cell=null,group=null,scheduled=0,outline=null,selectedText=false,hasTables=false
  function element(tag,cls){
    const el=document.createElement(tag)
    el.className=cls
    el.hidden=true
    layer.append(el)
    return el
  }
  function control(cls,icon,title){
    const b=element('button',cls)
    b.type='button';b.tabIndex=-1
    b.title=title
    b.setAttribute('aria-label',title)
    b.append(readingIcon(icon))
    return b
  }
  const shade=element('div','table-highlight')
  const band=element('div','table-source')
  const line=element('div','table-marker')
  const row=control('row-grip','rowGrip','行操作，拖动移动行')
  const col=control('col-grip','colGrip','列操作，拖动移动列')
  const vRail=element('div','table-rail rows')
  const hRail=element('div','table-rail cols')
  const edges=tableEdges(layer,{
    enabled:()=>!menu.visible() && !drag.active() && editor.enabled(),
    marker,highlight,insert
  })
  const menu=tableMenu(perform,highlight)
  const drag=tableDrag(layer,{
    cell:()=>cell,open,perform,marker,highlight,refresh,
    count:axis=>group?.[axis+'s']??1,
    start(){editor.closeOthers();edges.clear()}
  })
  for(const [grip,axis] of [[row,'row'],[col,'col']]){
    grip.setAttribute('aria-haspopup','menu')
    drag.bind(grip,axis)
    grip.onpointerenter=()=>{if(!menu.visible() && !drag.active()){edges.clear();highlight(axis)}}
    grip.onpointerleave=()=>{if(!menu.visible() && !drag.active())highlight(null)}
  }
  layer.onmousedown=e=>e.preventDefault()
  const focused=()=>document.activeElement?.closest('td,th')
  function close(){
    menu.close()
    edges.clear()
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
    edges.reset()
    cell=null
    group=null
    layer.hidden=true
  }
  function setGroup(next){
    reset()
    if(!next)return
    group=next
    show(group.start)
  }
  function insert(axis,index){
    if(!cell?.isConnected)return
    const table=cell.closest('table')
    // Keep the orthogonal coordinate of the editing caret, even after
    // the pointer travels over other cells on the way to the margin.
    const origin=table.contains(focused())?focused():cell
    const row=axis==='row',items=row?table.rows:table.rows[0].cells
    const target=row?table.rows[Math.min(index,items.length-1)].cells[origin.cellIndex]:
      origin.parentElement.cells[Math.min(index,items.length-1)]
    perform(index===items.length?axis+'-end':row?'row-above':'col-left',null,target)
  }
  function perform(action,value,target=cell){
    close()
    if(!target?.isConnected || !editor.enabled())return reset()
    if(!editor.perform(target,action,value))refresh()
  }
  function open(axis,button,point,keyboard){
    if(!cell?.isConnected || !editor.enabled())return
    editor.closeOthers()
    close()
    if(button){
      const r=button.getBoundingClientRect()
      point={x:axis==='row'?r.right+4:r.left,y:axis==='row'?r.top:r.bottom+4}
      if(group)return editor.openGroup(point)
      button.setAttribute('aria-expanded','true')
    }
    menu.open(cell,axis,point,keyboard)
  }
  function highlight(axis){
    outline=axis
    if(!axis || !cell?.isConnected || (group && !drag.moving())){
      shade.hidden=band.hidden=true
      return
    }
    const box=cell.closest('.table-wrap').getBoundingClientRect(),rect=cell.getBoundingClientRect()
    const end=group?group.end.getBoundingClientRect():rect
    const x=axis==='col'||axis==='cell',y=axis==='row'||axis==='cell'
    const left=x?Math.max(box.left,rect.left):box.left,top=Math.max(0,y?rect.top:box.top)
    const right=x?Math.min(box.right,end.right):box.right,bottom=Math.min(innerHeight,y?end.bottom:box.bottom)
    const width=Math.max(0,right-left),height=Math.max(0,bottom-top)
    frame(shade,left,top,width,height)
    if(drag.moving()){
      rails(box)
      if(axis==='row')frame(band,box.left-10,top,10,height)
      else frame(band,left,Math.max(0,box.top-10),width,10)
      band.hidden=!width || !height
    }else band.hidden=true
  }
  function marker(axis,index){
    if(!axis || !cell?.isConnected){line.hidden=true;return}
    const table=cell.closest('table'),box=table.parentElement.getBoundingClientRect()
    if(axis==='row'){
      const y=index===table.rows.length?box.bottom:table.rows[index].getBoundingClientRect().top
      frame(line,box.left,y-1,box.width,2)
      return y
    }else{
      const cells=table.rows[0].cells
      const x=clamp(index===cells.length?cells[index-1].getBoundingClientRect().right:cells[index].getBoundingClientRect().left,box.left,box.right)
      const top=Math.max(0,box.top)
      frame(line,x-1,top,2,Math.max(0,Math.min(innerHeight,box.bottom)-top))
      return x
    }
  }
  function show(target){
    if(!target || !editor.enabled() || !article.contains(target))return reset()
    if(cell!==target){
      if(cell?.closest('table')!==target.closest('table')){
        edges.reset()
        observer.disconnect()
        observer.observe(target.closest('table'))
      }
      edges.clear()
      cell=target
      marker(null)
      highlight(null)
    }
    refresh()
  }
  function rails(box){
    const top=Math.max(0,box.top),bottom=Math.min(innerHeight,box.bottom)
    frame(vRail,box.left-10,top,10,Math.max(0,bottom-top))
    frame(hRail,box.left,Math.max(0,box.top-10),box.width,10)
    vRail.hidden=group?.axis==='col' || bottom<=top
    hRail.hidden=group?.axis==='row' || bottom<=top
  }
  function refresh(force=false){
    if(!cell?.isConnected || !editor.enabled())return reset()
    if(drag.moving())return drag.update()
    const rect=cell.getBoundingClientRect(),box=cell.closest('.table-wrap').getBoundingClientRect()
    layer.hidden=box.bottom<8 || box.top>innerHeight-8
    if(layer.hidden)return
    const top=Math.max(0,box.top),bottom=Math.min(innerHeight,box.bottom)
    rails(box)
    const end=group?group.end.getBoundingClientRect():rect
    const r1=Math.max(top,rect.top),r2=Math.min(bottom,end.bottom)
    const c1=Math.max(box.left,rect.left),c2=Math.min(box.right,end.right)
    frame(row,box.left-10,r1,10,Math.max(0,r2-r1))
    frame(col,c1,Math.max(0,box.top-10),Math.max(0,c2-c1),10)
    row.hidden=vRail.hidden || r2-r1<12
    col.hidden=hRail.hidden || c2-c1<12
    if(!group)edges.layout(cell.closest('table'),box,Math.max(12,box.left-16),Math.max(12,box.top-16),force)
    if(outline)highlight(outline)
  }
  function schedule(){
    if(!scheduled && cell)scheduled=requestAnimationFrame(()=>{scheduled=0;refresh(true)})
  }

  function nearEdge(x,y){
    const r=cell.getBoundingClientRect(),box=cell.closest('.table-wrap').getBoundingClientRect()
    if(x<=box.left+9 && x>=box.left-26){
      if(Math.abs(r.top-y)<10)return edges.near('row',cell.parentElement.rowIndex)
      if(Math.abs(r.bottom-y)<10)return edges.near('row',cell.parentElement.rowIndex+1)
    }
    if(y<=box.top+9 && y>=box.top-26){
      if(Math.abs(r.left-x)<10)return edges.near('col',cell.cellIndex)
      if(Math.abs(r.right-x)<10)return edges.near('col',cell.cellIndex+1)
    }
    edges.clear()
  }
  // Entering from the margin should work without first moving over a cell.
  function beside(x,y){
    const right=document.elementFromPoint(x+30,y)?.closest('td,th')
    if(right && x<right.closest('.table-wrap').getBoundingClientRect().left)return right
    const below=document.elementFromPoint(x,y+30)?.closest('td,th')
    if(below && y<below.closest('.table-wrap').getBoundingClientRect().top)return below
  }
  function track(e){
    if(!hasTables || group || menu.visible() || drag.active() || layer.contains(e.target))return
    if(!editor.enabled() || root.hasAttribute('data-moving')){if(cell)reset();return}
    if(e.buttons)return
    const target=e.target.closest('td,th')??beside(e.clientX,e.clientY)
    if(target && article.contains(target)){
      if(cell!==target)show(target)
      nearEdge(e.clientX,e.clientY)
      return
    }
    if(cell?.isConnected && inside(cell.closest('.table-wrap').getBoundingClientRect(),e.clientX,e.clientY,25)){
      nearEdge(e.clientX,e.clientY)
      return
    }
    edges.clear()
    if(cell && cell!==focused())show(focused())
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
  article.addEventListener('focusin',e=>{if(!group)show(e.target.closest('td,th'))})
  article.addEventListener('focusout',()=>{if(!group && !menu.visible() && !drag.active())reset()})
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
    if(drag.active()){
      if(e.key==='Escape'){drag.cancel();refresh(true)}
      else if(!drag.moving())return
    }else if(menu.visible()){
      if(e.key==='Backspace' || e.key==='Delete'){
        const table=cell.closest('table')
        if(row.getAttribute('aria-expanded')==='true')perform(table.rows.length===1?'delete-table':'row-delete')
        else if(col.getAttribute('aria-expanded')==='true')perform(table.rows[0].cells.length===1?'delete-table':'col-delete')
        else perform('cell-clear')
      }else if(!menu.key(e)){
        close();refresh()
        if(e.key!=='Escape')return
      }
    }else if((e.key==='Enter' && e.altKey && !e.ctrlKey && !e.metaKey || e.key==='F10' && e.shiftKey) && focused()){
      show(focused())
      const rect=cell.getBoundingClientRect()
      open('cell',null,{x:rect.left+8,y:rect.bottom},true)
    }else return
    e.preventDefault()
    e.stopImmediatePropagation()
  },true)
  function changed(e){
    if(e.target instanceof Node && menu.contains(e.target))return
    if(drag.active()){schedule();return}
    if(menu.visible())close()
    edges.clear()
    schedule()
  }
  window.addEventListener('scroll',changed,true)
  window.addEventListener('resize',changed)
  window.addEventListener('blur',reset)
  window.addEventListener('focus',()=>{if(focused())show(focused())})
  return {reset,setGroup,mount(){reset();hasTables=!!article.querySelector('table')}}
}
