import {codeFragment} from './ReadingCode.js'
import {letters,tags} from './ReadingModel.js'
import {tableLine} from './Table.js'

// Only matched strong delimiters can form a join. Escape/entity tokens, code,
// formulas and an author's literal backslashes never pass through this rule.
function visible(t,marks){
  if(t.type!=='text' || !marks.includes('**'))return t.content
  const raw=t.content
  t.content=raw.replace(/(?<=[^\s*])\*{4}(?=[^\s*])/gu,'')
  return t.content
}
function linkEnd(raw,pos){
  if(raw[pos]!=='[')return -1
  let i=pos,depth=0
  while(i<raw.length){
    const c=raw[i++]
    if(c==='\\'){i++;continue}
    if(c==='[')depth++
    if(c===']' && --depth===0)break
  }
  const open=raw[i]
  if(open!=='(' && open!=='[')return i
  const close=open==='('?')':']'
  depth=0
  while(i<raw.length){
    const c=raw[i++]
    if(c==='\\'){i++;continue}
    if(c===open)depth++
    if(c===close && --depth===0)return i
  }
  return -1
}

// Keep long, inactive documents as token-sized pieces. Only the fragment
// being edited needs character-level formatting and source caret offsets.
function fragment(start,raw,pieces,table){
  const text=pieces.map(p=>p.text).join('')
  let chars
  return {
    start,raw,table,text,
    get chars(){
      if(!chars){
        chars=[]
        this.offsets=[pieces[0].offset]
        for(const p of pieces){
          let pos=p.offset
          for(const c of letters(p.text,p.marks,p.escape)){
            if(table && c.ch==='|')c.raw='\\|'
            if(!p.escape && raw.startsWith('****',pos) && p.marks.includes('**') && c.ch!=='*')pos+=4
            pos+=c.raw.length
            this.offsets.push(pos)
            chars.push(c)
          }
        }
        pieces=null
      }
      return chars
    },
    set chars(value){chars=value}
  }
}

function lineLocations(state){
  const starts=[0]
  for(let i=0;i<state.src.length;i++)if(state.src[i]==='\n')starts.push(i+1)
  return starts
}

