import {encode,inserted,toggled,tags,letters} from './ReadingModel.js'

// Resolve a DOM selection into actual writing hosts. A drag can start or
// end at a block edge instead of a text node, especially on an empty line.
export function selectedRange(article,scope){
  const selection=getSelection()
  if(!selection.rangeCount)return
  const range=selection.getRangeAt(0)
  const hosts=Array.from(article.querySelectorAll('[data-write][contenteditable=true]'))
  const all=scope===article
  function point(node,offset,first){
    let host=(node.nodeType===1?node:node.parentElement)?.closest('[data-write]')
    if(!host){
      host=first?hosts.find(el=>range.intersectsNode(el)):hosts.findLast(el=>range.intersectsNode(el))
      if(!host)return
      return {host,index:hosts.indexOf(host),at:first?0:host.textContent.length}
    }
    const part=document.createRange()
    part.selectNodeContents(host)
    part.setEnd(node,offset)
    return {host,index:hosts.indexOf(host),at:part.toString().length}
  }
  const a=point(range.startContainer,range.startOffset,true),b=point(range.endContainer,range.endOffset,false)
  if(a && b && a.index>=0 && b.index>=a.index)return {a,b,hosts,all,scope}
  if(all)return {all}
}

// Native WebKit drags can begin on the scrolling frame, a blank cell's
// placeholder, or the actual text. Check both ends of the DOM range. Never
// infer a whole table just from the selected text (empty cells have none).
export function selectedTableRows(article){
  const selection=getSelection()
  if(selection.rangeCount!==1 || selection.isCollapsed)return
  const r=selection.getRangeAt(0)
  const element=node=>node.nodeType===1?node:node.parentElement
  const common=element(r.commonAncestorContainer)
  if(!common || !article.contains(common) || common.closest('td,th'))return
  const start=element(r.startContainer),end=element(r.endContainer)
  const table=start.closest('table')??end.closest('table')??
    Array.from(common.querySelectorAll('table')).find(t=>r.intersectsNode(t))
  if(!table || !table.rows.length || !article.contains(table))return
  function empty(range){
    return range.collapsed || !range.toString().trim() && !range.cloneContents().querySelector(
      'a,img,code,table,hr,input,svg,.katex,.missing,br:not([data-cell-blank],[data-cell-end])')
  }
  function covered(first){
    const node=first?r.startContainer:r.endContainer
    const point=first?r.startOffset:r.endOffset
    const row=element(node).closest('tr')??(first?table.rows[0]:table.rows[table.rows.length-1])
    if(row.closest('table')!==table)return
    const cell=row.cells[first?0:row.cells.length-1]
    if(!cell || !r.intersectsNode(cell))return
    const gap=document.createRange()
    if(cell.contains(node)){
      gap.selectNodeContents(cell)
      if(first)gap.setEnd(node,point)
      else gap.setStart(node,point)
    }else if(!table.contains(node)){
      if(first){gap.setStart(node,point);gap.setEndBefore(table)}
      else {gap.setStartAfter(table);gap.setEnd(node,point)}
    }
    if(empty(gap))return row
  }
  const top=covered(true),bottom=covered(false)
  if(!top || !bottom || bottom.rowIndex<top.rowIndex)return
  const rows=bottom.rowIndex-top.rowIndex+1
  return {cell:top.cells[0],rows,whole:rows===table.rows.length}
}

