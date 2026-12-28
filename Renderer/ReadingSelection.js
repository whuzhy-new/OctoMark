import {selectedRange,selectedTableRows} from './ReadingRange.js'
import {boundary} from './ReadingModel.js'
// An inline editing host ends at every link, code span and soft break. A
// reading selection instead follows the document's semantic block boundaries.
export function readingSelection(article,editor){
  let selected=null,drag=null,marked=null
  const root=document.documentElement
  const wide=()=>root.hasAttribute('data-wide-selection')
  function reset(){
    selected=null
    if(wide()){
      root.removeAttribute('data-wide-selection')
      article.removeAttribute('contenteditable')
      marked=null
      editor.endRange()
      editor.resume()
    }
  }
  function broaden(){
    if(wide())return
    root.setAttribute('data-wide-selection','')
    editor.active()?.blur()
    // Giving the range one editing host lets native Cut, Paste, typing and
    // composition reach us. Mutations are source splices, never DOM imports.
    article.setAttribute('contenteditable','true')
    article.focus({preventScroll:true})
  }
  function save(scope,origin){
    const s=getSelection()
    selected={scope,origin,anchor:s.anchorNode,a:s.anchorOffset,focus:s.focusNode,b:s.focusOffset}
    if(wide() && !drag && !s.isCollapsed)editor.rangeChanged(info())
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
    let scope=article
    if(again && selected.scope.matches('th,td'))scope=selected.scope.closest('table')
    else if(el && !again)scope=el.closest('code[data-write],p,li,h1,h2,h3,h4,h5,h6,td,th')??el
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
  function info(){return selectedRange(article,selected?.scope)}
  function atOffset(host,n){
    const walker=document.createTreeWalker(host,NodeFilter.SHOW_TEXT)
    while(walker.nextNode()){
      if(n<=walker.currentNode.length)return [walker.currentNode,n]
      n-=walker.currentNode.length
    }
    return [host,host.childNodes.length]
  }
  function shiftTo(node,offset){
    const s=getSelection(),a=s.anchorNode,i=s.anchorOffset
    if(!a || !article.contains(a) || !article.contains(node))return
    const first=(a.nodeType===1?a:a.parentElement).closest('[data-write]')
    const last=(node.nodeType===1?node:node.parentElement).closest('[data-write]')
    if(!first || !last)return
    if(last===first && wide()){
      reset()
      first.focus({preventScroll:true})
    }else if(first!==last)broaden()
    s.setBaseAndExtent(a,i,node,offset)
    if(wide())save(null,first)
    const r=document.createRange()
    r.setStart(node,offset);r.collapse(true)
    const box=r.getBoundingClientRect()
    if(box.height && (box.top<0 || box.bottom>innerHeight))last.scrollIntoView({block:'nearest'})
    return true
  }
  // Native Shift+Arrow stops at the edge of an independent contenteditable.
  // Cross that edge once and keep the original anchor, even on reverse travel.
  function shiftKey(event){
    const s=getSelection()
    if(!s.rangeCount || !article.contains(s.focusNode))return
    const node=s.focusNode
    const host=(node.nodeType===1?node:node.parentElement).closest('[data-write]')
    if(!host)return
    const forward=event.key==='ArrowRight'||event.key==='ArrowDown'
    const vertical=event.key==='ArrowUp'||event.key==='ArrowDown'
    const r=document.createRange()
    r.selectNodeContents(host);r.setEnd(node,s.focusOffset)
    const at=r.toString().length
    r.collapse(false)
    const rect=r.getBoundingClientRect()
    const lineHeight=parseFloat(getComputedStyle(host).lineHeight)
    if(!vertical && at!==(forward?host.textContent.length:0)){
      if(!wide())return
      return shiftTo(...atOffset(host,boundary(host.textContent,at,!forward)))
    }
    if(vertical && rect.height){
      const bounds=host.getBoundingClientRect()
      if((forward?bounds.bottom-rect.bottom:rect.top-bounds.top)>.75*lineHeight)return
    }
    const target=editor.neighbor(host,forward)
    if(!target)return
    if(vertical){
      const edge=document.createRange()
      edge.setStart(...atOffset(target,forward?0:target.textContent.length))
      edge.collapse(true)
      const line=edge.getBoundingClientRect(),box=target.getBoundingClientRect()
      if(rect.height && line.height){
        const p=point({clientX:Math.max(box.left+1,Math.min(rect.left,box.right-1)),clientY:line.top+line.height/2})
        if(p && target.contains(p.node))return shiftTo(p.node,p.offset)
      }
      return shiftTo(...atOffset(target,Math.min(at,target.textContent.length)))
    }
    return shiftTo(...atOffset(target,forward?0:target.textContent.length))
  }
  function dragGroup(origin){
    if(!wide() || !matches())return [origin]
    const r=getSelection().getRangeAt(0)
    if(!r.intersectsNode(origin))return [origin]
    // Include complete siblings in the same list. A selection across different
    // top-level structures moves those structures, including their children.
    const parent=origin.matches('li') && origin.parentElement.contains(r.commonAncestorContainer)
      ? origin.parentElement:article
    const nodes=Array.from(parent.children).filter(el=>r.intersectsNode(el))
    if(nodes.length<2)return [origin]
    const members=nodes.flatMap(el=>el.matches('ol,ul')?[...el.children]:
      el.matches('.table-wrap')?[el.firstElementChild]:[el])
    return members.every(el=>el?.hasAttribute('data-line') && !el.hasAttribute('data-draft'))?members:[origin]
  }
  function release(key){
    const points=info()
    const p=key==='ArrowRight'||key==='ArrowDown'?points?.b:points?.a
    const host=p?.host??selected?.origin
    reset()
    getSelection().removeAllRanges()
    if(host?.isConnected)editor.focus(host,p?.at??0)
  }
  function deleteStructure(){
    if(selected?.scope===article && matches())return false
    const hit=selectedTableRows(article)
    if(!hit)return false
    return editor.tableAction(hit.cell,hit.whole?'delete-table':'row-delete',{rows:hit.rows})
  }
  function change(operation){
    const range=info()
    if(!range)return false
    const {a,b,hosts}=range
    const left=a?.host.closest('li'),right=b?.host.closest('li')
    if('back' in operation && (!a || !b || left?.parentElement!==right?.parentElement))return false
    const lengths=[a?.host.textContent.length,b?.host.textContent.length]
    if(!editor.changeRange(range,operation))return false
    if(!operation.marker && !('back' in operation))return true
    if(!a || !b)return true
    const after=[...article.querySelectorAll('[data-write][contenteditable=true]')]
    if(after.length!==hosts.length || !after[a.index] || !after[b.index])return true
    function restore({index,at},before){
      const host=after[index]
      at=Math.max(0,at+host.textContent.length-before)
      return atOffset(host,at)
    }
    broaden()
    getSelection().setBaseAndExtent(...restore(a,lengths[0]),...restore(b,lengths[1]))
    save(range.scope===article?article:null,after[a.index])
    return true
  }
  const input=(event,fn)=>{
    if(!wide() || marked || !editor.enabled() || event.isComposing)return
    event.preventDefault()
    event.stopImmediatePropagation()
    fn()
  }
  article.addEventListener('beforeinput',e=>input(e,()=>{
    const type=e.inputType
    if(type==='historyUndo' || type==='historyRedo')editor.history(type==='historyRedo')
    else if(type.startsWith('delete')){
      if(!deleteStructure())change({text:''})
    }
    else if(type==='insertParagraph' || type==='insertLineBreak')change({text:type==='insertParagraph'?'\n\n':'  \n',raw:true})
    else if(type.startsWith('insert') && e.data!=null)change({text:e.data})
  }),true)
  article.addEventListener('cut',e=>input(e,()=>{
    if(!e.clipboardData)return
    e.clipboardData.setData('text/plain',getSelection().toString())
    change({text:''})
  }),true)
  article.addEventListener('paste',e=>input(e,()=>{
    const text=e.clipboardData?.getData('text/plain').replace(/\r\n?/g,'\n').replace(/\0/g,'')
    if(text)change({text,raw:true})
  }),true)
  article.addEventListener('compositionstart',e=>{
    if(!wide())return
    marked=info()
    e.stopImmediatePropagation()
  },true)
  article.addEventListener('compositionend',e=>{
    if(!marked)return
    e.stopImmediatePropagation()
    const range=marked
    marked=null
    if(!e.data || !editor.changeRange(range,{text:e.data}))editor.redraw()
  },true)
  document.addEventListener('keydown',event=>{
    if(!editor.enabled() || marked || event.isComposing || event.keyCode===229 || root.hasAttribute('data-moving'))return
    if(event.shiftKey && event.key.startsWith('Arrow') && !event.altKey && !event.metaKey && !event.ctrlKey){
      if(shiftKey(event)){event.preventDefault();event.stopImmediatePropagation()}
    }else if(event.metaKey && !event.altKey && !event.shiftKey && !event.ctrlKey && event.key.toLowerCase()==='a'){
      event.preventDefault()
      if(!event.repeat)selectAll()
    }else if(wide() && event.key==='Tab' && !event.metaKey && !event.ctrlKey && !event.altKey){
      event.preventDefault()
      change({back:event.shiftKey})
    }else if(event.key==='Backspace'||event.key==='Delete'){
      if(deleteStructure()){
        event.preventDefault()
        event.stopImmediatePropagation()
      }else if(wide()){
        event.preventDefault()
        change({text:''})
      }
    }else if(wide() && (event.metaKey || event.ctrlKey) && ['b','i','z'].includes(event.key.toLowerCase())){
      event.preventDefault()
      const key=event.key.toLowerCase()
      if(key==='z')editor.history(event.shiftKey)
      else change({marker:key==='b'?'**':'*'})
    }else if(wide() && (event.key==='Escape' || event.key.startsWith('Arrow') && !event.shiftKey)){
      event.preventDefault()
      release(event.key)
    }
  },true)
  document.addEventListener('selectionchange',()=>{
    if(selected && !matches() && !drag && !marked){
      const s=getSelection()
      if(wide() && !s.isCollapsed && article.contains(s.anchorNode) && article.contains(s.focusNode))save(null,selected.origin)
      else reset()
    }
  })
  document.addEventListener('pointerdown',e=>{
    if(e.button!==0 || e.target.closest('.block-handle,.reading-tools'))return
    if(e.shiftKey && editor.enabled() && e.target.closest('[data-write]')){
      const p=point(e)
      if(p && shiftTo(p.node,p.offset)){e.preventDefault();return}
    }
    reset()
    drag=null
    if(!editor.enabled() || e.shiftKey)return
    if(!article.contains(e.target) || e.target.closest('a,button,input,img'))return
    let start=point(e)
    const pointed=start?.node.nodeType===Node.ELEMENT_NODE?start.node:start?.node.parentElement
    const host=e.target.closest('[data-write]') ?? pointed?.closest('[data-write]') ??
      e.target.querySelector(':scope > [data-write][contenteditable]')
    if(!host?.isContentEditable)return
    if(!start || !host.contains(start.node)){
      const r=host.getBoundingClientRect()
      if(e.clientY<r.top || e.clientY>r.bottom)return
      start={node:host,offset:e.clientX<=r.left?0:host.childNodes.length}
    }
    drag={host,start}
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
  document.addEventListener('pointerup',e=>{if(drag && wide()){extend(e);drag=null;editor.rangeChanged(info())}else drag=null})
  document.addEventListener('pointercancel',()=>{drag=null})
  article.addEventListener('mousedown',event=>{
    if(event.detail===3 && editor.active() && editor.enabled()){
      drag=null
      event.preventDefault()
      selectAll()
    }
  })
  return {selectAll,wide,dragGroup,format:marker=>change({marker}),reset(){drag=null;reset()}}
}