// Use parser line maps and consume the exact source spelling. A failed match
// leaves that fragment read-only instead of guessing which occurrence to change.
export function mapReading(state){
  const storing=state.env.segments
  const starts=storing?lineLocations(state):[]
  let tableRow=-1,cell=0,header=false,parsedRow
  for(const token of state.tokens){
    if(storing && (token.type==='fence' || token.type==='code_block')){
      token.meta=codeFragment(token,state.src,starts)
      continue
    }
    if(token.type==='thead_open')header=true
    if(token.type==='thead_close')header=false
    if(token.type==='tr_open'){tableRow=token.map?.[0]??-1;cell=0;parsedRow=null}
    if(token.type==='tr_close')tableRow=-1
    if(token.type!=='inline')continue
    const table=tableRow>=0
    const lines=token.content.split('\n')
    let line=0,raw=lines[0],pos=0,base=-1,missingCell
    const original=s=>table?s.replaceAll('|','\\|'):s
    function locate(){
      base=-1
      if(!storing || (!table && !token.map))return
      const n=table?tableRow:token.map[0]+line
      if(n<0 || n>=starts.length || (!table && n>=token.map[1]))return
      const row=state.src.slice(starts[n],starts[n+1]==null?undefined:starts[n+1]-1)
      if(table){
        const {cells,trailing,starts:columns}=parsedRow??=tableLine(row,header,raw)
        const index=cell++
        if(index>=cells.length){
          if(!raw){
            base=starts[n]+row.length
            missingCell=(trailing?' ':' | ')+'  | '.repeat(index-cells.length)
          }
          return
        }
        if(cells[index].trim()!==original(raw))return
        base=starts[n]+columns[index]+(raw?cells[index].indexOf(original(raw)):Math.floor(cells[index].length/2))
      }else if(raw){
        const offset=row.lastIndexOf(raw)
        if(offset>=0)base=starts[n]+offset
      }
    }
    locate()
    const result=[],marks=[]
    let first=0,begin=0,pieces=[],blocked=false
    function flush(){
      if(storing && !blocked && base>=0 && pieces.length && pos>begin && marks.length===0){
        const start=base+(table?original(raw.slice(0,begin)).length:begin)
        const run=fragment(start,original(raw.slice(begin,pos)),pieces,table)
        run.line=table?tableRow:token.map[0]+line
        run.prefix=state.src.slice(starts[run.line],base)
        if(state.src.slice(run.start,run.start+run.raw.length)===run.raw){
          const open=new state.Token('writing_open','span',1)
          open.attrSet('data-write',String(storing.length))
          storing.push(run)
          result.splice(first,0,open)
          result.push(new state.Token('writing_close','span',-1))
        }
      }
      pieces=[]
    }
    function restart(){first=result.length;begin=pos;blocked=marks.length!==0}
    function consume(s){
      if(!raw.startsWith(s,pos)){base=-1;return}
      pos+=s.length
    }
    for(let i=0;i<token.children.length;i++){
      const t=token.children[i]
      if(t.type==='text' || t.type==='text_special' || t.type==='cell_break'){
        const spelling=t.type==='text'?t.content:t.markup
        const value=visible(t,marks)
        if(storing && base>=0 && value){
          const offset=table?original(raw.slice(begin,pos)).length:pos-begin
          pieces.push({text:value,marks:marks.slice(),offset,escape:t.type==='text'?null:spelling})
        }
        consume(spelling)
        result.push(t)
      }else if(t.nesting && tags[t.markup]){
        consume(t.markup)
        if(t.nesting>0)marks.push(t.markup)
        else if(marks.pop()!==t.markup)base=-1
        result.push(t)
      }else{
        flush()
        result.push(t)
        if(t.type==='softbreak'||t.type==='hardbreak'){
          raw=lines[++line]??'';pos=0;locate()
        }else if(t.type==='task')consume(/^\[[ xX]\]\s*/.exec(raw)?.[0]??'')
        else if(t.type==='alert_label'){
          if(lines.length>1 && /^\[!\w+\]\s*$/.test(raw)){raw=lines[++line];pos=0;locate()}
          else consume(/^\[!\w+\]\s*/.exec(raw)?.[0]??'')
        }else if(t.type==='code_inline'){
          const end=raw.indexOf(t.markup,pos+t.markup.length)
          if(end<0)base=-1
          else pos=end+t.markup.length
        }else if(t.type==='formula')consume('$'+t.content+'$')
        else if(t.type==='wiki')consume('[['+t.content+']]')
        else if(t.type==='footnote_ref')consume(/^\[\^[^\]]+\]/.exec(raw.slice(pos))?.[0]??'')
        else if(t.type==='image'||t.type==='link_open'){
          const link=t.type==='link_open'
          if(link){
            while(i+1<token.children.length){
              const sub=token.children[++i]
              result.push(sub)
              if(sub.type==='link_close')break
            }
          }
          if(t.markup==='linkify')consume(token.children[i-1].content)
          else if(t.markup==='autolink')consume('<'+token.children[i-1].content+'>')
          else {
            const end=linkEnd(raw,pos+(link?0:1))
            if(end<0)base=-1
            else pos=end
          }
        }else base=-1
        restart()
      }
    }
    flush()
    // An empty cell has no text token. Its caret still needs a unique source
    // position between the pipes. GFM also pads incomplete rows visually.
    // Tab also needs a landing point beside a link, formula or inline code
    // when it is the cell's only content. The object keeps its click action.
    if(storing && table && base>=0 && !result.some(t=>t.type==='writing_open')){
      const open=new state.Token('writing_open','span',1)
      open.attrSet('data-write',String(storing.length))
      storing.push({start:base+original(raw).length,line:tableRow,prefix:'',table:true,missingCell,objectEdge:!!raw,
        text:'',raw:'',chars:[],offsets:[0]})
      result.push(open,new state.Token('writing_close','span',-1))
    }
    // Links, inline code and checkboxes have no editable text node at their
    // trailing edge. Give the caret a real, zero-length host outside the object.
    if(storing && base>=0 && !table && pos===raw.length && marks.length===0 &&
       ['link_close','image','wiki','code_inline','formula','task'].includes(result.findLast(t=>t.type!=='text'||t.content)?.type)){
      const row=token.map[0]+line
      const end=starts[row+1]==null?state.src.length:starts[row+1]-1
      const emptyTask=result[0]?.type==='task' && /^\[[ xX]\]$/.test(raw)
      const start=emptyTask?end:base+pos
      if(emptyTask || start===state.env.caret){
        const open=new state.Token('writing_open','span',1)
        open.attrSet('data-write',String(storing.length))
        storing.push({start,line:row,prefix:state.src.slice(starts[row],base),raw:'',text:'',chars:[],offsets:[0],
          taskGap:emptyTask && start===base+pos})
        result.push(open,new state.Token('writing_close','span',-1))
      }
    }
    if(storing)token.children=result
  }
}
