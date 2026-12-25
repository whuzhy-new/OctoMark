import {markdownInput,blockEnd} from './ReadingMarkdown.js'
import {readingTools} from './ReadingTools.js'
import {render} from './Markdown.js'
import {readingSelection} from './ReadingSelection.js'
import {readingCaret} from './ReadingCaret.js'
import {indentCode} from './ReadingCode.js'
import {letters,boundary,changedRange,groups,inserted,plain,encode,tags,toggled} from './ReadingModel.js'

function selectionIn(el){
  const s=getSelection()
  if(!s.rangeCount || !el.contains(s.anchorNode) || !el.contains(s.focusNode))return null
  const range=s.getRangeAt(0)
  const prefix=document.createRange()
  prefix.selectNodeContents(el)
  prefix.setEnd(range.startContainer,range.startOffset)
  const start=prefix.toString().length
  return {start,end:start+range.toString().length}
}
function setSelection(el,start,end=start){
  const walk=document.createTreeWalker(el,NodeFilter.SHOW_TEXT)
  let target=document.createRange(),offset=0,found=false
  target.selectNodeContents(el)
  while(walk.nextNode()){
    const node=walk.currentNode,n=offset+node.length
    if(!found && start<=n){target.setStart(node,start-offset);found=true}
    if(end<=n){target.setEnd(node,end-offset);break}
    offset=n
  }
  if(!found)target.collapse(true)
  const s=getSelection()
  s.removeAllRanges()
  s.addRange(target)
}
function enable(el,id,code=false){
  el.dataset.write=String(id)
  el.contentEditable='true'
  el.setAttribute('role','textbox')
  el.setAttribute('aria-label','编辑正文')
  el.spellcheck=false
  if(code){
    el.setAttribute('aria-label','编辑代码')
    el.setAttribute('aria-multiline','true')
    el.setAttribute('autocorrect','off')
    el.setAttribute('autocapitalize','off')
  }
}

// In a pre-wrapped editing host each break occupies one UTF-16 position.
// A trailing break needs a second, non-text anchor for the empty last line.
function cellEnd(el){
  if(el.textContent.endsWith('\n') && !el.nextSibling){
    const anchor=document.createElement('br')
    anchor.dataset.cellEnd=''
    el.append(anchor)
  }
}
function draw(el,chars,start,end,highlight){
  if(highlight){
    const text=plain(chars)
    el.innerHTML=highlight(text)
    if(!text || text.endsWith('\n'))el.append(document.createElement('br'))
    setSelection(el,start,end)
    return
  }
  const fragment=document.createDocumentFragment()
  for(const {text,marks} of groups(chars)){
    let parent=fragment
    for(const m of marks){
      const next=document.createElement(tags[m])
      parent.append(next)
      parent=next
    }
    parent.append(document.createTextNode(text))
  }
  if(!chars.length)fragment.append(document.createElement('br'))
  el.replaceChildren(fragment)
  if(el.closest('th,td'))cellEnd(el)
  if(start!=null)setSelection(el,start,end)
}

