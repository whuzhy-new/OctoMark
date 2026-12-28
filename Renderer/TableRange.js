import {tableMenu} from './TableMenu.js'
import {tableSelectionDrag} from './TableSelectionDrag.js'
import {combine,contains,indices} from './TableAreas.js'

// Preserve tabs, embedded line breaks and quotes when copying into a sheet.
function field(cell){
  const copy=cell.cloneNode(true)
  for(const br of copy.querySelectorAll('[data-cell-blank],[data-cell-end],.katex-html'))br.remove()
  for(const br of copy.querySelectorAll('br'))br.replaceWith('\n')
  const text=copy.textContent
  return /[\t\n"]/.test(text)?'"'+text.replaceAll('"','""')+'"':text
}

function createOverlay(){
  const overlay=document.createElement('div')
  overlay.className='table-area'
  const origin=document.createElement('div')
  origin.className='table-anchor'
  overlay.append(origin)
  overlay.hidden=true
  document.body.append(overlay)
  return overlay
}
function rectangle(a,b=a){
  const r=a.parentElement.rowIndex,other=b.parentElement.rowIndex
  return {top:Math.min(r,other),left:Math.min(a.cellIndex,b.cellIndex),
    rows:Math.abs(r-other)+1,cols:Math.abs(a.cellIndex-b.cellIndex)+1}
}

export function tableRange(article,editor){
  const root=document.documentElement
  const overlays=[createOverlay()]
  const menu=tableMenu(run,()=>{})
  let range=null,frame=0,secondary=false
  const drag=tableSelectionDrag({select,reset,writable:editor.writable,begin:editor.begin})
  function reset(){
    drag.end()
    clear()
  }
  function clear(){
    if(!range)return
    range=null
    cancelAnimationFrame(frame);frame=0
    menu.close()
    overlays[0].hidden=true
    for(const el of overlays.splice(1))el.remove()
    root.removeAttribute('data-table-range')
    editor.change(null)
  }
  function draw(){
    frame=0
    if(!range?.start.isConnected)return reset()
    const {table,areas,anchor}=range
    const box=table.parentElement.getBoundingClientRect()
    const first=anchor.getBoundingClientRect()
    const bounds=areas.map(({top,left,rows,cols})=>[
      table.rows[top].cells[left].getBoundingClientRect(),
      table.rows[top+rows-1].cells[left+cols-1].getBoundingClientRect()
    ])
    for(const el of overlays.splice(areas.length))el.remove()
    for(const [i,part] of areas.entries()){
      const overlay=overlays[i]??(overlays[i]=createOverlay())
      overlay.setAttribute('aria-label','已选 '+part.rows+' 行 '+part.cols+' 列')
      paint(overlay,box,first,...bounds[i])
    }
  }
  function paint(overlay,box,first,a,b){
    const origin=overlay.firstElementChild
    const x=Math.max(a.left,box.left),y=Math.max(a.top,0)
    const width=Math.min(b.right,box.right)-x,height=Math.min(b.bottom,innerHeight)-y
    overlay.hidden=width<=0 || height<=0
    if(overlay.hidden)return
    Object.assign(overlay.style,{left:x+'px',top:y+'px',width:width+'px',height:height+'px'})
    // Do not draw a false end to a range continuing beyond the viewport.
    overlay.style.setProperty('--sides',[y-a.top,b.right-x-width,b.bottom-y-height,x-a.left]
      .map(gap=>gap>1?'0':'2px').join(' '))
    origin.hidden=first.bottom<=y || first.top>=y+height || first.right<=x || first.left>=x+width
    Object.assign(origin.style,{left:first.left-x+'px',top:first.top-y+'px',width:first.width+'px',height:first.height+'px'})
  }
  function select(anchor,head,adjust){
    const table=anchor.closest('table')
    const box=rectangle(anchor,head)
    const areas=adjust?combine(adjust.base,box,adjust.remove):[box]
    if(!areas.length)return clear()
    menu.close()
    const {top,left,rows,cols}=areas[0],multi=areas.length>1
    const start=table.rows[top].cells[left],end=table.rows[top+rows-1].cells[left+cols-1]
    const fullWidth=areas.every(a=>a.cols===table.rows[0].cells.length)
    const fullHeight=areas.every(a=>a.rows===table.rows.length)
    const axis=fullWidth===fullHeight?null:fullWidth?'row':'col'
    if(adjust?.remove){
      anchor=head=start
      adjust=multi?{base:areas.slice(1)}:null
      if(!start.contains(document.activeElement))editor.begin(start)
    }
    range={anchor,head,start,end,table,left,top,rows,cols,axis,whole:fullWidth && fullHeight,areas,multi,adjust}
    root.setAttribute('data-table-range','')
    editor.change(axis && !multi?range:null)
    draw()
  }
  function inside(cell){
    if(!range || !cell || !range.table.contains(cell))return false
    const r=cell.parentElement.rowIndex,c=cell.cellIndex
    return range.areas.some(a=>contains(a,r,c))
  }
  function copy(){
    const {areas,table}=range
    const cols=indices(areas,'col')
    return indices(areas,'row').map(r=>{
      const parts=areas.filter(a=>r>=a.top && r<a.top+a.rows)
      return cols.map(c=>parts.some(a=>contains(a,r,c))?field(table.rows[r].cells[c]):'').join('\t')
    }).join('\n')
  }
  function run(action){
    if(!range || !editor.enabled())return reset()
    if(action==='cell-copy'){
      menu.close()
      editor.copy(copy())
      return
    }
    const {start,rows,cols,areas,multi}=range
    reset()
    editor.perform(start,action,multi?{areas}:{rows,cols})
  }
  function remove(){
    if(range.whole)run('delete-table')
    else if(range.axis)run(range.axis+'-delete')
    else run('cell-clear')
  }
  function dimensions(){
    if(!range.multi)return range
    const columns=indices(range.areas,'col')
    return {rows:indices(range.areas,'row').length,cols:columns.length,columns}
  }
  function open(point,keyboard=false){
    if(range)menu.open(range.start,'range',point,keyboard,dimensions())
  }
  function stop(event){
    event.preventDefault()
    event.stopImmediatePropagation()
  }
  window.addEventListener('pointerdown',event=>{
    secondary=false
    if(menu.contains(event.target))return
    if(range?.axis && event.target.closest('.table-tools .'+range.axis+'-grip')){
      menu.close()
      return
    }
    const cell=event.target.closest('td,th')
    if(event.button===2 || event.ctrlKey){
      if(inside(cell)){secondary=true;stop(event)}
      else reset()
      return
    }
    const anchor=range?.anchor??document.activeElement.closest('td,th')
    if(event.metaKey && !event.shiftKey && !event.altKey && event.button===0 && cell &&
       article.contains(cell) && editor.writable()){
      stop(event)
      const same=anchor && cell.closest('table').contains(anchor)
      const base=same?(range?.areas??(anchor===cell?[]:[rectangle(anchor)])):[]
      const adjust={base,remove:inside(cell)}
      if(!adjust.remove)editor.begin(cell)
      select(cell,cell,adjust)
      drag.start(event,cell,cell,adjust)
      return
    }
    if(event.shiftKey && event.button===0 && !event.metaKey && !event.altKey && anchor && cell &&
       cell!==anchor && anchor.closest('table').contains(cell) && article.contains(cell) && editor.enabled()){
      stop(event)
      const adjust=range?.adjust
      select(anchor,cell,adjust)
      drag.start(event,cell,anchor,adjust)
    }else {
      reset()
      if(cell && article.contains(cell) && event.button===0 && event.isPrimary &&
         !event.altKey && !event.metaKey && !event.shiftKey && event.pointerType!=='touch' &&
         !event.target.closest('button,input') && editor.writable())drag.start(event,cell)
    }
  },true)
  for(const type of ['pointerup','pointercancel'])window.addEventListener(type,()=>{secondary=false},true)
  // WebKit may extend its original text selection during mouseup, even
  // after pointer capture. Only one kind of selection should be active.
  function collapseText(){
    if(!range)return
    const s=getSelection()
    if(!s.isCollapsed && range.table.contains(s.anchorNode))s.collapse(s.anchorNode,s.anchorOffset)
  }
  document.addEventListener('selectionchange',collapseText)
  window.addEventListener('mouseup',collapseText,true)
  for(const type of ['mousedown','click']){
    window.addEventListener(type,e=>{
      if(range && inside(e.target.closest('td,th')))stop(e)
    },true)
  }
  window.addEventListener('contextmenu',e=>{
    if(!range || !inside(e.target.closest('td,th')))return
    stop(e)
    if(!getSelection().isCollapsed)getSelection().collapseToEnd()
    open({x:e.clientX,y:e.clientY})
  },true)
  window.addEventListener('keydown',e=>{
    if(!range || !editor.enabled() || e.isComposing || root.dataset.moving==='table')return
    if(menu.visible() && menu.key(e)){stop(e);return}
    const {anchor,head,table}=range
    const key=e.key.toLowerCase()
    if(e.key==='Escape'){
      if(menu.visible())menu.close()
      else reset()
    }else if(['Backspace','Delete'].includes(e.key))remove()
    else if(e.altKey && e.key==='Enter' || e.shiftKey && e.key==='F10'){
      const r=head.getBoundingClientRect()
      open({x:r.left,y:r.bottom},true)
    }else if((e.metaKey || e.ctrlKey) && (key==='c' || key==='x')){
      run('cell-copy')
      if(key==='x')run('cell-clear')
    }else if(e.shiftKey && e.key.startsWith('Arrow')){
      const r=head.parentElement.rowIndex+Number(key==='arrowdown')-Number(key==='arrowup')
      const c=head.cellIndex+Number(key==='arrowright')-Number(key==='arrowleft')
      const next=table.rows[r]?.cells[c]
      if(next){
        select(anchor,next,range.adjust)
        next.scrollIntoView({block:'nearest',inline:'nearest'})
      }
    }else {
      if(!['Shift','Control','Alt','Meta'].includes(e.key) && !((e.metaKey || e.ctrlKey) && key==='v'))reset()
      return
    }
    stop(e)
  },true)
  for(const type of ['copy','cut']){
    article.addEventListener(type,e=>{
      if(!range || !e.clipboardData)return
      stop(e)
      e.clipboardData.setData('text/plain',copy())
      if(type==='cut')run('cell-clear')
    },true)
  }
  article.addEventListener('paste',e=>{
    if(!range)return
    const text=e.clipboardData?.getData('text/plain')
    if(!text)return reset()
    stop(e)
    const {start,areas,multi}=range
    const {rows,cols}=dimensions()
    reset()
    editor.paste(start,text,rows,cols,multi?areas:null)
  },true)
  function changed(e){
    if(!range || e.target instanceof Node && menu.contains(e.target))return
    menu.close()
    if(!frame)frame=requestAnimationFrame(draw)
  }
  window.addEventListener('resize',changed)
  window.addEventListener('scroll',changed,true)
  window.addEventListener('blur',reset)
  // WebKit briefly refocuses the word under a secondary click. Do not
  // collapse a selection while the click is still in its own rectangle.
  article.addEventListener('focusout',()=>{
    if(range && !secondary)queueMicrotask(()=>{
      if(range && !inside(document.activeElement?.closest('td,th')) && !menu.visible())reset()
    })
  })
  article.addEventListener('compositionstart',reset)
  return {reset,open,blocksTools:()=>!!range && (!range.axis || range.multi)}
}
