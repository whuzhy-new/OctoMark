import {readingDrag,blockAt,blockRect} from './ReadingDrag.js'
import {readingIcon} from './ReadingIcons.js'

// SwiftUI owns the shared FormattingBar. WebKit only supplies its anchor
// and manages the slash / paragraph command menu beside the text.
const commands=[
  ['# ','H1','一级标题','h1 bt1 heading1'],['## ','H2','二级标题','h2 bt2 heading2'],['### ','H3','三级标题','h3 bt3 heading3'],
  ['','¶','正文','p zw text'],['- ','•','无序列表','ul wxlb list bullet'],['1. ','1.','有序列表','ol yxlb number'],
  ['- [ ] ','☐','任务列表','todo task rw ddl 待办'],['> ','❝','引用','quote yy'],['code','‹›','代码块','code dmk'],
  ['table','⊞','表格','table bg biaoge'],['rule','―','分隔线','line fgx divider hr 分割线'],
  ['image','▧','图片','image tp tupian'],['link','↗','链接','link lj lianjie']
]
const insert=[['above','↑','在上方插入'],['below','↓','在下方插入']]
function button(label,title){
  const el=document.createElement('button')
  el.type='button'
  el.tabIndex=-1
  el.textContent=label
  el.title=title
  el.setAttribute('aria-label',title)
  return el
}
function convertible(el){
  return el?.matches('#paper > :is(p,h1,h2,h3,h4,h5,h6) > [data-write]:only-child')
}
export function readingTools(article,editor){
  const popup=document.createElement('div')
  popup.className='reading-tools blocks'
  popup.setAttribute('role','menu')
  popup.setAttribute('aria-label','转换段落格式')
  const handle=button('','拖动段落，单击转换格式')
  handle.className='block-handle'
  handle.hidden=popup.hidden=true
  document.body.append(handle,popup)
  let hovered=null,mode='',index=0,query='',trigger=0,dragging=false,dismissed=false,gridKey
  let pointerX,pointerY
  document.addEventListener('pointermove',e=>{
    pointerX=e.clientX;pointerY=e.clientY
  })
  function resetGrid(){
    gridKey=null
    popup.classList.remove('table-size')
  }
  const hide=()=>{
    if(mode==='inline')editor.anchor(null)
    resetGrid()
    popup.hidden=true;mode='';trigger=0;query='';index=0
  }
  const drag=readingDrag(article,handle,editor,()=>hovered,hideHandle)
  function hideHandle(){handle.hidden=true;hovered=null}
  function close(){drag.cancel();hide();hideHandle()}
  function position(rect){
    popup.hidden=false
    popup.style.maxHeight=''
    const gap=2*parseFloat(getComputedStyle(popup).paddingTop)
    const below=innerHeight-rect.bottom-gap*2,above=rect.top-gap*2
    const up=below<popup.offsetHeight && above>below
    const available=up?above:below
    popup.style.maxHeight=Math.max(available,0)+'px'
    popup.style.left=Math.max(gap,Math.min(innerWidth-popup.offsetWidth-gap,rect.left))+'px'
    popup.style.top=(up?rect.top-popup.offsetHeight-gap:rect.bottom+gap)+'px'
    popup.classList.toggle('above',up)
  }
  function mark(){
    for(const [i,b] of [...popup.children].entries()){
      b.classList.toggle('current',i===index)
      if(index===i){
        const top=b.offsetTop-popup.scrollTop,bottom=top+b.offsetHeight
        if(top<0)popup.scrollTop+=top
        else if(bottom>popup.clientHeight)popup.scrollTop+=bottom-popup.clientHeight
      }
    }
  }
  function sizes(rect,back){
    const count=trigger
    let rows=3,cols=3
    const title=button('选择表格大小','返回插入菜单')
    const label=document.createElement('output')
    label.setAttribute('aria-live','polite')
    title.onclick=back
    title.replaceChildren('返回',label)
    const grid=document.createElement('div')
    grid.className='size-grid'
    function preview(r,c){
      rows=Math.min(6,Math.max(1,r))
      cols=Math.min(8,Math.max(1,c))
      label.textContent=rows+' 行 × '+cols+' 列'
      for(const [i,el] of [...grid.children].entries()){
        el.classList.toggle('picked',i<rows*8 && (i%8)<cols)
      }
    }
    function insert(r,c){
      close()
      editor.convert('table',count,r,c)
    }
    for(let i=1;i<=6;i++)for(let j=1;j<=8;j++){
      const cell=button('','插入 '+i+' 行 '+j+' 列，含表头')
      // WebKit can fire pointerenter solely because the popup appeared
      // under a stationary pointer. Do not steal a keyboard preview.
      cell.onpointermove=e=>{
        if(pointerX!==e.clientX || pointerY!==e.clientY)preview(i,j)
      }
      cell.onclick=()=>insert(i,j)
      grid.append(cell)
    }
    preview(rows,cols)
    gridKey=event=>{
      switch(event.key){
        case 'Enter':insert(rows,cols);break
        case 'ArrowRight':preview(rows,cols+1);break
        case 'ArrowLeft':cols===1?back():preview(rows,cols-1);break
        case 'ArrowUp':preview(rows-1,cols);break
        case 'ArrowDown':preview(rows+1,cols);break
        case 'Escape':back();break
        default:hide();return false
      }
      return true
    }
    popup.classList.add('table-size')
    popup.setAttribute('aria-label','插入表格，首行为表头')
    popup.replaceChildren(title,grid)
    popup.scrollTop=0
    position(rect)
  }
  function blocks(term,offset,rect,block){
    resetGrid()
    const host=block?.firstElementChild
    const empty=host && convertible(host) && !host.textContent
    const choices=block && !convertible(host)?[]:commands
    const rows=choices.filter(([prefix,icon,title,alias])=>{
      if(block && !empty && ['table','rule','image','link'].includes(prefix))return false
      return (icon+title+alias).toLowerCase().includes(term.toLowerCase())
    })
    if(block && !empty)rows.push(...insert)
    if(!rows.length)return hide()
    popup.setAttribute('aria-label',offset || empty?'插入内容':'段落操作')
    if(term!==query || mode!=='blocks')index=0
    query=term;trigger=offset
    mode='blocks'
    handle.hidden=true
    popup.replaceChildren()
    for(const [prefix,icon,title] of rows){
      const b=button('',title),symbol=document.createElement('span')
      b.setAttribute('role','menuitem')
      if(prefix==='table')b.setAttribute('aria-haspopup','menu')
      if(prefix==='above' && popup.children.length)b.className='separate'
      symbol.setAttribute('aria-hidden','true')
      symbol.append(readingIcon(prefix,icon))
      b.append(symbol,title)
      b.onpointermove=()=>{index=[...popup.children].indexOf(b);mark()}
      b.onclick=()=>{
        const count=trigger
        if(prefix==='table')return sizes(rect,()=>blocks(term,offset,rect,block))
        close()
        if(block && (prefix==='above'||prefix==='below'))editor.insertBeside(block,prefix==='above')
        else editor.convert(prefix,count)
      }
      popup.append(b)
    }
    position(rect)
    mark()
  }
  function update(typed=false){
    if(drag.active() || dragging || dismissed || !editor.enabled())return hide()
    const ctx=editor.context()
    if(!ctx || ctx.run.code)return hide()
    const el=document.activeElement
    const range=getSelection().getRangeAt(0)
    if(ctx.start===ctx.end){
      if(gridKey && typed!==true)return
      if(mode==='blocks' && !trigger)return
      const text=el.textContent
      const command=text.match(/(?:^|[ \t])\/([\p{L}\d]{0,18})$/u)
      if((typed===true || trigger) && convertible(el) && ctx.start===text.length && command){
        return blocks(command[1],command[0].length,range.getBoundingClientRect())
      }
      return hide()
    }
    const rect=range.getBoundingClientRect()
    if(!rect.height)return hide()
    if(mode!=='inline')close()
    mode='inline'
    editor.anchor({x:rect.x,y:rect.y,width:rect.width,height:rect.height})
  }
  for(const el of [popup,handle]){
    el.addEventListener('mousedown',e=>e.preventDefault())
  }
  handle.onclick=()=>{
    const block=hovered,el=block?.firstElementChild
    if(!block?.isConnected)return close()
    if(convertible(el)){
      el.focus({preventScroll:true})
      getSelection().collapse(el,0)
    }
    blocks('',0,handle.getBoundingClientRect(),block)
  }
  document.addEventListener('pointermove',e=>{
    if(drag.active() || e.buttons || !editor.enabled() || mode || handle.contains(e.target))return
    if(hovered?.isConnected){
      const handleBox=handle.getBoundingClientRect()
      // The table's two edge rails meet just below its block handle.
      // Crossing an insert point on the way to the handle must not hide it.
      if(hovered.matches('table')){
        const rect=blockRect(hovered)
        if(e.clientX>=handleBox.left && e.clientX<rect.left+20 &&
           e.clientY>=handleBox.top && e.clientY<rect.top+20)return
      }
      // Let the pointer cross a list marker or the indentation of a nested list.
      if(e.clientY>=handleBox.top && e.clientY<=handleBox.bottom &&
         e.clientX>=handleBox.left && e.clientX<hovered.getBoundingClientRect().left)return
    }
    const block=blockAt(e.target,article)
    if(!block)return hideHandle()
    const editable=convertible(block.firstElementChild)
    const empty=editable && !block.firstElementChild.textContent
    if(block===hovered && empty===handle.hasAttribute('data-add'))return
    const rect=blockRect(block)
    hovered=block
    handle.replaceChildren(readingIcon(empty?'add':'grip'))
    handle.toggleAttribute('data-add',empty)
    handle.title=empty?'插入内容':editable?'拖动段落，单击转换格式':
      block.matches('li')?'拖动列表项，单击插入':'拖动内容块，单击插入'
    handle.setAttribute('aria-label',handle.title)
    handle.hidden=false
    const table=block.matches('table')
    handle.style.left=Math.max(0,rect.left-handle.offsetWidth-(table?9:3))+'px'
    const height=Math.min(rect.bottom-rect.top,parseFloat(getComputedStyle(block).lineHeight)||handle.offsetHeight)
    const top=table?rect.top-handle.offsetHeight-(rect.left<38?13:4):rect.top+(height-handle.offsetHeight)/2
    handle.style.top=Math.max(0,top)+'px'
  })
  document.addEventListener('pointerdown',e=>{
    if(popup.contains(e.target)||handle.contains(e.target))return
    dragging=true;dismissed=false;close()
  })
  document.addEventListener('pointerup',()=>{
    if(dragging){dragging=false;update()}
  })
  document.addEventListener('pointercancel',()=>{dragging=false;close()})
  document.addEventListener('selectionchange',update)
  article.addEventListener('focusout',close)
  article.addEventListener('compositionstart',close)
  window.addEventListener('resize',close)
  window.addEventListener('scroll',()=>{if(!drag.active())close()})
  window.addEventListener('blur',close)
  function key(event){
    if(!mode){dismissed=false;return false}
    if(gridKey)return gridKey(event)
    if(event.key==='Escape'){
      dismissed=true;close()
      return true
    }
    if(mode!=='blocks')return false
    if(popup.children[index]?.hasAttribute('aria-haspopup')){
      if(event.key==='ArrowRight'){popup.children[index].click();return true}
      if(event.key==='Enter' && !event.shiftKey){
        const count=trigger
        close()
        editor.convert('table',count)
        return true
      }
    }
    if(event.key==='Enter' && !event.shiftKey){popup.children[index]?.click();return true}
    if(['ArrowUp','ArrowDown'].includes(event.key)){
      const n=popup.children.length
      index=(index+n+(event.key==='ArrowDown'?1:-1))%n
      mark()
      return true
    }
    if(!trigger)hide()
    return false
  }
  return {key,reset(){dismissed=dragging=false;close()},changed(typed){dismissed=false;update(typed)}}
}
