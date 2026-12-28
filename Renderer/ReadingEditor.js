import {markdownInput,blockEnd,unlist,literalInput} from './ReadingMarkdown.js'
import {readingTools} from './ReadingTools.js'
import {changeTable,clipboardRows,emptyTable} from './Table.js'
import {tableTools} from './TableTools.js'
import {tableRange} from './TableRange.js'
import {render,blockTokens} from './Markdown.js'
import {indentMarkdown} from './Indent.js'
import {reorder,insertItem} from './ReadingBlocks.js'
import {readingSelection} from './ReadingSelection.js'
import {readingCaret} from './ReadingCaret.js'
import {readingSurface} from './ReadingSurface.js'
import {rangeOperation,replaceMatches} from './ReadingRange.js'
import {indentCode} from './ReadingCode.js'
import {letters,boundary,changedRange,groups,inserted,plain,encode,serialize,tags,toggled} from './ReadingModel.js'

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
  el.setAttribute('aria-multiline','true')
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
export function readingEditor(article,send,onChange,compatible,typeset,sourceText){
  const cursor=readingCaret(article)
  let runs=null,version=0,sequence=0,active=null,composition=null,sticky=null,dirty=false
  let finishTimer,styleKey=''
  const selection=readingSelection(article,{
    active:()=>active,enabled:()=>!!runs && !composition,resume:deferFinish,
    focus:focusHost,neighbor,changeRange,rangeChanged,tableAction,endRange:()=>send('writing',{version}),
    redraw:()=>typeset(null),history:redo=>send('readHistory',{version,redo})
  })
  const surface=readingSurface(article,{
    enabled:()=>!!runs && !composition,focus:focusHost,focusEdge,append:appendParagraph
  })
  const tools=readingTools(article,{convert,context,moveBlock,insertBeside,dragGroup:selection.dragGroup,anchor(rect){
    announce()
    send('readToolbar',{version,rect})
  },enabled:()=>!!runs && !composition})
  const cells=tableRange(article,{
    enabled:()=>!!runs && !composition && !selection.wide(),
    writable:()=>!!runs && !composition,
    begin(anchor){
      selection.reset()
      const s=getSelection()
      const host=anchor.contains(active)?active:anchor.querySelector('[data-write][contenteditable]')
      if(!host)return s.removeAllRanges()
      host.focus({preventScroll:true})
      if(host.contains(s.anchorNode))s.collapse(s.anchorNode,s.anchorOffset)
      else s.collapse(host,0)
    },
    perform:tableAction,copy:value=>send('copyCells',{version,value}),paste:pasteCells,
    change:group=>{tools.reset();tables.setGroup(group)}
  })
  const tables=tableTools(article,{
    enabled:()=>!!runs && !composition && !selection.wide() && !cells.blocksTools(),
    perform:tableAction,closeOthers:tools.reset,openGroup:cells.open
  })
  function focusHost(el,at,end=at){
    if(!el?.isConnected || !el.isContentEditable)return
    if(document.activeElement!==el)el.focus({preventScroll:true})
    setSelection(el,at,end)
    cursor.afterInput()
    announce()
  }
  // A paragraph can consist entirely of a link or inline code. The object
  // keeps its click action. Create an empty insertion point only when the
  // author actually clicks beside it. Never guess the length of a URL.
  function focusEdge(block,first){
    const el=first?block.firstElementChild:block.lastElementChild
    if(!el?.matches('a,code,img,.missing,.katex,.math-error'))return false
    const source=sourceText()
    const line=+(block.dataset.line??block.closest('[data-line]')?.dataset.line)
    const token=blockTokens(source).find(t=>t.type==='inline' && t.map?.[0]===line)
    if(!token?.content)return false
    const parts=token.content.split('\n')
    const row=first?line:line+parts.length-1
    const content=first?parts[0]:parts.at(-1)
    const lines=source.split('\n')
    const column=lines[row]?.lastIndexOf(content)??-1
    if(column<0 || !content)return false
    const prefix=lines[row].slice(0,column)
    const start=(row?lines.slice(0,row).join('\n').length+1:0)+column+(first?0:content.length)
    const span=document.createElement('span')
    enable(span,runs.length)
    runs.push({start,line:row,prefix,text:'',raw:'',chars:[],offsets:[0]})
    if(first)el.before(span)
    else el.after(span)
    focusHost(span,0)
    return true
  }
  function emptyParagraph(start,line,pending){
    const p=document.createElement('p'),span=document.createElement('span')
    p.dataset.line=String(line)
    if(pending)p.dataset.draft=''
    enable(span,runs.length)
    span.append(document.createElement('br'))
    p.append(span);article.append(p)
    runs.push({start,raw:'',text:'',chars:[],offsets:[0],line,prefix:'',pending})
    return span
  }
  function appendParagraph(){
    if(!runs || composition)return
    const source=sourceText()
    // Preserve the file's final LF. It terminates the *new* last paragraph.
    const start=source.length-(source.endsWith('\n')?1:0)
    let lead=start?'\n\n':''
    const lines=source.slice(0,start).split('\n')
    // If the author left a code fence open, do not turn the new paragraph
    // into more code. Close the fence only when the first character is typed.
    const tail=article.lastElementChild
    if(tail?.matches('.listing,.diagram,.equation')){
      const line=+tail.dataset.line
      const fence=lines[line]?.match(/^( {0,3})(\x60{3,}|~{3,})/)
      if(fence && (line===lines.length-1 || !lines.at(-1).trim().startsWith(fence[2]))){
        lead='\n'+fence[1]+fence[2]+lead
      }
    }
    const line=lines.length+lead.split('\n').length-2
    focusHost(emptyParagraph(start,line,lead),0)
  }
  function insertBeside(node,before=false){
    if(!runs || composition || !node.isConnected)return
    const block=node.closest('#paper > *')
    if(!block)return
    const ctx=context()
    const prior=ctx?ctx.run.start+ctx.run.offsets[ctx.start]:null
    const source=sourceText()
    if(node.matches('li')){
      const edit=insertItem(source,+node.dataset.line,before)
      if(edit){
        record(0,source,edit.text,prior??Math.min(edit.caret,source.length),edit.caret,false)
        return typeset(edit.caret)
      }
    }
    const next=before?block:block.nextElementSibling
    if(!next)return surface.end()
    const element=next.querySelector('[contenteditable=true]')
    if(!before && next.matches('p') && !next.textContent && element && !next.querySelector('img,.missing')){
      return focusHost(element,0)
    }
    const line=+(next.dataset.line??next.querySelector('[data-line]')?.dataset.line)
    if(!Number.isInteger(line))return
    const start=line?source.split('\n').slice(0,line).join('\n').length+1:0
    const lead=!line || source[start-2]==='\n'?'':'\n'
    record(start,'',lead+'\n\n',prior??start,start+lead.length,false)
    typeset(start+lead.length)
  }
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
    const key=styles.join(',')+';'+caret+';'+length+';'+(run.pending??'')
    if(key!==styleKey){
      styleKey=key
      send('writing',{version,styles,caret,length,gap:run.pending??''})
    }
  }
  function finish(){
    if(!active)return
    if(composition)commitComposition()
    const pending=active?.closest('[data-draft]')
    if(pending){
      const id=+active.dataset.write
      queueMicrotask(()=>{
        if(pending.isConnected && pending.hasAttribute('data-draft') && !pending.contains(active)){
          pending.remove()
          runs[id]=null
        }
      })
    }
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
  function record(base,before,raw,previous,caret,typing,literal){
    column=null
    const delta=changedRange(before,raw)
    send('readEdit',{version,sequence:++sequence,location:base+delta.start,
      old:before.slice(delta.start,delta.end),value:delta.value,caret,previous,typing,...(literal?{literal}:{})})
    dirty=true
    onChange(base,before,raw)
    surface.refresh(sourceText())
  }
  function commit(run,before,raw,previous,caret,typing,base=run.start,literal){
    if(raw===before)return
    if(run.pending){
      const lead=run.pending
      raw=lead+raw
      caret+=lead.length
      run.start+=lead.length
      run.pending=null
      active.parentElement.removeAttribute('data-draft')
      if(literal)literal={...literal,value:lead+literal.value,caret:literal.caret+lead.length}
    }
    record(base,before,raw,previous,caret,typing,literal)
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
  }
  function present(el,run,start,end,marks,typed=false){
    if(active!==el)el.focus({preventScroll:true})
    sticky=start===end?{at:start,marks}:null
    draw(el,run.chars,start,end,run.highlight)
    cursor.afterInput()
    announce()
    tools.changed(typed)
  }
  function apply(run,chars,start,end,prior,typing,marks,typed=typing,literal){
    const encoded=run.code?run.encode(chars):encode(chars,compatible)
    if(!encoded){
      draw(active,run.chars,prior,prior)
      send('readUnsupported',{version})
      return
    }
    commit(run,run.raw,encoded.raw,run.start+run.offsets[prior],run.start+encoded.offsets[end],typing,run.start,literal)
    Object.assign(run,encoded,{chars})
    present(active,run,start,end,marks,typed)
  }

  function structural(ctx,raw,at,literal){
    const {run,start}=ctx
    commit(run,run.raw,raw,run.start+run.offsets[start],run.start+at,false,run.start,literal)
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
      if(!run.raw && !start && !end && !active.nextSibling &&
          (!active.previousSibling || active.previousElementSibling?.matches('input[data-task]'))){
        const item=active.closest('li')
        if(item && item.querySelector('[data-write]')===active){
          if(item.matches('li li') && indentBlock(run.start,run.start,true))return
          if(backspaceAtStart(ctx))return
        }
        if(clearPrefix(ctx,true))return
      }
      const change=blockEnd(ctx,active)
      if(change)return structural(ctx,change.raw,change.at,literalInput(ctx,'',compatible))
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
    const offset=a.raw.length+separator.length
    commit(run,run.raw,raw,run.start+run.offsets[start],run.start+offset+b.offsets[0],false)
    const at=run.start+offset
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

  // A new item and a reloaded item share this boundary. Test the current
  // source too, so the start of a run after a link cannot remove a marker.
  function backspaceAtStart({run}){
    if(run.pending){
      const host=neighbor(active,false)
      if(host)focusHost(host,host.textContent.length)
      else active.blur()
      return true
    }
    const item=active.closest('li')
    if(item && !run.code && !run.table && item.querySelector('[data-write]')===active){
      const edit=unlist(sourceText(),run.start)
      if(edit){
        commit(run,edit.row,edit.raw,run.start+run.offsets[0],edit.caret,false,edit.base)
        typeset(edit.caret)
        return true
      }
    }
    const block=active.parentElement
    if(!active.previousSibling && block.matches('p') && block.previousElementSibling?.matches('ol,ul')){
      return joinListTail(block.previousElementSibling,run)
    }
    if(!run.join && !active.previousSibling && block.matches('p') &&
       block.previousElementSibling?.matches('p,h1,h2,h3,h4,h5,h6')){
      const left=block.previousElementSibling.lastElementChild
      if(left?.matches('a,code,img,.katex,.missing') && run.line===+block.previousElementSibling.dataset.line+2){
        const source=sourceText()
        const end=source.lastIndexOf('\n',source.lastIndexOf('\n',run.start-1)-1)
        const gap=source.slice(end,run.start)
        if(/^\n[ \t]*\n[ \t]*$/.test(gap)){
          record(end,gap,'',run.start+run.offsets[0],end,false)
          typeset(end)
          return true
        }
      }
    }
    if(!run.join || run.join.list)return clearPrefix({run})
    joinPrevious(run)
    return true
  }
  // A second Return on the empty last line ends a quote. Backspace at
  // the start of a heading or quote removes its format before joining text.
  function clearPrefix({run},enter=false){
    if(run.code || run.table || active.previousSibling || !run.prefix)return false
    const block=active.parentElement
    const source=sourceText()
    let start=run.start-run.prefix.length, value
    if(block.matches('h1,h2,h3,h4,h5,h6') && /^ {0,3}#{1,6}[ \t]+$/.test(run.prefix)){
      value=''
    }else if(block.matches('blockquote > p') && /^ {0,3}>[ \t]*$/.test(run.prefix)){
      if(start>=3 && source.slice(start-3,start)==='\n>\n'){
        start-=3;value='\n\n'
      }else value=start && source[start-2]!=='\n'?'\n':''
    }else return false
    if(!enter && !run.raw && !block.matches('h1,h2,h3,h4,h5,h6') && block.previousElementSibling && run.join)return false
    const at=start+value.length
    let stop=run.start
    if(!value && block.matches('h1,h2,h3,h4,h5,h6') && !active.nextSibling){
      const closing=source.slice(run.start+run.raw.length).match(/^[ \t]+#+[ \t]*(?=\n|$)/)
      if(closing){value=run.raw;stop+=run.raw.length+closing[0].length}
    }
    record(start,source.slice(start,stop),value,run.start+run.offsets[0],at,false)
    typeset(at)
    return true
  }

  // A paragraph after a list belongs at the very end of its last item.
  // Never skip over a nested block, an unrendered definition or a blank line.
  function joinListTail(list,run){
    let tail=list.lastElementChild
    while(tail?.matches('li,ol,ul,p'))tail=tail.lastElementChild
    if(!tail?.parentElement.matches('li,li > p'))return false
    const source=sourceText()
    const prior=runs[+tail.dataset.write]
    let end
    if(prior && tail.isContentEditable){
      end=prior.start+prior.raw.length
    }else if(tail.matches('a,code,img') && run.line===+tail.closest('[data-line]').dataset.line+2){
      // A trailing inline object has no editing host. Keep its spelling intact.
      end=source.lastIndexOf('\n',source.lastIndexOf('\n',run.start-1)-1)
    }else return false
    const separator=source.slice(end,run.start)
    if(!/^[ \t]*\n(?:[ \t]*>)*[ \t]*\n(?:[ \t]*>)*[ \t]*$/.test(separator))return false
    if(prior){
      joinPrevious(run,active,{separator,tail})
    }else{
      commit(run,separator,'',run.start+run.offsets[0],end,false,end)
      typeset(end)
    }
    return true
  }

  // Backspace at the start of a freshly split block reverses the delimiter
  // and joins both mark stacks as one undoable edit.
  function joinPrevious(run,right=active,{separator,soft,tail}=run.join){
    const block=right.parentElement
    const previous=soft?right.previousElementSibling:block.previousElementSibling
    const left=soft?(previous?.matches('br')?previous.previousElementSibling:previous)
      :tail ?? (previous && [...previous.querySelectorAll('[data-write]')].at(-1))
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
    // The following items may now belong to the same list again.
    if(tail)return typeset(prior.start+encoded.offsets[at])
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
    if(run.taskGap && value){
      const data=serialize(inserted(value,marks))
      return structural(ctx,' '+data.raw,1+data.offsets[value.length])
    }
    if(run.missingCell && value){
      const data=serialize(inserted(value,marks,true))
      const content=run.missingCell+data.raw
      return structural(ctx,content+' |',content.length)
    }
    if(value && !run.code && !run.table){
      const md=markdownInput(ctx,active,value,typed,compatible)
      const literal=typed && (md?.structural || md?.parsed)?literalInput(ctx,value,compatible):undefined
      if(md?.structural)return structural(ctx,md.raw,md.at,literal)
      if(md){
        if(md.parsed)return apply(run,md.chars,md.at,md.at,start,false,[],false,literal)
        // Delimiters which are still being typed stay visible and verbatim.
        // In particular, do not treat the first closing star of **x** as italic.
        commit(run,run.raw,md.raw,run.start+run.offsets[start],run.start+md.offsets[md.at],typing && start===end)
        Object.assign(run,{chars:md.chars,raw:md.raw,offsets:md.offsets})
        return present(active,run,md.at,md.at,[],typed)
      }
    }
    const additions=run.code?letters(value):inserted(value,marks,run.table)
    // Inside strong text the first delimiter may be temporarily escaped.
    // An explicit escape that came from disk must remain literal.
    if(typed && start<=10 && marks.length && /^[#*\[\]>]+$/.test(value)){
      for(const ch of additions)ch.authored=true
    }
    const next=run.chars.slice(0,start).concat(additions,run.chars.slice(end))
    const at=start+additions.length
    apply(run,next,at,at,ctx.prior??start,typing && start===end, value.includes('\n')?[]:marks,typed)
  }
  function focusCell(cell,end=false){
    const host=cell?.querySelector('[data-write][contenteditable]')
    if(!host)return
    focusHost(host,end?host.textContent.length:0)
    host.scrollIntoView({block:'nearest',inline:'nearest'})
  }
  function tableAction(cell,action,value){
    if(!runs || composition || !cell?.isConnected || !article.contains(cell))return false
    const table=cell.closest('table'),left=table.parentElement.scrollLeft
    const position={line:+table.dataset.line,row:cell.parentElement.rowIndex,col:cell.cellIndex}
    const source=sourceText(),edit=changeTable(source,blockTokens,position,action,value)
    if(!edit)return false
    const ctx=context()
    const previous=ctx && cell.contains(active)?ctx.run.start+ctx.run.offsets[ctx.start]:edit.previous
    record(0,source,edit.text,previous,edit.caret,false)
    typeset(edit.caret)
    if(!edit.removed){
      const next=article.querySelector('table[data-line="'+edit.line+'"]')
      if(next){
        next.parentElement.scrollLeft=left
        focusCell(next.rows[edit.row]?.cells[edit.col],action==='paste')
      }
    }else if(!active){
      const next=[...article.querySelectorAll('[data-write][contenteditable]')].find(el=>runs[+el.dataset.write].start>=edit.caret)
      if(next)focusHost(next,0)
      else surface.end()
    }
    return true
  }
  function pasteCells(cell,text,rows,cols,areas){
    const source=clipboardRows(text,cols===1?rows:0)
    const encode=value=>inserted(value,[],true).map(c=>c.raw).join('')
    if(areas){
      const data=(source??[[text.replace(/\r\n?/g,'\n').replaceAll('\0','')]]).map(line=>line.map(encode))
      tableAction(cell,'area-paste',{areas,data})
    }else if(source){
      tableAction(cell,'paste',source.map(line=>line.map(encode)))
    }else {
      if(!rows || !cols)return false
      const value=encode(text.replace(/\r\n?/g,'\n').replaceAll('\0',''))
      tableAction(cell,'paste',Array.from({length:rows},()=>Array(cols).fill(value)))
    }
    return true
  }
  function tableTab(back){
    const cell=active.closest('td,th'),table=cell.closest('table')
    const cells=[...table.querySelectorAll('th,td')]
    const next=cells[cells.indexOf(cell)+(back?-1:1)]
    if(next)focusCell(next,true)
    else if(!back)tableAction(cell,'tab')
  }
  function indentBlock(prior,end,back,wide=false){
    const source=sourceText()
    const edit=indentMarkdown(source,prior,end,back,blockTokens(source),true)
    if(!edit)return false
    record(0,source,edit.text,prior,edit.start,false)
    typeset(wide?null:edit.start,edit.end-edit.start)
    return true
  }
  function rangeChanged(info){
    if(!info?.a || !info.b)return
    const a=runs[+info.a.host.dataset.write],b=runs[+info.b.host.dataset.write]
    if(!a || !b || a.chars.length<info.a.at || b.chars.length<info.b.at)return
    const start=info.all?0:a.start+a.offsets[info.a.at]
    const end=info.all?sourceText().length:b.start+b.offsets[info.b.at]
    if(!(end>start))return
    const styles=['range']
    if(a.chars[info.a.at])styles.push(...a.chars[info.a.at].marks.map(m=>tags[m]))
    send('writing',{version,caret:start,length:end-start,styles})
    const r=getSelection().getRangeAt(0).getBoundingClientRect()
    if(!info.all && r.height)send('readToolbar',{version,rect:{x:r.x,y:r.y,width:r.width,height:r.height}})
  }
  function changeRange(info,operation){
    if('back' in operation){
      const a=runs[+info.a.host.dataset.write],b=runs[+info.b.host.dataset.write]
      if(!a || !b || a.code || b.code || a.table || b.table)return false
      return indentBlock(a.start,b.start+b.raw.length,operation.back,true)
    }
    const edit=rangeOperation(info,runs,sourceText(),compatible,operation)
    if(!edit){send('readUnsupported',{version});return false}
    const {base,before,value,previous,caret}=edit
    if(before!==value)record(base,before,value,previous,caret,false)
    typeset(operation.marker?null:caret)
    return true
  }
  function replaceHits(matches,text){
    if(!runs || composition || !matches.length)return 0
    const edit=replaceMatches(matches,runs,sourceText(),text.replace(/\r\n?/g,'\n').replace(/\0/g,''),compatible)
    if(!edit)return 0
    const {base,before,value,count}=edit
    if(before!==value){
      record(base,before,value,base,base,false)
      typeset(null)
    }
    return count
  }
  function moveBlock(block,above,below,last){
    if(!runs || composition || !block.isConnected)return
    const source=sourceText()
    const ctx=context()
    const previous=ctx?ctx.run.start+ctx.run.offsets[ctx.start]:null
    const host=block.querySelector('[data-write][contenteditable]')
    const at=ctx && block.contains(active)?previous:runs[+host?.dataset.write]?.start
    const edit=reorder(source,+block.dataset.line,+above?.dataset.line,+below?.dataset.line,at,+last.dataset.line)
    if(!edit || edit.text===source)return
    record(0,source,edit.text,previous??edit.previous,edit.caret,false)
    typeset(edit.caret)
    if(!active){
      send('writing',{version})
      deferFinish()
    }
  }
  // Only convert a complete, independently mapped top-level block. Reparse
  // the candidate and reject a conversion that would drop text or a link.
  function convert(prefix,trigger,rows,columns){
    const ctx=context()
    if(!ctx || ctx.run.code || !active.matches('#paper > :is(p,h1,h2,h3,h4,h5,h6) > [data-write]:only-child'))return
    const {run,start}=ctx
    const old=active.parentElement
    const base=run.start-run.prefix.length
    // A command after a space inserts a new block. Only its trigger and the
    // separating space disappear, never the existing text or its formatting.
    const suffix=trigger && trigger<run.chars.length
    if(prefix==='image' || prefix==='link'){
      // Leave the query selected while the native picker is open. Cancellation
      // must not change the file; confirmation replaces exactly that query.
      focusHost(active,start-trigger+(suffix?1:0),start)
      send('readInsert',{version,value:prefix})
      return
    }
    if(suffix || prefix==='table' || prefix==='rule' || run.pending || trigger && !prefix){
      const head=suffix?encode(run.chars.slice(0,start-trigger),compatible)?.raw:''
      if(head==null)return send('readUnsupported',{version})
      const previous=run.start+run.offsets[start]
      const lead=head?run.prefix+head+'\n\n':''
      let body=prefix,at=prefix.length
      if(prefix==='table'){body=emptyTable(rows,columns);at=2}
      if(prefix==='rule'){body='---\n\n';at=5}
      if(prefix==='code'){body='\x60\x60\x60\n\n\x60\x60\x60';at=4}
      const gap=run.pending??''
      const next=gap+lead+body
      const caret=base+gap.length+lead.length+at
      if(!next && run.pending)return
      record(base,run.prefix+run.raw,next,previous,caret,false)
      return typeset(caret)
    }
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
  function resume(caret=0,length=0){
    if(!runs || composition || selection.wide())return false
    if(context())return true
    const hosts=article.querySelectorAll('[data-write][contenteditable=true]')
    let fallback
    for(const el of hosts){
      const run=runs[+el.dataset.write]
      if(!run || run.code)continue
      if(!fallback)fallback=el
      if(caret<run.start || caret>run.start+run.raw.length)continue
      const position=n=>run.chars.length && Math.max(0,run.offsets.findLastIndex(offset=>offset<=n-run.start))
      const end=caret+length
      focusHost(el,position(caret),position(end<=run.start+run.raw.length?end:caret))
      return true
    }
    if(fallback)focusHost(fallback,0)
    else surface.end()
    return !!active
  }
  function format(marker,caret,length){
    if(selection.wide() && tags[marker])return selection.format(marker)
    if(!active && !resume(caret,length))return false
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
        if(ctx.start===0 && type==='deleteContentBackward')return backspaceAtStart(ctx)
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
    if(ctx.run.table && text?.includes('\t') && pasteCells(active.closest('th,td'),text))return
    if(text)replace(ctx,text,false)
    else if(event.isTrusted && !ctx.run.code &&
            [...(event.clipboardData?.items??[])].some(item=>item.type.startsWith('image/'))){
      announce()
      send('readInsert',{version,value:'pasteImage'})
    }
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
  function neighbor(host,forward){
    const walk=document.createTreeWalker(article,NodeFilter.SHOW_ELEMENT,{
      acceptNode:el=>el.matches('[data-write][contenteditable=true]')?NodeFilter.FILTER_ACCEPT:NodeFilter.FILTER_SKIP
    })
    walk.currentNode=host
    return forward?walk.nextNode():walk.previousNode()
  }
  function navigate(event,ctx){
    const {start,end,run}=ctx
    if(start!==end || event.shiftKey || event.metaKey || event.altKey || event.ctrlKey)return
    const forward=event.key==='ArrowRight'||event.key==='ArrowDown'
    const vertical=event.key==='ArrowUp'||event.key==='ArrowDown'
    const caret=getSelection().getRangeAt(0).getBoundingClientRect()
    const rect=active.getBoundingClientRect()
    if(vertical && caret.height){
      const lineHeight=parseFloat(getComputedStyle(active).lineHeight)
      const extra=forward?rect.bottom-caret.bottom:caret.top-rect.top
      if(extra>lineHeight*.75)return
    }else if(start!==(forward?run.chars.length:0))return
    let target=neighbor(active,forward)
    if(vertical && run.table){
      const cell=active.closest('th,td'),table=cell.closest('table')
      const row=table.rows[cell.parentElement.rowIndex+(forward?1:-1)]
      if(row)target=row.cells[cell.cellIndex]?.querySelector('[data-write][contenteditable]')
      else while(target && table.contains(target))target=neighbor(target,forward)
    }else if(vertical && caret.height){
      while(target && target.parentElement===active.parentElement){
        const r=target.getBoundingClientRect()
        if(forward?r.top>=caret.bottom:r.bottom<=caret.top)break
        target=neighbor(target,forward)
      }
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
    if(e.defaultPrevented || !active || composition || e.isComposing)return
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
      }else if(ctx?.run.table){
        e.preventDefault()
        tableTab(e.shiftKey)
      }else if(ctx){
        e.preventDefault()
        const {run,start,end}=ctx
        if(run.pending || !run.raw && !run.prefix && !e.shiftKey){
          if(!e.shiftKey)replace(ctx,'　　',false)
          return
        }
        indentBlock(run.start+run.offsets[start],run.start+run.offsets[end],e.shiftKey)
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
      if(ctx && ctx.start===0 && ctx.end===0 && backspaceAtStart(ctx)){
        e.preventDefault()
        return
      }
    }
    if(e.key==='Enter'){
      const ctx=context()
      if(ctx){
        e.preventDefault()
        if((e.metaKey || e.ctrlKey) && (ctx.run.code || ctx.run.table))insertBeside(active)
        else split(ctx,e.shiftKey)
      }
      return
    }
    if(e.key==='Escape'){e.preventDefault();active.blur();return}
    if(e.metaKey || e.ctrlKey){
      const key=e.key.toLowerCase()
      if(key==='b'||key==='i'){e.preventDefault();format(key==='b'?'**':'*')}
      if(key==='z'){e.preventDefault();send('readHistory',{version,redo:e.shiftKey})}
    }
  })
  function mount(next,rev,caret,source,live=false,length=0,focusEmpty=true){
    column=null
    tools.reset()
    cells.reset()
    tables.mount()
    selection.reset()
    clearTimeout(finishTimer)
    cursor.hide()
    if(!live){sequence=0;dirty=false}
    runs=next;version=rev;active=null;composition=null;sticky=null;styleKey=''
    if(!runs){surface.mount(source,false);return}
    if(!article.childNodes.length && /^[\t \n]*$/.test(source))emptyParagraph(0,0)
    const startWriting=focusEmpty && caret==null && !live
    let previous
    for(const el of article.querySelectorAll('[data-write]')){
      const run=runs[+el.dataset.write]
      if(!run || el.querySelector('a,button,input,img'))continue
      if(run.table){
        for(const br of el.querySelectorAll('br'))br.replaceWith('\n')
        el.normalize()
        cellEnd(el)
        if(!run.text && !run.objectEdge){
          const br=document.createElement('br')
          br.dataset.cellBlank=''
          el.append(br)
        }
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
        }else if((/^\n(?:[ \t]*>)*[ \t]*\n(?:[ \t]*>)*[ \t]*$/.test(gap) ||
                 gap==='\n' && previous.parentElement.matches('h1,h2,h3,h4,h5,h6')) &&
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
    surface.mount(source,startWriting)
    // A table's final pipe or a rendered object may be the end of a paste,
    // yet have no text position of its own. Keep the next keystroke in view.
    if(!active && caret!=null && caret>=source.length-(source.endsWith('\n')?1:0))surface.end()
  }
  return {mount,format,resume,replaceHits,
    selectAll(){cells.reset();return selection.selectAll()},
    blur(){cells.reset();selection.reset();active?.blur()}}
}
