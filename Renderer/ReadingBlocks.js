import {blockTokens} from './Markdown.js'

// Keep row identity across a splice. Token maps include child items and may
// consume trailing whitespace. The blank lines between blocks belong to the gap.
const leading=/^[ \t]*(?:>[ \t]*)*/
const blank=row=>row && !row.block && /^[ \t>]*$/.test(row.text)
function parse(source){
  const rows=source.split('\n').map((text,index)=>({text,index}))
  const groups=[]
  for(const t of blockTokens(source)){
    if(t.type==='reading_space' && t.meta.kind==='paragraph'){
      const {line,prefix}=t.meta
      rows[line].block={first:line,end:line+1,prefix}
      continue
    }
    if(!t.map || t.nesting<0 || t.type==='inline')continue
    if(t.tag==='ol' || t.tag==='ul'){
      groups[t.level]={first:t.map[0],ordered:t.tag==='ol',marker:t.markup,start:Number(t.attrGet('start')??1),count:0}
      continue
    }
    const first=t.map[0],row=rows[first]
    const group=t.tag==='li'?groups[t.level-1]:null
    const ordinal=group?group.start+group.count++:null
    if(row.block)continue
    let end=t.map[1]
    // A fence left open at EOF must acquire a matching end if another
    // block follows it after the move. Its trailing blank lines are code.
    const open=t.type==='fence' && (end===first+1 ||
      t.content.replace(/\n$/,'').split('\n').length===end-first-1 && t.content.length>0)
    if(!open)while(end>first+1 && !rows[end-1].text.trim())end--
    let prefix=t.level?row.text.match(leading)[0]:''
    if(t.tag==='blockquote')prefix=prefix.slice(0,Math.max(0,prefix.lastIndexOf('>')))
    row.block={first,end,prefix,group,ordinal,close:open?prefix+t.markup:null}
  }
  const eol=rows.length>1 && rows.at(-1).text==='' && !rows.at(-1).block
  if(eol)rows.pop()
  return {rows,eol}
}
function indent(rows,from,to){
  if(from===to)return
  for(const row of rows){
    const body=row.text.startsWith(from)?row.text.slice(from.length):row.text
    row.text=body?to+body:to.trimEnd()
  }
}
function offset(rows,i){
  let pos=0
  for(let n=0;n<i;n++)pos+=rows[n].text.length+1
  return pos
}

// Use the parsed item boundary, not the visible first line. A child list,
// continuation line or fenced example belongs to the original item.
export function insertItem(source,line,before){
  const {rows,eol}=parse(source)
  const item=rows[line]?.block
  if(!item?.group)return
  const marker=rows[line].text.match(/^([ \t>]*)(?:[-+*]|\d+[.)])([ \t]+|$)(\[[xX ]\](?:[ \t]+|$))?/)
  if(!marker)return
  const {group}=item
  const index=before?line:item.end
  const text=marker[1]+(group.ordered?item.ordinal+(before?0:1):'')+
    group.marker+(marker[2]||' ')+(marker[3]?'[ ] ':'')
  rows.splice(index,0,{text})
  if(group.ordered)for(let n=index+1;n<rows.length;n++){
    const block=rows[n].block
    if(block?.group===group)number(rows,n,block.ordinal+1)
  }
  const caret=offset(rows,index)+text.length
  return {text:rows.map(r=>r.text).join('\n')+(eol?'\n':''),caret}
}

// Markdown renders consecutive list numbers even if all markers say "1.".
// On splitting the list, the new first item needs its actual displayed number.
function number(rows,i,value){
  const row=rows[i],old=row.text
  row.text=old.replace(/^([ \t>]*)(\d+)(?=[.)])/,(_,prefix)=>prefix+value)
  const shift=row.text.length-old.length
  if(!shift)return
  for(let j=i+1;j<rows.length && rows[j].index<row.block.end && rows[j].index>row.index;j++){
    if(!rows[j].text.trim())continue
    rows[j].text=rows[j].text.replace(leading,s=>{
      if(!s)return s
      return shift>0?s+' '.repeat(shift):s.slice(0,Math.max(s.lastIndexOf('>')+1,s.length+shift))
    })
  }
}

