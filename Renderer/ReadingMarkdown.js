import {parseReadingInput,blockTokens} from './Markdown.js'
import {encode,inserted,letters,serialize,plain} from './ReadingModel.js'

const block=/^(?:#{1,6}|[-+*>]|\d{1,9}[.)])[ \t]+/
const task=/^\[[xX ]\][ \t]+/
const fence=/^(\x60{3,}|~{3,})[ \t]*[\w.+-]*[ \t]*$/
const paragraph=el=>el.matches('#paper > p > [data-write]:only-child')
const structural=(raw,at)=>({structural:true,raw,at})

// One keystroke can mean both "finish typing these characters" and "apply
// formatting". Supply the literal intermediate spelling to native undo. Only
// escape this input, never reconstruct the rest of the Markdown from the DOM.
export function literalInput({run,start,end},value,compatible){
  let from=start
  while(from>0 && run.chars[from-1].authored)from--
  const prefix=plain(run.chars.slice(0,start))+value
  if(block.test(prefix) || task.test(prefix) || /^\[\] /.test(prefix) ||
     fence.test(prefix) || /^(-{3,}|\*{3,}|_{3,})$/.test(prefix))from=0
  const literal=inserted(plain(run.chars.slice(from,start))+value,[])
  // markdown-it also recognises a bare domain inside escaped link brackets.
  if(prefix.includes(']('))for(const ch of literal){
    if(/[.:@]/.test(ch.ch))ch.raw='\\'+ch.ch
  }
  const chars=run.chars.slice(0,from).concat(literal,run.chars.slice(end))
  const encoded=encode(chars,compatible)
  if(!encoded)return
  return {location:run.start,length:run.raw.length,value:encoded.raw,
    caret:run.start+encoded.offsets[from+literal.length]}
}

// A single newline after a list item is a lazy continuation in Markdown.
// Keep the removed item's text in its own paragraph without renumbering siblings.
const listStart=/^((?:[ \t]*>[ \t]?)*)([ \t]*)(?:[-+*]|[0-9]{1,9}[.)])[ \t]+(?:\[[ xX]\](?:[ \t]+|$))?/
export function unlist(source,at){
  const base=source.lastIndexOf('\n',at-1)+1
  const newline=source.indexOf('\n',at)
  const end=newline<0?source.length:newline
  const row=source.slice(base,end)
  const marker=listStart.exec(row)
  if(!marker || base+marker[0].length!==at)return
  const [,quote,indent]=marker
  const blank=quote.trimEnd()
  const previous=base?source.slice(source.lastIndexOf('\n',base-2)+1,base-1):''
  const before=previous.trimEnd() && previous.trimEnd()!==blank?blank+'\n':''
  const after=end<source.length && listStart.test(source.slice(end+1))?'\n'+blank:''
  const prefix=before+quote+indent
  return {base,row,raw:prefix+source.slice(at,end)+after,caret:base+prefix.length}
}

// Enter confirms a fence or a rule. Merely typing the opening characters
// should never swallow the following blocks into an unfinished code fence.
export function blockEnd({run,start,end},el){
  if(!paragraph(el) || start!==end || start!==run.chars.length)return
  const match=run.raw.match(fence)
  if(match)return structural(run.raw+'\n\n'+match[1],run.raw.length+1)
  if(/^(?:-{3,}|\*{3,}|_{3,})$/.test(run.raw))return structural(run.raw+'\n\n',run.raw.length+2)
}

function incomplete(text){
  const end=text.at(-1)
  if(end!=='*' && end!=='_')return false
  const tail=text.match(/([*_])\1*$/)[0]
  const opening=text.slice(0,-tail.length).match(/([*_])\1*(?=[^*_\s])[^*_]+$/)
  return opening?.[1]===end && opening[0].startsWith(end.repeat(tail.length+1))
}

