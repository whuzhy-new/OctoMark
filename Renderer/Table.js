import {indices,spans} from './TableAreas.js'

// Row and column indices in the editor always refer to visible cells.
// The Markdown alignment rule is syntax, never a selectable row.
export function emptyTable(rows=3,columns=3){
  const row='|'+'  |'.repeat(columns)
  return [row,'|'+' --- |'.repeat(columns),...Array(rows-1).fill(row)].join('\n')
}

// Keep the author's spelling of inline Markdown. markdown-it considers a
// pipe escaped if the character immediately before it is a backslash.
export function tableLine(line,header=false,firstContent){
  // "- name | area" can be a literal first cell. "- | name | area |"
  // can start a table nested inside a list. Trust the token, not the dash.
  const prefix=line.match(header?/^(?:[ \t]*(?:>[ \t]?|(?:[-+*]|\d{1,9}[.)])[ \t]+))*[ \t]*/:/^(?:[ \t]*>[ \t]?)*[ \t]*/)[0]
  const parts=line.slice(prefix.length).split(/(?<!\\)\|/u)
  const leading=parts.length>1 && !parts[0].trim()
  if(leading)parts.shift()
  const trailing=parts.length>0 && !parts.at(-1).trim() && line.includes('|')
  if(trailing)parts.pop()
  if(header && firstContent!=null && parts[0]?.trim().replaceAll('\\|','|')!==firstContent)return tableLine(line)
  const starts=[]
  let start=prefix.length+(leading?1:0)
  for(const part of parts){
    starts.push(start)
    start+=part.length+1
  }
  return {line,prefix,leading,trailing,cells:parts,starts}
}

function offset(row,col){
  const value=row.cells[col]
  if(value==null)return row.line.length
  return row.starts[col]+(value.trim()?value.length-value.trimStart().length:Math.floor(value.length/2))
}

function columnAt(row,n){
  return Math.max(0,row.starts.findLastIndex(start=>n>=start))
}

// Use the parser's table boundaries even for quoted or indented tables.
// A divider belongs to the header when the caret is in the source editor.
export function tableAt(source,tokens,position){
  const native=typeof position==='number'
  const line=native?source.slice(0,position).split('\n').length-1:position.line
  const token=tokens.find(t=>t.type==='table_open' && (native?
    t.map[0]<=line && line<t.map[1]:t.map[0]===line))
  if(!token)return null
  const [first,last]=token.map
  const lines=source.split('\n')
  let start=0
  for(let i=0;i<first;i++)start+=lines[i].length+1
  const raw=lines.slice(first,last)
  const end=start+raw.join('\n').length
  const firstContent=tokens[tokens.indexOf(token)+4]?.content
  const rows=raw.map((text,i)=>tableLine(text,i===0,firstContent))
  const [rule]=rows.splice(1,1)
  const width=rule.cells.length
  if(!width || rows[0].cells.length!==width)return null
  const row=native?Math.max(0,line-first-1):position.row
  if(!rows[row])return null
  const selected=line===first+1?rule:rows[row]
  const col=native?Math.min(width-1,columnAt(selected,position-source.lastIndexOf('\n',position-1)-1)):position.col
  if(col<0 || col>=width)return null
  const index=row===0?0:row+1
  const caret=start+raw.slice(0,index).reduce((a,v)=>a+v.length+1,0)+offset(rows[row],col)
  return {first,start,end,rows,rule,row,col,width,caret}
}

function blank(width){
  return {cells:Array(width).fill('  '),changed:true}
}
function materialize(item,width){
  while(item.cells.length<width)item.cells.push('  ')
  item.changed=true
}
function writeRow(item,prefix){
  if(!item.changed && item.prefix===prefix)return item.line
  // Explicit boundary pipes prevent a newly exposed first cell from
  // becoming a heading, list item, etc. Preserve compact source rows too.
  const body=item.cells.map(v=>v.endsWith('\\')?v+' ':v).join('|')
  return prefix+'|'+body+'|'
}
function move(items,from,to,count){
  items.splice(to,0,...items.splice(from,count))
}
function removeTable(source,{start,end}){
  const before=source.slice(0,start),after=source.slice(end)
  // Leave the separator belonging to the neighbouring paragraph in place.
  let left=before,right=after.replace(/^\n/,'')
  if((!left || left.endsWith('\n\n')) && right.startsWith('\n'))right=right.slice(1)
  if(!right && left.endsWith('\n\n'))left=left.slice(0,-2)
  return {text:left+right,caret:right?left.length:left.trimEnd().length,removed:true}
}

