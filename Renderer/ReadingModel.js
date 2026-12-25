// Source positions and Cocoa selections both use UTF-16. Never reconstruct a
// document from innerHTML. Keep the spelling of untouched entities and escapes.
export const tags={'**':'strong','__':'strong','*':'em','_':'em','~~':'s','==':'mark'}
const same=(a,b)=>a.length===b.length && a.every((m,i)=>m===b[i])
const segmenter=new Intl.Segmenter(undefined,{granularity:'grapheme'})
export function letters(text,marks=[],raw=null){
  const result=[]
  for(let i=0;i<text.length;i++)result.push({ch:text[i],raw:raw==null?text[i]:(i?'':raw),marks})
  return result
}
export const plain=chars=>chars.map(c=>c.ch).join('')
export function boundary(text,at,back){
  const clusters=segmenter.segment(text)
  const hit=clusters.containing(back?at-1:at)
  return hit?(back?hit.index:hit.index+hit.segment.length):at
}
export function changedRange(old,next){
  let start=0,end=old.length,tail=next.length
  while(start<end && start<tail && old[start]===next[start])start++
  if(start && /[\uD800-\uDBFF]/.test(old[start-1]))start--
  while(end>start && tail>start && old[end-1]===next[tail-1]){end--;tail--}
  if(end<old.length && /[\uDC00-\uDFFF]/.test(old[end])){end++;tail++}
  return {start,end,value:next.slice(start,tail)}
}
export function toggled(marks,marker,enable){
  const rest=marks.filter(x=>tags[x]!==tags[marker])
  if(enable)rest.push(marker)
  return rest
}
export function inserted(value,marks,table=false){
  const chars=letters(value,marks)
  for(const item of chars){
    if(item.ch==='\n')item.marks=[]
    // Literal input must not become a delimiter, link, formula or table boundary.
    if(/[\\*_\x60~=[\]<>!$#|&]/.test(item.ch))item.raw='\\'+item.ch
    if(table && item.ch==='\n')item.raw='<br>'
  }
  return chars
}
export function groups(chars){
  const runs=[]
  for(const c of chars){
    let run=runs.at(-1)
    if(!run || !same(c.marks,run.marks)){
      run={text:'',marks:c.marks}
      runs.push(run)
    }
    run.text+=c.ch
  }
  return runs
}

// Emit only changes in the active mark stack. Adjacent bold runs therefore
// share one delimiter pair. Whitespace cannot open or close CommonMark emphasis.
export function serialize(chars){
  const marks=chars.map(c=>c.marks.slice())
  const text=plain(chars)
  const edge=/[\s\p{P}\p{S}]/u
  const punctuation=(a,b)=>edge.test(text.slice(a,b)) ||
    edge.test(chars[a].raw[0]??'') || edge.test(chars[b-1].raw.at(-1)??'')
  for(const marker of Object.keys(tags)){
    let i=0
    while(i<chars.length){
      if(!marks[i].includes(marker)){i++;continue}
      let a=i
      while(i<chars.length && marks[i].includes(marker))i++
      let b=i
      const remove=k=>{marks[k]=marks[k].filter(x=>x!==marker)}
      while(a<b && /\s/u.test(chars[a].ch))remove(a++)
      while(b>a && /\s/u.test(chars[b-1].ch))remove(--b)
      // Punctuation beside a letter cannot open/close emphasis. A whitespace
      // exposed by moving punctuation out has to move out as well.
      const left=a>0 && /[\p{L}\p{N}]/u.test(chars[a-1].ch)
      const right=b<chars.length && /[\p{L}\p{N}]/u.test(chars[b].ch)
      if(left)while(a<b){
        const end=Math.min(b,boundary(text,a,false))
        if(!punctuation(a,end))break
        while(a<end)remove(a++)
      }
      if(right)while(b>a){
        const start=Math.max(a,boundary(text,b,true))
        if(!punctuation(start,b))break
        while(b>start)remove(--b)
      }
      // Underscore delimiters are not valid inside words.
      if((left || right) && marker.startsWith('_')){
        for(let k=a;k<b;k++)marks[k]=marks[k].map(m=>m===marker?'*'.repeat(m.length):m)
      }
    }
  }
  let raw='',stack=[]
  const offsets=[0]
  for(let i=0;i<=chars.length;i++){
    const next=marks[i]??[]
    let shared=0
    while(shared<stack.length && stack[shared]===next[shared])shared++
    for(let j=stack.length-1;j>=shared;j--)raw+=stack[j]
    for(let j=shared;j<next.length;j++)raw+=next[j]
    stack=next
    if(i<chars.length){
      if(!i)offsets[0]=raw.length
      const unit=chars[i].raw
      // An ordered list or a rule pasted as plain text must stay literal.
      if(!chars[i].authored && /^[.+)-]$/.test(unit)){
        const prefix=raw.slice(raw.lastIndexOf('\n')+1)
        if((/^[.)]$/.test(unit) && /^ {0,3}\d{1,9}$/.test(prefix) && /\s/.test(text[i+1]??' ')) ||
          (/^[-+]$/.test(unit) && /^ {0,3}$/.test(prefix)))raw+='\\'
      }
      raw+=unit
      offsets.push(raw.length)
    }
  }
  return {raw,offsets}
}

// Delimiter nesting is significant. Try an equivalent spelling when an
// existing inner mark becomes the outer mark of a larger selection.
export function encode(chars,compatible){
  const initial=serialize(chars)
  if(compatible(initial.raw,chars))return initial
  const formats=new Set(chars.flatMap(c=>c.marks.map(m=>tags[m])))
  for(const outer of formats){
    for(const underscore of [false,true]){
      if(underscore && outer!=='strong' && outer!=='em')continue
      const reordered=chars.map(c=>{
        const marker=c.marks.find(m=>tags[m]===outer)
        if(!marker)return c
        const first=underscore?'_'.repeat(marker.length):marker
        return {...c,marks:[first,...c.marks.filter(m=>m!==marker)]}
      })
      const candidate=serialize(reordered)
      if(candidate.raw!==initial.raw && compatible(candidate.raw,chars))return candidate
    }
  }
  return null
}