// The marker is typed at the visible start of the paragraph, which may
// be inside **strong** and inside a parent list. Keep its source indentation
// outside the edit, and put the marker before the opening inline delimiters.
function blockShortcut({run,start,end},el,value,compatible){
  if(start!==end || start>10 || !/[ \t]$/.test(value) ||
     el.previousSibling || !el.parentElement.matches('p') || !/^[ \t>]*$/.test(run.prefix))return
  const head=run.chars.slice(0,start)
  if(head.some(c=>c.raw!==c.ch && !c.authored))return
  let marker=plain(head)+value
  if(/^\[[ xX]?\][ \t]$/.test(marker))marker=/[xX]/.test(marker)?'- [x] ':'- [ ] '
  else if(!/^(?:#{1,6}|[-+*>]|\d{1,9}[.)])[ \t]+$/.test(marker))return
  const body=start?encode(run.chars.slice(start),compatible):run
  if(body)return structural(marker+body.raw,marker.length+body.offsets[0])
}

// Only a completed block shortcut takes precedence over inherited formatting.
// Pasted prose follows its existing literal / full-block rules.
export function markdownInput(ctx,el,value,typed,compatible){
  const {run,start,end,marks}=ctx
  const shortcut=typed && blockShortcut(ctx,el,value,compatible)
  if(shortcut)return shortcut
  if(marks.length)return
  const whole=start===0 && end===run.chars.length
  const full=whole && paragraph(el)
  const pastedBlock=!typed && full && (/^(?:#{1,6}|[-+*>]|\d{1,9}[.)])\s+\S/m.test(value) ||
    value.includes('\n') && value.includes('|') && blockTokens(value).some(t=>t.type==='table_open') ||
    /^(?:\x60{3,}|~{3,})[^\n]*\n[\s\S]*\n(?:\x60{3,}|~{3,})$/m.test(value))
  if(pastedBlock)return structural(value,value.length)
  if(value.includes('\n'))return
  if(!typed && !/(\*{1,3}|_{1,3}|~~|==|\x60).+?\1|\[[^\]]+\]\([^)]+\)/.test(value))return

  // Escape spelling from the file is kept intact. Only newly authored plain
  // runs are eligible for Markdown, including a delimiter entered before IME.
  let from=start
  while(from>0 && !run.chars[from-1].marks.length)from--
  const previous=run.chars.slice(from,start)
  const pending=previous.some(c=>c.authored && /[*_~=\\\x60[\]$]/.test(c.ch))
  if(!pending && !/[#*_\x60~=[\]\\$>]/.test(value) && !/^[+.-]|[ )]/.test(value))return
  const additions=letters(value)
  for(const c of additions)c.authored=true
  const chars=run.chars.slice(0,start).concat(additions,run.chars.slice(end))
  const at=start+additions.length
  const encoded=serialize(chars)
  const before=encoded.raw.slice(0,encoded.offsets[at])
  if(typed && !run.prefix && el.matches('#paper > p > [data-write]:first-child') &&
     /^\[[ xX]?\][ \t]$/.test(before)){
    const box=/[xX]/.test(before)?'- [x] ':'- [ ] '
    return structural(box+encoded.raw.slice(before.length),box.length)
  }
  if(typed && !run.prefix && el.matches('#paper > p > [data-write]:first-child') && block.test(before) && !block.test(run.raw)){
    return structural(encoded.raw,before.length)
  }
  if(el.closest('li:not(.task)') && task.test(before) && !task.test(run.raw) && !el.previousElementSibling){
    return structural(encoded.raw,before.length)
  }

  const chunk=previous.concat(additions)
  const input=chunk.map(c=>c.raw).join('')
  const partial={...encoded,chars,at}
  if(incomplete(input) || fence.test(input))return partial
  if(/[\x60*_~=$)\]]/.test(value) || /\\[!-/:-@[-\x60{-~]/.test(input)){
    const {object,mapped}=parseReadingInput(input)
    if(object)return structural(encoded.raw,before.length)
    if(mapped && mapped.text!==plain(chunk)){
      const next=chars.slice(0,from).concat(mapped.chars,chars.slice(at))
      return {parsed:true,chars:next,at:from+mapped.chars.length}
    }
  }
  // Ordinary content next to existing styles still uses the guarded encoder.
  if(!pending && !/[#*_\x60~=[\]\\$>]/.test(value) && !/^(?:[-+]|\d{1,9}[.)])$/.test(before))return
  return partial
}
