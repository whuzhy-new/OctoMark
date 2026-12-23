import {letters,plain} from './ReadingModel.js'

// Translate code offsets to Markdown, keeping the language, container prefixes
// and the author’s fence style. An embedded closing fence must stay literal.
export function codeFragment(token,src,starts){
  const [line,end]=token.map
  const start=starts[line],stop=starts[end]??src.length
  const raw=src.slice(start,stop).replace(/\n$/,'')
  const rows=raw.split('\n'),marker=token.markup
  const opening=marker?rows.shift():''
  const index=marker?opening.indexOf(marker):0
  if(index<0)return null
  const closing=marker && rows.at(-1)?.match(/^([ \t>]*)(\x60{3,}|~{3,})([ \t]*)$/)
  const closed=closing && closing[2][0]===marker[0] && closing[2].length>=marker.length
  if(closed)rows.pop()
  const text=token.content.replace(/\n$/,'')
  const lines=text.split('\n')
  if(rows.length!==lines.length && (text || rows.length))return null
  if(rows.some((row,i)=>!row.endsWith(lines[i])))return null
  const indent=opening.slice(0,index).replace(/(?:[-+*]|\d+[.)])[ \t]+$/,m=>' '.repeat(m.length))
  const prefixes=rows.map((row,i)=>row.slice(0,row.length-lines[i].length))
  const base=marker?indent:prefixes.find(s=>s.length>0)??'    '
  function encode(value,initial=false){
    const body=value.split('\n')
    let width=marker.length
    if(marker && !initial)for(const row of body){
      const candidate=row.trim()
      if(candidate.length>=width && [...candidate].every(c=>c===marker[0]))width=candidate.length+1
    }
    const fence=marker?marker[0].repeat(width):''
    let source=marker?opening.slice(0,index)+fence+opening.slice(index+marker.length)+'\n':''
    const offsets=[]
    for(const [i,row] of body.entries()){
      if(i)source+='\n'
      const prefix=prefixes[i]
      source+=prefix!=null && (initial || lines[i]===row || (prefix && prefix===base))?prefix:base
      for(let j=0;j<=row.length;j++)offsets.push(source.length+j)
      source+=row
    }
    if(closed){
      const tail=closing[2].length>=width?closing[2]:fence
      source+='\n'+closing[1]+tail+closing[3]
    }
    return {raw:source,offsets}
  }
  let chars
  return {code:true,start,line,raw,text,
    get chars(){
      if(!chars){
        chars=letters(text)
        this.offsets=encode(text,true).offsets.map(n=>Math.min(raw.length,n))
      }
      return chars
    },
    set chars(next){chars=next},
    encode(next){return encode(plain(next))}
  }
}

export function indentCode({run,start,end},outdent){
  const text=plain(run.chars)
  const from=start?text.lastIndexOf('\n',start-1)+1:0
  if(!outdent && start===end)return {text:text.slice(0,start)+'  '+text.slice(end),start:start+2,end:start+2}
  const last=text.indexOf('\n',end>start?end-1:end)
  const to=last<0?text.length:last
  const indent=line=>outdent?line.replace(/^(?:\t| {1,2})/,''):'  '+line
  const part=text.slice(from,to).split('\n')
  const newStart=Math.max(from,start+indent(part[0]).length-part[0].length)
  const replacement=part.map(indent).join('\n')
  return {text:text.slice(0,from)+replacement+text.slice(to),start:newStart,
    end:Math.max(newStart,end+replacement.length-(to-from))}
}