const alignments={'align-default':'---','align-left':':---','align-center':':---:','align-right':'---:'}
const rowInserts=['row-above','row-below','row-end','row-duplicate','tab']
const colInserts=['col-left','col-right','col-end','col-duplicate']
const limit=100000

// One structural operation produces one text change and a UTF-16 caret.
// Nothing is written to the document before the new block round-trips.
export function changeTable(source,parse,position,action,value){
  const model=tableAt(source,parse(source),position)
  if(!model)return null
  const {start,end,first,rule,rows}=model
  let {row,col,width}=model
  const prefix=rows[0].prefix
  const bodyPrefix=rule.prefix
  const header=rows[0]
  const original=rows[row]
  const every=[rule,...rows]
  const nr=value?.rows??1,nc=value?.cols??1
  if(!Number.isInteger(nr) || !Number.isInteger(nc) || nr<1 || nc<1 || row+nr>rows.length || col+nc>width)return null
  const areas=value?.areas??[{top:row,left:col,rows:nr,cols:nc}]
  if(!Array.isArray(areas) || !areas.length || areas.some(a=>!a || ![a.top,a.left,a.rows,a.cols].every(Number.isInteger) ||
    a.top<0 || a.left<0 || a.rows<1 || a.cols<1 || a.top+a.rows>rows.length || a.left+a.cols>width))return null
  const vertical=spans(areas,'row'),horizontal=spans(areas,'col')
  const count=list=>list.reduce((total,s)=>total+s.count,0)
  if(action==='delete-table')return {...removeTable(source,model),previous:model.caret}
  if(rowInserts.includes(action)){
    const duplicate=action==='row-duplicate'
    if(action==='tab')col=0
    if(!duplicate && count(vertical)*width>limit)return null
    for(const span of vertical){
      row=action==='row-end'||action==='tab'?rows.length:span.at+(action==='row-above'?0:span.count)
      if(duplicate)rows.splice(row,0,original===header?{cells:[...original.cells],changed:true}:{...original,cells:[...original.cells]})
      else rows.splice(row,0,...Array.from({length:span.count},()=>blank(width)))
    }
  }else if(colInserts.includes(action)){
    if(count(horizontal)*rows.length>limit)return null
    const at=span=>action==='col-end'?width:span.at+(action==='col-left'?0:span.count)
    for(const item of every){
      materialize(item,width)
      const data=action==='col-duplicate'?item.cells[col]:item===rule?' --- ':'  '
      for(const span of horizontal)item.cells.splice(at(span),0,...Array(span.count).fill(data))
    }
    col=at(horizontal.at(-1))
    width+=count(horizontal)
  }else if(action==='row-delete' && rows.length>count(vertical)){
    for(const span of vertical)rows.splice(span.at,span.count)
    row=Math.min(vertical.at(-1).at,rows.length-1)
  }else if(action==='col-delete' && width>count(horizontal)){
    for(const item of every){
      materialize(item,width)
      for(const span of horizontal)item.cells.splice(span.at,span.count)
    }
    width-=count(horizontal)
    col=Math.min(horizontal.at(-1).at,width-1)
  }else if(['row-move','row-up','row-down'].includes(action)){
    const to=action==='row-move'?value?.to??value:row+(action==='row-up'?-1:1)
    if(!Number.isInteger(to) || to<0 || to+nr>rows.length || to===row)return null
    move(rows,row,to,nr)
    row=to
  }else if(['col-move','col-prev','col-next'].includes(action)){
    const to=action==='col-move'?value?.to??value:col+(action==='col-prev'?-1:1)
    if(!Number.isInteger(to) || to<0 || to+nc>width || to===col)return null
    for(const item of every){
      materialize(item,width)
      move(item.cells,col,to,nc)
    }
    col=to
  }else if(Object.hasOwn(alignments,action)){
    for(const i of indices(areas,'col'))rule.cells[i]=rule.cells[i].replace(/:?-+:?/,alignments[action])
    rule.changed=true
  }else if(action==='cell-clear' || action==='area-paste'){
    // Project the clipboard onto selected rows and columns. Gaps in the
    // selection must never be written, including during a multi-cell paste.
    const data=action==='area-paste'?value?.data:null
    if(action==='area-paste' && (!Array.isArray(data) || !data.length || data.some(line=>!Array.isArray(line) || !line.length) ||
       areas.reduce((n,a)=>n+a.rows*a.cols,0)>limit))return null
    const offsets=axis=>new Map(indices(areas,axis).map((index,i)=>[index,i]))
    const ri=data && offsets('row'),ci=data && offsets('col')
    for(const a of areas){
      for(let r=a.top;r<a.top+a.rows;r++){
        const item=rows[r]
        materialize(item,width)
        if(!data)item.cells.fill('  ',a.left,a.left+a.cols)
        else {
          const line=data[ri.get(r)%data.length]
          for(let c=a.left;c<a.left+a.cols;c++)item.cells[c]=' '+line[ci.get(c)%line.length]+' '
        }
      }
    }
  }else if(action==='row-clear' || action==='col-clear'){
    for(const item of action==='col-clear'?rows:rows.slice(row,row+nr)){
      materialize(item,width)
      if(action==='row-clear')item.cells.fill('  ',0,width)
      else item.cells.fill('  ',col,col+nc)
    }
  }else if(action==='paste'){
    if(!value?.length || !Array.isArray(value[0]))return null
    const height=Math.max(rows.length,row+value.length)
    const columns=value.reduce((max,line)=>Math.max(max,col+line.length),width)
    if(height*columns>limit)return null
    if(columns>width){
      for(const item of every){
        materialize(item,width)
        item.cells.splice(width,0,...Array(columns-width).fill(item===rule?' --- ':'  '))
      }
      width=columns
    }
    while(rows.length<height)rows.push(blank(width))
    for(const [i,line] of value.entries()){
      const item=rows[row+i]
      materialize(item,width)
      for(const [j,field] of line.entries())item.cells[col+j]=' '+field+' '
    }
    row+=value.length-1
    col+=Math.max(0,value.at(-1).length-1)
  }else return null

  // A short body row may be promoted into the header. Unrendered overflow
  // cells in a promoted row must be kept instead of silently disappearing.
  if(rows[0].cells.length!==width){
    if(rows[0].cells.length>width){
      const extra=rows[0].cells.length-width
      if(rows[0].cells.length*rows.length>limit)return null
      rule.cells.push(...Array(extra).fill(' --- '))
      rule.changed=true
      width+=extra
    }else materialize(rows[0],width)
  }
  const lines=rows.map((item,i)=>{
    if(i===0)return writeRow(item,prefix)
    return writeRow(item,item===header?bodyPrefix:item.prefix??bodyPrefix)
  })
  lines.splice(1,0,writeRow(rule,bodyPrefix))
  const text=source.slice(0,start)+lines.join('\n')+source.slice(end)
  if(text===source)return null
  const tokens=parse(text)
  const check=tokens.findIndex(t=>t.type==='table_open' && t.map[0]===first && t.map[1]===first+lines.length)
  if(check<0)return null
  let r=-1,c=0
  for(let i=check+1;i<tokens.length;i++){
    const token=tokens[i]
    if(token.type==='table_close')break
    if(token.type==='tr_open'){r++;c=0}
    if(token.type==='inline' && token.content!==(rows[r]?.cells[c++]??'').trim().replaceAll('\\|','|'))return null
    if(token.type==='tr_close' && c!==width)return null
  }
  if(r+1!==rows.length)return null
  const index=row?row+1:0
  const mapped=tableLine(lines[index],row===0,tokens[check+4]?.content)
  const caret=start+lines.slice(0,index).reduce((a,v)=>a+v.length+1,0)+offset(mapped,col)
  return {text,caret,previous:model.caret,line:first,row,col}
}