// Leave delimiters, attributes and non-selected source intact. Formatting is
// encoded per fragment, so emphasis cannot spill across a paragraph boundary.
export function rangeOperation(info,runs,source,compatible,{marker,text,raw=false}){
  if(!info)return
  const {a,b,hosts,all,scope}=info
  if(all && !marker){
    const value=raw?text:encode(inserted(text,[]),compatible)?.raw
    if(value==null)return
    return {base:0,before:source,value,caret:value.length,previous:0}
  }
  if(!a || !b)return
  const first=runs[+a.host.dataset.write],last=runs[+b.host.dataset.write]
  if(!first || !last || first.start>last.start || a.at>first.chars.length || b.at>last.chars.length)return
  const previous=first.start+first.offsets[a.at]
  const base=first.start,end=last.start+last.raw.length
  const before=source.slice(base,end)
  // A visual table or code-block boundary is not a Markdown delimiter that
  // can be deleted independently. Keep the structure and edit its cells/lines.
  if(marker || first.table || last.table || first.code || last.code){
    const fragments=hosts.slice(a.index,b.index+1).map(el=>runs[+el.dataset.write]).filter(Boolean)
    const parts=fragments.map(run=>({
      run,start:run===first?a.at:0,end:run===last?b.at:run.chars.length
    }))
    const enable=marker && !parts.every(p=>p.run.chars.slice(p.start,p.end).every(
      c=>c.marks.some(m=>tags[m]===tags[marker])))
    let value='',at=base,caret=previous
    for(const {run,start,end:to} of parts){
      if(run.start<at || run.start+run.raw.length>end || run.missingCell)continue
      value+=source.slice(at,run.start)
      let chars=run.chars
      if(marker && !run.code){
        chars=chars.map((c,i)=>i<start||i>=to?c:{...c,marks:toggled(c.marks,marker,enable)})
      }else if(!marker){
        const addition=run===first?(run.code?letters(text):inserted(text,[],run.table)):[]
        chars=chars.slice(0,start).concat(addition,chars.slice(to))
      }
      const encoded=run.code?run.encode(chars):encode(chars,compatible)
      if(!encoded)return
      if(run===first)caret=base+encoded.offsets[start+(marker?0:text.length)]
      value+=encoded.raw
      at=run.start+run.raw.length
    }
    return {base,before,value:value+source.slice(at,end),caret,previous}
  }
  // A whole paragraph selected with Cmd+A can contain an object on either
  // edge (link, image, inline code). Include its original spelling as well.
  if(scope?.matches('p,h1,h2,h3,h4,h5,h6,li')){
    const rows=source.split('\n')
    const start=base-(scope.matches('li') && scope.classList.contains('task')?0:
      Math.max(0,base-source.lastIndexOf('\n',base-1)-1-first.prefix.length))
    const stop=source.indexOf('\n',end)
    const finish=stop<0?source.length:stop
    if(rows[first.line]!=null && !scope.querySelector('ul,ol,table')){
      const value=raw?text:encode(inserted(text,[]),compatible)?.raw
      if(value!=null)return {base:start,before:source.slice(start,finish),value,previous,caret:start+value.length}
    }
  }
  const left=first.chars.slice(0,a.at),right=last.chars.slice(b.at)
  const valueChars=inserted(text,first.chars[a.at]?.marks??[],false)
  const encoded=encode(left.concat(valueChars,right),compatible)
  if(!encoded)return
  const caret=base+encoded.offsets[left.length+valueChars.length]
  return {base,before,value:encoded.raw,previous,caret}
}

// The find bar highlights visible text nodes. Never use global substitution
// on Markdown: the query could also match a URL, fence, delimiter or file path.
export function replaceMatches(matches,runs,source,replacement,compatible){
  const groups=new Map()
  for(const mark of matches){
    const host=mark?.closest('[data-write][contenteditable=true]')
    if(!host?.isConnected)continue
    if(!groups.has(host))groups.set(host,new Set())
    groups.get(host).add(mark)
  }
  const patches=[]
  let count=0
  for(const [host,hits] of groups){
    const run=runs[+host.dataset.write]
    if(!run || run.missingCell || source.slice(run.start,run.start+run.raw.length)!==run.raw)continue
    const walker=document.createTreeWalker(host,NodeFilter.SHOW_TEXT)
    const original=run.chars,chars=[]
    let start=0,offset=0,hitsInHost=0
    while(walker.nextNode()){
      const node=walker.currentNode
      if(hits.has(node.parentElement)){
        const marks=original[offset]?.marks??[]
        const addition=run.code?letters(replacement):inserted(replacement,marks,run.table)
        for(let i=start;i<offset;i++)chars.push(original[i])
        for(const ch of addition)chars.push(ch)
        start=offset+node.length
        hitsInHost++
      }
      offset+=node.length
    }
    if(!hitsInHost || offset!==original.length)continue
    for(let i=start;i<original.length;i++)chars.push(original[i])
    const encoded=run.code?run.encode(chars):encode(chars,compatible)
    if(!encoded)continue
    patches.push({start:run.start,end:run.start+run.raw.length,raw:encoded.raw})
    count+=hitsInHost
  }
  if(!patches.length)return
  patches.sort((a,b)=>a.start-b.start)
  const base=patches[0].start,end=patches.at(-1).end
  let value='',pos=base
  for(const patch of patches){
    if(patch.start<pos)return
    value+=source.slice(pos,patch.start)+patch.raw
    pos=patch.end
  }
  return {base,before:source.slice(base,end),value,count}
}
