import paragraph from 'markdown-it/lib/rules_block/paragraph.mjs'

// Enter followed by Tab creates an empty child. A bare "- " at that depth
// would otherwise turn its parent into a Setext heading. End only the parent
// paragraph here, then let the regular list rule parse the new line.
export function emptyChildren(md){
  md.block.ruler.before('lheading','empty_child',(state,start,end,silent)=>{
    const next=start+1
    if(silent || !state.blkIndent || next>=end || state.parentType!=='list')return false
    const indent=state.sCount[next]-state.blkIndent
    if(indent<0 || indent>3)return false
    const row=state.src.slice(state.bMarks[next]+state.tShift[next],state.eMarks[next])
    if(!/^(?:[-+*]|\d{1,9}[.)])[ \t]+$/.test(row))return false
    return paragraph(state,start,next)
  })
}

// The reading view and the native source editor both address the same UTF-16
// Markdown buffer. Move whole items, including continuations and descendants.
const marker=/^((?:[ \t]*>[ \t]?)*)([ \t]*)([-+*]|\d{1,9}[.)])([ \t]+|$)/
const width=s=>[...s].reduce((n,c)=>n+(c==='\t'?4-n%4:1),0)

function listTree(tokens,lines,first,last){
  const stack=[],lists=[]
  let current,code=false
  for(const t of tokens){
    if(t.type==='list_item_close'){stack.pop();continue}
    if(t.type==='ordered_list_close'||t.type==='bullet_list_close'){lists.pop();continue}
    if(!t.map)continue
    const [line,stop]=t.map
    if((t.type==='fence'||t.type==='code_block') && line<=first && first<stop)code=true
    if(t.type==='ordered_list_open'||t.type==='bullet_list_open'){
      const group={items:[],start:Number(t.attrGet('start')??1),ordered:t.tag==='ol'}
      lists.push(group)
      if(stack.length)stack.at(-1).children.push(group)
    }
    if(t.type!=='list_item_open')continue
    const parts=lines[line].match(marker)
    const group=lists.at(-1)
    let end=stop
    while(end>line+1 && /^[ \t>]*$/.test(lines[end-1]))end--
    const item={line,end,group,children:[],parent:stack.at(-1),index:group.items.length}
    if(parts){
      const [,quote,pad,mark,gap]=parts
      const depth=width(pad),space=width(gap)
      Object.assign(item,{quote,depth,mark,body:depth+mark.length+(space>0 && space<=4?space:1)})
    }
    stack.push(item)
    group.items.push(item)
    if(line<=first && first<end && parts)current=item
  }
  if(code || !current)return {code}
  const items=current.group.items.filter(item=>item.index>=current.index && item.line<=last)
  return last<items.at(-1).end?{items}:{}
}

function shiftList(lines,items,back){
  const first=items[0],source=first.group
  const parent=back?first.parent:source.items[first.index-1]
  if(!parent || !parent.mark || !items.every(i=>i.mark && i.quote===parent.quote))return false
  const children=parent.children.at(-1)
  const destination=back?parent.group:children
  const depth=back?parent.depth:children?.items[0]?.depth??parent.body
  const delta=depth-first.depth
  if(!delta)return false
  const shifts=new Map(),numbers=new Map()
  function shift(item,by,includeMarker){
    if(!by)return
    for(let n=item.line+(includeMarker?0:1);n<item.end;n++)shifts.set(n,(shifts.get(n)??0)+by)
  }
  for(const item of items)shift(item,delta,true)
  // Renumber the two affected sibling sets. A change from 9. to 10.
  // also moves the continuation of that item by one column.
  if(source.ordered){
    const numbered=(item,n)=>{
      if(!item.mark)return
      numbers.set(item.line,String(n))
      shift(item,String(n).length+1-item.mark.length,false)
    }
    source.items.slice(first.index+items.length).forEach((it,i)=>numbered(it,source.start+first.index+i))
    const same=destination?.ordered && destination.items[0]?.mark?.at(-1)===first.mark.at(-1)
    const index=back?parent.index+1:destination?.items.length??0
    const start=same?destination.start+index:1
    items.forEach((item,i)=>numbered(item,start+i))
    if(same && back)destination.items.slice(index).forEach((it,i)=>numbered(it,start+items.length+i))
  }
  for(const [n,by] of shifts){
    if(!lines[n].trim() || !by)continue
    const row=lines[n],at=row.startsWith(first.quote)?first.quote.length:0
    const rest=row.slice(at),pad=rest.match(/^[ \t]*/)[0]
    lines[n]=row.slice(0,at)+' '.repeat(Math.max(0,width(pad)+by))+rest.slice(pad.length)
  }
  for(const [n,value] of numbers)lines[n]=lines[n].replace(/^([ \t>]*)(\d+)(?=[.)])/,(_,prefix)=>prefix+value)
  return true
}

export function indentMarkdown(text,start,end,back,tokens,reading=false){
  const lines=text.split('\n')
  const first=text.slice(0,start).split('\n').length-1
  const last=first+(end>start?text.slice(start,end-1).split('\n').length-1:0)
  const {items,code}=listTree(tokens,lines,first,last)
  const original=lines.slice()
  if(items){
    if(!shiftList(lines,items,back))return
  }else{
    // Four leading ASCII spaces would turn a reading paragraph into code.
    // Use visible CJK spacing in prose and ordinary spaces in Markdown source.
    const prose=reading && !code
    for(let i=first;i<=last;i++){
      const row=lines[i]
      if(first!==last && !row.trim())continue
      const lead=prose?row.match(/^(?:[ \t]*>[ \t]?)*(?:#{1,6}[ \t]+)?/)[0]:''
      const body=row.slice(lead.length)
      lines[i]=lead+(back?body.replace(prose?/^　{1,2}/:/^(?:\t| {1,4}|　{1,2})/,''):(prose?'　　':'    ')+body)
    }
  }
  const next=lines.join('\n')
  if(next===text)return
  function remap(pos){
    let old=0,now=0
    for(let i=0;i<lines.length;i++){
      const row=original[i]
      if(pos<=old+row.length)return now+Math.max(0,pos-old+lines[i].length-row.length)
      old+=row.length+1
      now+=lines[i].length+1
    }
    return next.length
  }
  return {text:next,start:remap(start),end:remap(end)}
}