// Spreadsheet clipboard text uses TSV with CSV-style quoting for embedded
// newlines and tabs. A column contains no tabs, so only interpret line
// breaks as row separators when the destination is a matching column.
export function clipboardRows(text,columnHeight=0){
  if(!text || !text.includes('\t') && !(columnHeight>1 && /[\r\n]/.test(text)))return null
  text=text.replace(/\r\n?/g,'\n').replaceAll('\0','')
  const trailing=text.endsWith('\n')
  if(trailing)text=text.slice(0,-1)
  const rows=[[]]
  let current='',quoted=false,closed=false,count=0
  for(let i=0;i<=text.length;i++){
    const c=text[i]
    if(quoted){
      if(c==='"'){
        if(text[i+1]==='"'){current+='"';i++}
        else {quoted=false;closed=true}
      }else if(c==null)return null
      else current+=c
    }else if(c==null || c==='\t' || c==='\n'){
      if(++count>limit)return null
      rows.at(-1).push(current)
      current='';closed=false
      if(c==='\n')rows.push([])
    }else if(closed)return null
    else if(!current && c==='"')quoted=true
    else current+=c
  }
  if(rows.some(row=>row.length>1))return rows
  // A trailing newline can be a spreadsheet terminator or a final blank
  // cell copied by OctoMark. Use the selected height to disambiguate.
  if(trailing && rows.length===columnHeight-1 && rows.length<limit)rows.push([''])
  return columnHeight>1 && rows.length===columnHeight?rows:null
}
