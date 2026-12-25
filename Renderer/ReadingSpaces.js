// Markdown-it omits empty paragraphs from its block stream. Recover them only
// in the gaps *between* blocks, never by rewriting code, math or source text.
export function restoreSpaces(state){
  const {src,tokens}=state
  // Markdown-it trims a final space. On undo the escaped shortcut and its
  // trigger space must both be visible, including after a save and reopen.
  if(state.env.segments && src.includes('\\')){
    const lines=src.split('\n')
    for(const token of tokens){
      if(token.type!=='inline' || !token.map || !token.content.includes('\\'))continue
      const last=token.content.split('\n').at(-1)
      const row=lines[token.map[1]-1]
      if(!last || !row)continue
      const spaces=row.match(/[ \t]+$/)?.[0]
      if(spaces && row.endsWith(last+spaces) && /\\[.#>+*)\]\-]$/.test(last))token.content+=spaces
    }
  }
  if(state.inlineMode || !src || !/(?:\n[ \t>]*\n|  \n|^\s*(?:#{1,6}|[-*+>]|\d+[.)])\s*$)/m.test(src))return
  const rows=src.split('\n'),additions=new Map()
  const starts=[0]
  for(const row of rows)starts.push(starts.at(-1)+row.length+1)
  function add(at,line,prefix,kind){
    const t=new state.Token('reading_space','',0)
    t.meta={line,start:starts[line]+prefix.length,prefix,kind}
    if(!additions.has(at))additions.set(at,[])
    additions.get(at).push(t)
  }
  function gap(parent,before,after,at){
    let left=before?before.map[1]-1:parent.start
    const right=after?after.map[0]:parent.end
    const blank=line=>parent.quote?/^(?:[ \t]*>[ \t]*)+$/.test(rows[line]):/^[ \t]*$/.test(rows[line])
    const prefix=line=>parent.quote?rows[line]:''
    if(before?.type==='ordered_list_open' || before?.type==='bullet_list_open'){
      while(left>before.map[0] && blank(left))left--
    }
    if(left>right || left===right && (before || after))return
    for(let i=before?left+1:left;i<(after?right:right+1);i++){
      if(!blank(i))return // reference definitions and other non-rendering blocks
    }
    if(before?.type==='paragraph_open'){
      while(left<right && rows[left].endsWith('  ') && (!after || left+2<right)){
        add(parent.close,++left,prefix(left),'soft')
      }
    }
    // Each Enter encodes two newlines. The first boundary between nonempty
    // blocks already belongs to Markdown. A single final LF ends a text file.
    const first=before?left+2:left
    const last=after?right-(before?1:2):right
    for(let i=first;i<=last;i+=2)add(at,i,prefix(i),'paragraph')
  }
  const stack=[{start:0,end:rows.length-1,level:0}]
  for(let i=0;i<tokens.length;i++){
    const t=tokens[i],parent=stack.at(-1)
    if(t.level===parent.level && t.map && t.nesting!==-1){
      gap(parent,parent.prev,t,i)
      parent.prev=t
      if(t.type==='blockquote_open'){
        stack.push({start:t.map[0],end:t.map[1]-1,level:t.level+1,quote:true})
      }
    }else if(t.type==='blockquote_close' && t.level===parent.level-1 && parent.quote){
      gap(parent,parent.prev,null,i)
      stack.pop()
    }else if(t.type==='paragraph_close' && t.level===parent.level){
      parent.close=i
    }
    // Markdown-it groups siblings across empty paragraphs. Reopen the
    // list around a recovered gap so a removed empty item keeps its caret.
    if(t.type==='list_item_open' && tokens[i-1]?.type==='list_item_close' &&
       t.level===parent.level+1 && ['ol','ul'].includes(parent.prev?.tag)){
      const list=parent.prev, line=t.map[0]
      gap(parent,{type:list.type,map:[list.map[0],line]},t,i)
      const spaces=additions.get(i)
      if(spaces?.length){
        const close=new state.Token(list.type.replace('_open','_close'),list.tag,-1)
        const open=new state.Token(list.type,list.tag,1)
        close.block=open.block=true
        close.level=open.level=list.level
        open.map=[line,list.map[1]]
        if(list.tag==='ol' && Number(t.info)!==1)open.attrSet('start',String(Number(t.info)))
        spaces.unshift(close)
        spaces.push(open)
      }
    }
    if(t.type==='heading_open' && !tokens[i+1]?.content || t.type==='list_item_open' && tokens[i+1]?.type==='list_item_close'){
      const line=t.map[0],prefix=rows[line]
      if(/(?:#{1,6}|[-*+]|\d+[.)])[ \t]+$/.test(prefix))add(i+(tokens[i+1]?.type==='inline'?2:1),line,prefix,'inline')
    }
  }
  const root=stack[0]
  gap(root,root.prev,null,tokens.length)
  if(!additions.size)return
  const result=[]
  for(let i=0;i<=tokens.length;i++){
    if(additions.has(i))for(const t of additions.get(i))result.push(t)
    if(i<tokens.length)result.push(tokens[i])
  }
  state.tokens=result
}

export function renderSpace(tokens,i,opts,env){
  const {start,line,prefix,kind}=tokens[i].meta
  let content='<br>'
  if(env.segments){
    const id=env.segments.length
    env.segments.push({start,line,prefix,text:'',raw:'',chars:[],offsets:[0]})
    content='<span data-write="'+id+'"><br></span>'
  }
  if(kind==='paragraph')return '<p data-line="'+line+'">'+content+'</p>\n'
  return (kind==='soft'?'<br>':'')+content
}
