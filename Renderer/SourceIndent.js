// Headless entry point for the AppKit text view. Only block tokenization is
// needed. No HTML, page, or asynchronous message round trip is involved.
import MarkdownIt from 'markdown-it'
import {indentMarkdown,emptyChildren} from './Indent.js'
import {changedRange} from './ReadingModel.js'
import {changeTable,tableAt} from './Table.js'
const md=new MarkdownIt().use(emptyChildren)
function parse(text){
  const tokens=[]
  md.block.parse(text,md,{},tokens)
  return tokens
}
export function edit(text,start,end,back){
  const result=indentMarkdown(text,start,end,back,parse(text))
  if(!result)return null
  return {...changedRange(text,result.text),anchor:result.start,head:result.end}
}
export function tableEnd(text,at){
  return tableAt(text,parse(text),at)?.end??null
}
export function tableEdit(text,at,action){
  const result=changeTable(text,parse,at,action)
  if(!result)return null
  return {...changedRange(text,result.text),anchor:result.caret,head:result.caret}
}