// Only editable text is sent across the bridge. Non-text nodes stay in the
// original Markdown and retain their own actions (links, images, task boxes).
export function readingEditor(article,send,onChange,compatible,typeset){
  const cursor=readingCaret(article)
  let runs=[],version=0,sequence=0,active=null,composition=null,sticky=null,dirty=false
  let finishTimer,styleKey=''
  const selection=readingSelection(article,{
    active:()=>active,enabled:()=>!!runs && !composition,resume:deferFinish
  })
  const tools=readingTools(article,{convert,context,anchor(rect){
    announce()
    send('readToolbar',{version,rect})
  },enabled:()=>!!runs && !composition && !selection.wide()})
  function context(){
    if(!active)return null
    const sel=selectionIn(active)
    if(!sel)return null
    const run=runs[+active.dataset.write]
    const {start,end}=sel
    if(end>run.chars.length)return null
    const s=getSelection()
    const inside=s.anchorOffset===0 && s.anchorNode?.parentElement?.closest('strong,em,s,mark')
    const left=start===end && start>0 && !inside
    const marks=sticky && start===end && sticky.at===start?sticky.marks:
      (run.chars[left?start-1:start]?.marks??[])
    return {run,start,end,marks}
  }
  function announce(){
    if(composition)return
    const ctx=context()
    if(!ctx)return
    if(sticky && (ctx.start!==ctx.end || ctx.start!==sticky.at))sticky=null
    const styles=ctx.run.code?['code']:ctx.marks.map(m=>tags[m])
    const {run,start,end}=ctx
    // At a style boundary the caret belongs to the preceding character.
    // A selection begins at the first selected glyph, past any hidden markers.
    let left=run.offsets[start],right=run.offsets[end]
    if(start<end && !run.code){
      const first=run.chars[start],last=run.chars[end-1]
      left=run.offsets[start+1]-first.raw.length
      if(first.marks.join()!==last.marks.join()){
        if(!start)left=0
        if(end===run.chars.length)right=run.raw.length
      }
    }
    const caret=run.start+left,length=right-left
    const key=styles.join(',')+';'+caret+';'+length
    if(key!==styleKey){
      styleKey=key
      send('writing',{version,styles,caret,length})
    }
  }
  function finish(){
    if(!active)return
    if(composition)commitComposition()
    active=null;sticky=null;styleKey=''
    send('writing',{version})
    deferFinish()
  }
  function deferFinish(){
    if(dirty && !selection.wide()){
      clearTimeout(finishTimer)
      finishTimer=setTimeout(()=>{
        if(!active && dirty && !selection.wide())send('readFinish',{version,sequence})
      },80)
    }
  }
  // Both the source change and the DOM split happen before the next key.
  // Keep the WebKit surface alive so a new block can receive input immediately.
  function commit(run,before,raw,previous,caret,typing,base=run.start){
    if(raw===before)return
    column=null
    const delta=changedRange(before,raw)
    send('readEdit',{version,sequence:++sequence,location:base+delta.start,
      old:before.slice(delta.start,delta.end),value:delta.value,caret,previous,typing})
    const shift=raw.length-before.length
    const lines=raw.split('\n').length-before.split('\n').length
    if(shift || lines)for(const other of runs){
      if(!other || other===run || other.start<=run.start)continue
      other.start+=shift
      other.line+=lines
    }
    if(lines)for(const el of article.querySelectorAll('[data-task],[data-line]')){
      if(!(active.compareDocumentPosition(el)&Node.DOCUMENT_POSITION_FOLLOWING))continue
      for(const key of ['task','line'])if(el.dataset[key]!=null)el.dataset[key]=String(+el.dataset[key]+lines)
    }
    dirty=true
    onChange(base,before,raw)
  }
  function present(el,run,start,end,marks,typed=false){
    if(active!==el)el.focus({preventScroll:true})
    sticky=start===end?{at:start,marks}:null
    draw(el,run.chars,start,end,run.highlight)
    cursor.afterInput()
    announce()
    tools.changed(typed)
  }
  function apply(run,chars,start,end,prior,typing,marks,typed=typing){
    const encoded=run.code?run.encode(chars):encode(chars,compatible)
    if(!encoded){
      draw(active,run.chars,prior,prior)
      send('readUnsupported',{version})
      return
    }
    commit(run,run.raw,encoded.raw,run.start+run.offsets[prior],run.start+encoded.offsets[end],typing)
    Object.assign(run,encoded,{chars})
    present(active,run,start,end,marks,typed)
  }

  function structural(ctx,raw,at){
    const {run,start}=ctx
    commit(run,run.raw,raw,run.start+run.offsets[start],run.start+at,false)
    typeset(run.start+at)
  }
  function split(ctx,soft){
    const {run,start,end,marks}=ctx
    if(run.code){
      const before=plain(run.chars).slice(0,start)
      const indent=before.slice(before.lastIndexOf('\n')+1).match(/^[ \t]*/)[0]
      return replace(ctx,'\n'+indent,false)
    }
    if(run.table)return replace(ctx,'\n',false)
    if(!soft){
      const change=blockEnd(ctx,active)
      if(change)return structural(ctx,change.raw,change.at)
    }
    const el=active,block=el.parentElement
    const item=el.closest('li')
    if(!block.matches('p,h1,h2,h3,h4,h5,h6,li')){
      send('readUnsupported',{version})
      return
    }
    const left=run.chars.slice(0,start),right=run.chars.slice(end)
    const a=encode(left,compatible),b=encode(right,compatible)
    if(!a || !b){send('readUnsupported',{version});return}

    const quote=run.prefix.match(/^(?: {0,3}>[ \t]?)+/)?.[0]??''
    const itemPrefix=item && runs[+item.querySelector('[data-write]')?.dataset.write]?.prefix
    const bullet=item && (itemPrefix??run.prefix).match(/^((?:[ \t]*>[ \t]?)*[ \t]*)([-+*]|\d+[.)])([ \t]+)/)
    const list=!soft && !!bullet
    const task=list && item.classList.contains('task')
    let prefix=quote,separator='\n'+quote.trimEnd()+'\n'+quote
    if(soft){
      prefix=bullet?bullet[1]+' '.repeat(bullet[2].length+bullet[3].length):quote
      separator='  \n'+prefix
    }else if(list){
      const marker=bullet[2].replace(/^\d+/,n=>String(Number(n)+1))
      prefix=bullet[1]+marker+bullet[3]
      separator='\n'+prefix+(task?'[ ] ':'')
    }
    const raw=a.raw+separator+b.raw
    const at=run.start+a.raw.length+separator.length
    commit(run,run.raw,raw,run.start+run.offsets[start],at+b.offsets[0],false)
    Object.assign(run,a,{chars:left})
    const line=run.line+(a.raw+separator).split('\n').length-1
    const next={...b,start:at,chars:right,line,prefix,join:{separator,soft,list}}
    const span=document.createElement('span')
    enable(span,runs.length)
    runs.push(next)
    draw(el,left)
    if(soft){
      el.after(document.createElement('br'),span)
    }else{
      const container=document.createElement(list?'li':'p')
      container.dataset.line=String(line)
      if(task){
        const box=item.querySelector('input[data-task]').cloneNode()
        box.checked=false
        box.removeAttribute('checked')
        box.dataset.task=String(line)
        container.className='task'
        container.append(box)
      }
      container.append(span)
      // Move existing siblings, including links and images, without rebuilding them.
      while(el.nextSibling)container.append(el.nextSibling)
      if(list && block!==item)while(block.nextSibling)container.append(block.nextSibling)
      const origin=list?item:block
      origin.after(container)
    }
    present(span,next,0,0,soft?marks:right[0]?.marks??[])
  }

  // Backspace at the start of a freshly split block reverses the delimiter
  // and joins both mark stacks as one undoable edit.
  function joinPrevious(run,right=active){
    if(!run.join)return
    const {separator,soft,list}=run.join
    const block=list?right.closest('li'):right.parentElement
    const previous=soft?right.previousElementSibling:block.previousElementSibling
    const left=soft?(previous?.matches('br')?previous.previousElementSibling:previous)
      :previous && [...previous.querySelectorAll('[data-write]')].at(-1)
    if(!left?.isContentEditable)return
    const prior=runs[+left.dataset.write]
    if(!prior || prior.start+prior.raw.length+separator.length!==run.start)return
    const chars=prior.chars.concat(run.chars)
    const encoded=!run.chars.length?{raw:prior.raw,offsets:prior.offsets}:
      !prior.chars.length?{raw:run.raw,offsets:run.offsets}:encode(chars,compatible)
    if(!encoded){send('readUnsupported',{version});return}
    const at=prior.chars.length
    const before=right===active?run.start+run.offsets[0]:prior.start+prior.offsets[at]
    commit(prior,prior.raw+separator+run.raw,encoded.raw,before,
      prior.start+encoded.offsets[at],false)
    runs[+right.dataset.write]=null
    Object.assign(prior,encoded,{chars})
    if(soft){
      while(left.nextSibling && left.nextSibling!==right)left.nextSibling.remove()
    }else{
      while(right.nextSibling)left.parentElement.append(right.nextSibling)
    }
    present(left,prior,at,at,chars[Math.max(0,at-1)]?.marks??[])
    if(soft)right.remove()
    else block.remove()
  }
  function joinNext(){
    let right=active.nextElementSibling
    if(right?.matches('br'))right=right.nextElementSibling
    if(!right)right=active.parentElement.nextElementSibling?.querySelector(':scope > [data-write]:first-child')
    if(!right?.matches('[data-write][contenteditable]'))return
    const run=runs[+right.dataset.write]
    if(run?.join && !run.join.list)joinPrevious(run,right)
  }
  function replace(ctx,value,typing=true,typed=typing){
    const {run,start,end,marks}=ctx
    value=value.replace(/\r\n?/g,'\n').replace(/\0/g,'')
    if(value && !run.code && !run.table && !marks.length){
      const md=markdownInput(ctx,active,value,typed)
      if(md?.structural)return structural(ctx,md.raw,md.at)
      if(md){
        if(md.parsed)return apply(run,md.chars,md.at,md.at,start,false,[])
        // Delimiters which are still being typed stay visible and verbatim.
        // In particular, do not treat the first closing star of **x** as italic.
        commit(run,run.raw,md.raw,run.start+run.offsets[start],run.start+md.offsets[md.at],typing && start===end)
        Object.assign(run,{chars:md.chars,raw:md.raw,offsets:md.offsets})
        return present(active,run,md.at,md.at,[],typed)
      }
    }
    const additions=run.code?letters(value):inserted(value,marks,run.table)
    const next=run.chars.slice(0,start).concat(additions,run.chars.slice(end))
    const at=start+additions.length
    apply(run,next,at,at,ctx.prior??start,typing && start===end, value.includes('\n')?[]:marks,typed)
  }
  // Only convert a complete, independently mapped top-level block. Reparse
  // the candidate and reject a conversion that would drop text or a link.
  function convert(prefix,trigger){
    const ctx=context()
    if(!ctx || ctx.run.code || !active.matches('#paper > :is(p,h1,h2,h3,h4,h5,h6) > [data-write]:only-child'))return
    const {run,start}=ctx
    const old=active.parentElement
    const base=run.start-run.prefix.length
    if(!trigger && /^#{1,6} $/.test(prefix) && !run.prefix && plain(run.chars).startsWith(prefix)){
      trigger=prefix.length
    }
    const chars=run.chars.slice(trigger)
    const literal=plain(chars)
    let candidate=encode(chars,compatible)?.raw
    if(candidate==null)return send('readUnsupported',{version})
    const asCode=prefix==='code'
    if(asCode){
      const fence='`'.repeat(Math.max(3,(literal.match(/^`+/)?.[0].length??0)+1))
      candidate=fence+'\n'+literal+'\n'+fence
    }else candidate=prefix+candidate
    const segments=[],box=document.createElement('div')
    // An empty Markdown heading/list has no text token, so map a temporary
    // character and remove it before mounting the newly editable block.
    const blank=!chars.length && !asCode
    box.innerHTML=render(candidate+(blank?'x':''),{segments,breaks:false,images:{}})
    const next=segments[0],el=box.querySelector('[data-write]')
    if(segments.length!==1 || !el || box.children.length!==1 ||
       next.text!==(blank?'x':literal))return send('readUnsupported',{version})
    if(blank)Object.assign(next,{chars:[],raw:'',text:'',offsets:[0]})
    const at=Math.min(next.chars.length,Math.max(0,start-trigger))
    next.start+=base
    next.line=run.line
    commit(run,run.prefix+run.raw,candidate,run.start+run.offsets[start],next.start+next.offsets[at],false,base)
    for(const node of box.querySelectorAll('[data-line],[data-task]')){
      if(node.dataset.line!=null)node.dataset.line=String(run.line)
      if(node.dataset.task!=null)node.dataset.task=String(run.line)
    }
    const id=+active.dataset.write
    runs[id]=next
    enable(el,id,next.code)
    old.replaceWith(box.firstElementChild)
    present(el,next,at,at,next.chars[at]?.marks??[])
  }
  function format(marker){
    const ctx=context()
    if(!ctx || ctx.run.code || composition || !tags[marker])return false
    const {run,start,end,marks}=ctx
    const enable=!marks.some(m=>tags[m]===tags[marker])
    if(start===end){
      sticky={at:start,marks:toggled(marks,marker,enable)}
      announce()
    }else{
      const chars=run.chars.map((c,i)=>i<start||i>=end?c:{...c,marks:toggled(c.marks,marker,enable)})
      apply(run,chars,start,end,start,false,[])
    }
    return true
  }
  function commitComposition(){
    if(!active || !composition)return
    const ctx=composition
    composition=null
    const old=plain(ctx.run.chars),next=active.textContent
    if(old===next){draw(active,ctx.run.chars,ctx.start,ctx.end,ctx.run.highlight);return}
    const prefix=old.slice(0,ctx.start),suffix=old.slice(ctx.end)
    const diff=next.startsWith(prefix) && next.endsWith(suffix) && next.length>=prefix.length+suffix.length
      ? {start:ctx.start,end:ctx.end,value:next.slice(ctx.start,next.length-suffix.length)}
      : changedRange(old,next)
    replace({...ctx,start:diff.start,end:diff.end},diff.value,false,true)
  }
  article.addEventListener('focusin',e=>{
    if(!e.target.matches('[data-write]'))return
    clearTimeout(finishTimer)
    active=e.target
    sticky=null
    queueMicrotask(announce)
  })
  article.addEventListener('focusout',e=>{if(e.target===active)finish()})
  document.addEventListener('selectionchange',announce)
  article.addEventListener('compositionstart',()=>{composition=context()})
  article.addEventListener('compositionend',commitComposition)
  article.addEventListener('beforeinput',event=>{
    if(!active || composition || event.isComposing)return
    const ctx=context()
    if(!ctx){event.preventDefault();return}
    const type=event.inputType
    if(!event.cancelable)return
    event.preventDefault()
    if(type==='formatBold'||type==='formatItalic')return format(type==='formatBold'?'**':'*')
    if(type==='historyUndo'||type==='historyRedo')return send('readHistory',{version,redo:type==='historyRedo'})
    if(type==='insertParagraph'||type==='insertLineBreak'){
      split(ctx,type==='insertLineBreak')
    }else if(type.startsWith('delete')){
      if(ctx.start===ctx.end){
        if(ctx.start===0 && type==='deleteContentBackward')return joinPrevious(ctx.run)
        if(ctx.end===ctx.run.chars.length && type==='deleteContentForward' && !ctx.run.code)return joinNext()
        ctx.prior=ctx.start
        const text=plain(ctx.run.chars)
        if(type.endsWith('Backward'))ctx.start=boundary(text,ctx.start,true)
        else ctx.end=boundary(text,ctx.end,false)
        if(ctx.start===ctx.end)return
      }
      replace(ctx,'')
    }else if(type.startsWith('insert')){
      const value=event.data??event.dataTransfer?.getData('text/plain')
      if(value!=null)replace(ctx,value,type==='insertText')
    }
  })
  article.addEventListener('paste',event=>{
    const ctx=context()
    if(!active)return
    event.preventDefault()
    if(!ctx || composition)return
    const text=event.clipboardData?.getData('text/plain')
    if(text)replace(ctx,text,false)
  })
  article.addEventListener('input',event=>{
    if(!active || event.isComposing || composition)return
    const ctx=context()??{run:runs[+active.dataset.write],marks:[],start:0,end:0}
    if(plain(ctx.run.chars)!==active.textContent){
      composition=ctx
      commitComposition()
    }
  })

  // Each fragment is an independent editing host. Let WebKit handle movement
  // within a line, and carry the caret across the boundary at a visual edge.
  function navigate(event,ctx){
    const {start,end,run}=ctx
    if(start!==end || run.code || run.table || event.shiftKey || event.metaKey || event.altKey || event.ctrlKey)return
    const forward=event.key==='ArrowRight'||event.key==='ArrowDown'
    const vertical=event.key==='ArrowUp'||event.key==='ArrowDown'
    const block=active.parentElement
    if(!block.matches('p,h1,h2,h3,h4,h5,h6'))return
    const caret=getSelection().getRangeAt(0).getBoundingClientRect()
    const rect=active.getBoundingClientRect()
    if(vertical && caret.height){
      const lineHeight=parseFloat(getComputedStyle(active).lineHeight)
      const extra=forward?rect.bottom-caret.bottom:caret.top-rect.top
      if(extra>lineHeight*.75)return
    }else if(start!==(forward?run.chars.length:0))return
    const sibling=forward?'nextElementSibling':'previousElementSibling'
    let target=active[sibling]
    if(target?.matches('br'))target=target[sibling]
    if(target && (!target.isContentEditable || !target.matches('[data-write]')))return
    if(!target){
      const other=block[sibling]
      if(!other?.matches('p,h1,h2,h3,h4,h5,h6'))return
      const hosts=other.querySelectorAll(':scope > [data-write][contenteditable]')
      target=forward?hosts[0]:hosts[hosts.length-1]
    }
    if(!target)return
    event.preventDefault()
    const to=runs[+target.dataset.write]
    const at=forward?0:to.chars.length
    const x=vertical?(column??caret.left):null
    target.focus({preventScroll:true})
    setSelection(target,at)
    column=x
    if(vertical && to.chars.length){
      const line=getSelection().getRangeAt(0).getBoundingClientRect()
      const y=line.top+line.height/2
      const box=target.getBoundingClientRect()
      const px=Math.max(box.left+1,Math.min(box.right-1,x))
      const point=document.caretPositionFromPoint?.(px,y)
      const r=point?null:document.caretRangeFromPoint?.(px,y)
      const node=point?.offsetNode??r?.startContainer
      if(node && target.contains(node))getSelection().collapse(node,point?.offset??r.startOffset)
    }
    cursor.afterInput()
    announce()
  }
  let column=null
  article.addEventListener('pointerdown',()=>{column=null})
  article.addEventListener('keydown',e=>{
    if(!active || composition || e.isComposing)return
    if(e.keyCode===229)return
    if(tools.key(e)){e.preventDefault();return}
    if(!['ArrowUp','ArrowDown'].includes(e.key))column=null
    if(e.key.startsWith('Arrow')){
      const ctx=context()
      if(ctx)navigate(e,ctx)
      return
    }
    if(e.key==='Tab' && !e.metaKey && !e.ctrlKey && !e.altKey){
      const ctx=context()
      if(ctx?.run.code){
        e.preventDefault()
        const result=indentCode(ctx,e.shiftKey)
        apply(ctx.run,letters(result.text),result.start,result.end,ctx.start,false,[])
      }
      return
    }
    if(e.key==='Delete'){
      const ctx=context()
      if(ctx && ctx.start===ctx.end && ctx.end===ctx.run.chars.length && !ctx.run.code){
        e.preventDefault()
        joinNext()
        return
      }
    }
    if(e.key==='Backspace'){
      const ctx=context()
      if(ctx && ctx.start===0 && ctx.end===0 && ctx.run.join){
        e.preventDefault()
        joinPrevious(ctx.run)
        return
      }
    }
    if(e.key==='Enter'){
      const ctx=context()
      if(ctx){e.preventDefault();split(ctx,e.shiftKey)}
      return
    }
    if(e.key==='Escape'){e.preventDefault();active.blur();return}
    if(e.metaKey || e.ctrlKey){
      const key=e.key.toLowerCase()
      if(key==='b'||key==='i'){e.preventDefault();format(key==='b'?'**':'*')}
      if(key==='z'){e.preventDefault();send('readHistory',{version,redo:e.shiftKey})}
    }
  })
  function mount(next,rev,caret,source,live=false,length=0){
    column=null
    tools.reset()
    selection.reset()
    clearTimeout(finishTimer)
    cursor.hide()
    if(!live){sequence=0;dirty=false}
    runs=next;version=rev;active=null;composition=null;sticky=null;styleKey=''
    if(!runs)return
    if(!article.childNodes.length){
      const p=document.createElement('p'),span=document.createElement('span')
      span.dataset.write='0'
      span.append(document.createElement('br'))
      p.append(span);article.append(p)
      runs.push({start:0,raw:'',text:'',chars:[],offsets:[0],line:0,prefix:''})
    }
    let previous
    for(const el of article.querySelectorAll('[data-write]')){
      const run=runs[+el.dataset.write]
      if(!run || el.querySelector('a,button,input,img'))continue
      if(run.table){
        for(const br of el.querySelectorAll('br'))br.replaceWith('\n')
        el.normalize()
        cellEnd(el)
        el.setAttribute('aria-multiline','true')
      }
      if(el.textContent!==run.text)continue
      enable(el,+el.dataset.write,run.code)
      if(run.code && (!run.text || run.text.endsWith('\n')))el.append(document.createElement('br'))
      // A Markdown break is one editing boundary, including its two spaces
      // or escape and any indentation. Rebuild it after a save or undo.
      if(previous){
        const prior=runs[+previous.dataset.write]
        const gap=source.slice(prior.start+prior.raw.length,run.start)
        const sibling=el.previousElementSibling
        if(previous.parentNode===el.parentNode &&
           (sibling===previous || (sibling?.matches('br') && sibling.previousElementSibling===previous)) &&
           /^[ \t\\]*\n(?:[ \t]*>)*[ \t]*$/.test(gap)){
          run.join={separator:gap,soft:true}
        }else if(/^\n(?:[ \t]*>)*[ \t]*\n(?:[ \t]*>)*[ \t]*$/.test(gap) &&
                 el.parentElement.matches('p') && previous.parentElement.matches('p,h1,h2,h3,h4,h5,h6') &&
                 el.parentElement.previousElementSibling===previous.parentElement){
          run.join={separator:gap}
        }
      }
      previous=el
      if(caret!=null && caret>=run.start && caret<=run.start+run.raw.length){
        const position=n=>run.chars.length && Math.max(0,run.offsets.findLastIndex(offset=>offset<=n-run.start))
        const at=position(caret)
        const end=length && caret+length<=run.start+run.raw.length?position(caret+length):at
        el.focus({preventScroll:true})
        setSelection(el,at,end)
        if(live)cursor.afterInput()
        announce()
        caret=null
      }
    }
  }
  return {mount,format,selectAll:selection.selectAll,blur(){active?.blur()}}
}
