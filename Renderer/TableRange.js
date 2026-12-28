import {tableMenu} from './TableMenu.js'

// Shift-click is a rectangular selection. A normal drag still selects text
// through the document, including across table and paragraph boundaries.
function field(cell){
  const copy=cell.cloneNode(true)
  for(const br of copy.querySelectorAll('[data-cell-blank],[data-cell-end],.katex-html'))br.remove()
  for(const br of copy.querySelectorAll('br'))br.replaceWith('\n')
  const text=copy.textContent
  return /[\t\n"]/.test(text)?'"'+text.replaceAll('"','""')+'"':text
}

export function tableRange(article,editor){
  const root=document.documentElement
  const overlay=document.createElement('div')
  overlay.className='table-area'
  overlay.hidden=true
  document.body.append(overlay)
  const menu=tableMenu(run,()=>{})
  let range=null,frame=0,secondary=false
  function reset(){
    if(!range)return
    range=null
    cancelAnimationFrame(frame);frame=0
    menu.close()
    overlay.hidden=true
    root.removeAttribute('data-table-range')
  }
  function draw(){
    frame=0
    if(!range?.start.isConnected)return reset()
    const {table,start,end}=range
    const a=start.getBoundingClientRect(),b=end.getBoundingClientRect()
    const box=table.parentElement.getBoundingClientRect()
    const x=Math.max(a.left,box.left),y=Math.max(a.top,0)
    const width=Math.min(b.right,box.right)-x,height=Math.min(b.bottom,innerHeight)-y
    overlay.hidden=width<=0 || height<=0
    Object.assign(overlay.style,{left:x+'px',top:y+'px',width:width+'px',height:height+'px'})
  }
  function select(anchor,head){
    const table=anchor.closest('table')
    const top=Math.min(anchor.parentElement.rowIndex,head.parentElement.rowIndex)
    const bottom=Math.max(anchor.parentElement.rowIndex,head.parentElement.rowIndex)
    const left=Math.min(anchor.cellIndex,head.cellIndex),right=Math.max(anchor.cellIndex,head.cellIndex)
    menu.close()
    editor.closeOthers()
    const start=table.rows[top].cells[left],end=table.rows[bottom].cells[right]
    range={anchor,head,start,end,table,left,top,rows:bottom-top+1,cols:right-left+1}
    root.setAttribute('data-table-range','')
    overlay.setAttribute('aria-label','已选 '+range.rows+' 行 '+range.cols+' 列')
    draw()
  }
  function inside(cell){
    if(!range || !cell || !range.table.contains(cell))return false
    const {top,left,rows,cols}=range
    const r=cell.parentElement.rowIndex,c=cell.cellIndex
    return r>=top && r<top+rows && c>=left && c<left+cols
  }
  function copy(){
    const {top,left,rows,cols,table}=range
    return Array.from({length:rows},(_,r)=>Array.from({length:cols},(_,c)=>
      field(table.rows[top+r].cells[left+c])).join('\t')).join('\n')
  }
  function run(action){
    if(!range || !editor.enabled())return reset()
    if(action==='cell-copy'){
      menu.close()
      editor.copy(copy())
      return
    }
    const {start,rows,cols}=range
    reset()
    editor.perform(start,action,{rows,cols})
  }
  function remove(){
    const {table,rows,cols}=range
    const fullWidth=cols===table.rows[0].cells.length,fullHeight=rows===table.rows.length
    if(fullWidth && fullHeight)run('delete-table')
    else if(fullWidth)run('row-delete')
    else if(fullHeight)run('col-delete')
    else run('cell-clear')
  }
  function stop(event){
    event.preventDefault()
    event.stopImmediatePropagation()
  }
  window.addEventListener('pointerdown',event=>{
    secondary=false
    if(menu.contains(event.target))return
    const cell=event.target.closest('td,th')
    if(event.button===2 || event.ctrlKey){
      if(inside(cell)){secondary=true;stop(event)}
      else reset()
      return
    }
    const anchor=range?.anchor??document.activeElement.closest('td,th')
    if(event.shiftKey && event.button===0 && !event.metaKey && !event.altKey && anchor && cell &&
       cell!==anchor && anchor.closest('table').contains(cell) && article.contains(cell) && editor.enabled()){
      stop(event)
      select(anchor,cell)
    }else reset()
  },true)
  for(const type of ['pointerup','pointercancel'])window.addEventListener(type,()=>{secondary=false},true)
  for(const type of ['mousedown','click']){
    window.addEventListener(type,e=>{
      if(range && inside(e.target.closest('td,th')))stop(e)
    },true)
  }
  window.addEventListener('contextmenu',e=>{
    if(!range || !inside(e.target.closest('td,th')))return
    stop(e)
    if(!getSelection().isCollapsed)getSelection().collapseToEnd()
    menu.open(range.start,'range',{x:e.clientX,y:e.clientY},false,range)
  },true)
  window.addEventListener('keydown',e=>{
    if(!range || !editor.enabled() || e.isComposing)return
    if(menu.visible() && menu.key(e)){stop(e);return}
    const {anchor,head,table}=range
    const key=e.key.toLowerCase()
    if(e.key==='Escape'){
      if(menu.visible())menu.close()
      else reset()
    }else if(['Backspace','Delete'].includes(e.key))remove()
    else if(e.altKey && e.key==='Enter' || e.shiftKey && e.key==='F10'){
      const r=head.getBoundingClientRect()
      menu.open(range.start,'range',{x:r.left,y:r.bottom},true,range)
    }else if((e.metaKey || e.ctrlKey) && (key==='c' || key==='x')){
      run('cell-copy')
      if(key==='x')run('cell-clear')
    }else if(e.shiftKey && e.key.startsWith('Arrow')){
      const r=head.parentElement.rowIndex+Number(key==='arrowdown')-Number(key==='arrowup')
      const c=head.cellIndex+Number(key==='arrowright')-Number(key==='arrowleft')
      const next=table.rows[r]?.cells[c]
      if(next){
        select(anchor,next)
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
    const {start,rows,cols}=range
    reset()
    editor.paste(start,text,rows,cols)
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
  return {reset,active:()=>!!range}
}
