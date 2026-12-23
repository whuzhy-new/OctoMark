import {parseReadingInput} from './Markdown.js'
import {letters,serialize,plain} from './ReadingModel.js'

const block=/^(?:#{1,6}|[-+*>]|\d{1,9}[.)])[ \t]+/
const task=/^\[[xX ]\][ \t]+/
const fence=/^(\x60{3,}|~{3,})[ \t]*[\w.+-]*[ \t]*$/
const paragraph=el=>el.matches('#paper > p > [data-write]:only-child')
const structural=(raw,at)=>({structural:true,raw,at})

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

// Keep pasted prose literal unless the clipboard contains a complete Markdown
// construct. Code, table cells and inherited styles never enter this path.
export function markdownInput({run,start,end},el,value,typed){
  const whole=start===0 && end===run.chars.length
  const full=whole && paragraph(el)
  const pastedBlock=!typed && full && (/^(?:#{1,6}|[-+*>]|\d{1,9}[.)])\s+\S/m.test(value) ||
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