export function reorder(source,line,aboveLine,belowLine,at,lastLine=line){
  const {rows,eol}=parse(source)
  const from=rows[line]?.block,above=rows[aboveLine]?.block,below=rows[belowLine]?.block
  const last=rows[lastLine]?.block
  if(!from || !last || last.first<line || (!above && !below))return
  const stop=Math.max(from.end,last.end)
  const down=!below || below.first>line
  if(down && !above)return
  const slot=down?Math.min(above.end,below?.first??rows.length):below.first
  if(slot>=line && slot<=stop)return
  const begin=offset(rows,line)
  const previous=at??begin
  let focus=line,column=previous-begin
  while(focus<stop-1 && column>rows[focus].text.length)column-=rows[focus++].text.length+1
  const anchor=rows[focus],width=anchor.text.length
  const boundary=rows[slot]
  const moved=rows.splice(line,stop-line)
  // Close the old gap without consuming intentional empty paragraphs.
  if(blank(rows[line]) && (!line || blank(rows[line-1])))rows.splice(line,1)
  else if(line===rows.length && blank(rows[line-1]))rows.pop()
  else if(line && line<rows.length && !blank(rows[line-1]) && !blank(rows[line]) &&
          !rows[line].block?.group)rows.splice(line,0,{text:''})

  const insertion=boundary?rows.indexOf(boundary):rows.length
  if(insertion<0)return
  const original=from.group===last.group?from.group:null
  // At the end of a nested list the same gap borders two levels. Preserve
  // the level of a sibling being reordered, even if a parent item follows it.
  const sibling=original && above?.group===original && above.prefix.length>(below?.prefix.length??0)
  const prefix=sibling?above.prefix:below?.prefix??''
  const neighbor=sibling?original:below?.group??(above?.prefix===prefix?above?.group:null)
  const group=original && neighbor && original.ordered===neighbor.ordered?neighbor:null
  indent(moved,from.prefix,prefix)
  if(original)for(const row of moved){
    if(row.block?.group!==original)continue
    if(group && group!==original){
      row.text=row.text.replace(/^([ \t>]*\d*)(?:[.)]|[-+*])(?=\s|$)/,(_,start)=>start+group.marker)
    }
    row.block.group=group
  }
  const before=rows.slice(0,insertion),after=rows.slice(insertion)
  if(above?.close && down)before.push({text:above.close})
  if(last.close && after.length)moved.push({text:prefix+last.close.slice(last.prefix.length)})
  // Keep tight list siblings tight. Other blocks need a real paragraph
  // boundary on either side so they can't become a lazy list continuation.
  const pad={text:prefix.trimEnd()}
  const tightBefore=group && (above?.group===group || above?.end>slot || below?.group===group && slot>group.first)
  const tightAfter=group && (below?.group===group || sibling && below?.group)
  if(before.length && !blank(before.at(-1)) && !tightBefore)before.push(pad)
  if(after.length && !blank(after[0]) && !tightAfter)after.unshift(pad)
  const result=before.concat(moved,after)
  if(original?.ordered){
    if(!group)number(result,before.length,from.ordinal)
    const counts=new Map()
    for(const [i,row] of result.entries()){
      const list=row.block?.group
      if(!list || list!==original && list!==group)continue
      const next=counts.get(list)??list.start
      number(result,i,next)
      counts.set(list,next+1)
    }
  }
  if(below?.group?.ordered && below.group!==group && below.group!==original && below.ordinal!==below.group.start){
    number(result,result.findIndex(row=>row.block===below),below.ordinal)
  }
  const caret=offset(result,result.indexOf(anchor))+Math.max(0,column+anchor.text.length-width)
  const text=result.map(r=>r.text).join('\n')+(eol?'\n':'')
  return {text,caret,previous}
}
