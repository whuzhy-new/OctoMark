// An inline editing host ends at every link, code span and soft break. A
// reading selection instead follows the document's semantic block boundaries.
export function readingSelection(article,editor){
  let selected=null,drag=null
  const root=document.documentElement
  const wide=()=>root.hasAttribute('data-wide-selection')
  function reset(){
    selected=null
    if(wide()){
      root.removeAttribute('data-wide-selection')
      editor.resume()
    }
  }
  function broaden(){
    if(wide())return
    root.setAttribute('data-wide-selection','')
    editor.active()?.blur()
  }
  function save(scope,origin){
    const s=getSelection()
    selected={scope,origin,anchor:s.anchorNode,a:s.anchorOffset,focus:s.focusNode,b:s.focusOffset}
  }
  function matches(){
    const s=getSelection()
    return selected && selected.anchor===s.anchorNode && selected.a===s.anchorOffset &&
      selected.focus===s.focusNode && selected.b===s.focusOffset
  }
  function selectAll(){
    if(!editor.enabled())return false
    const el=editor.active()??selected?.origin
    const again=selected?.scope && matches()
    const scope=again || !el ? article : el.closest('code[data-write],p,li,h1,h2,h3,h4,h5,h6,td,th')??el
    const origin=selected?.origin??el
    // Keep single-fragment selections editable for normal typing and styling.
    const simple=el && scope!==article && (scope===el || (el.parentElement===scope && el.matches(':only-child')))
    const range=document.createRange()
    if(!simple)broaden()
    range.selectNodeContents(simple?el:scope)
    if(scope.matches('li')){
      const child=scope.querySelector(':scope > :is(ul,ol)')
      if(child)range.setEndBefore(child)
    }
    const s=getSelection()
    s.removeAllRanges()
    s.addRange(range)
    save(scope,origin)
    return true
  }
  function release(){
    const origin=selected?.origin
    reset()
    getSelection().removeAllRanges()
    if(origin?.isConnected){
      origin.focus({preventScroll:true})
      getSelection().collapse(origin,0)
    }
  }
  document.addEventListener('keydown',event=>{
    if(!editor.enabled() || event.isComposing || event.keyCode===229)return
    if(event.metaKey && !event.altKey && !event.shiftKey && !event.ctrlKey && event.key.toLowerCase()==='a'){
      event.preventDefault()
      if(!event.repeat)selectAll()
    }else if(wide() && (event.key==='Escape' || event.key.startsWith('Arrow'))){
      event.preventDefault()
      release()
    }
  },true)
  document.addEventListener('selectionchange',()=>{
    if(selected && !matches() && !drag)reset()
  })
  document.addEventListener('pointerdown',e=>{
    if(e.button!==0)return
    reset()
    drag=null
    if(!editor.enabled() || e.shiftKey)return
    const host=e.target.closest('[data-write]')
    if(!host || host.matches(':only-child'))return
    const start=point(e)
    if(start && host.contains(start.node))drag={host,start}
  },true)
  function point(e){
    const pos=document.caretPositionFromPoint?.(e.clientX,e.clientY)
    if(pos)return {node:pos.offsetNode,offset:pos.offset}
    const range=document.caretRangeFromPoint?.(e.clientX,e.clientY)
    return range && {node:range.startContainer,offset:range.startOffset}
  }
  function extend(e){
    if(!drag || !editor.enabled())return
    const {host,start}=drag
    const end=point(e)
    if(!end || !article.contains(end.node) || (!wide() && host.contains(end.node)))return
    broaden()
    getSelection().setBaseAndExtent(start.node,start.offset,end.node,end.offset)
    save(null,host)
  }
  document.addEventListener('pointermove',e=>{if(drag && e.buttons===1)extend(e)})
  document.addEventListener('pointerup',e=>{if(drag && wide())extend(e);drag=null})
  document.addEventListener('pointercancel',()=>{drag=null})
  article.addEventListener('mousedown',event=>{
    if(event.detail===3 && editor.active() && editor.enabled()){
      drag=null
      event.preventDefault()
      selectAll()
    }
  })
  return {selectAll,wide,reset(){drag=null;reset()}}
}
