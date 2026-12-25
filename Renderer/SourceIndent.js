// Headless entry point for the AppKit text view. Only block tokenization is
// needed. No HTML, page, or asynchronous message round trip is involved.
import MarkdownIt from 'markdown-it'
import {indentMarkdown,emptyChildren} from './Indent.js'
import {changedRange} from './ReadingModel.js'
const md=new MarkdownIt().use(emptyChildren)
export function edit(text,start,end,back){
  const tokens=[]
  md.block.parse(text,md,{},tokens)
  const result=indentMarkdown(text,start,end,back,tokens)
  if(!result)return null
  return {...changedRange(text,result.text),anchor:result.start,head:result.end}
}
